"""Rewrites Sources/Shared/PriceTable.swift from OpenAI's and OpenRouter's own price data.

Run by hand (`just prices`), then review and commit the result: the app never
fetches prices, and bundle.sh never runs this. Python standard library only.

Sources, both published by the provider that bills the request:
- OpenAI: the Markdown version of https://developers.openai.com/api/docs/pricing
  (Standard text-token rates, and the Speech and transcription table's
  "Estimated cost" per minute).
- OpenRouter: https://openrouter.ai/api/v1/models for chat models (USD per
  token), and for speech-to-text models each model's llms.txt, whose Pricing
  section states the unit the provider bills (per second, hour or token).
"""

from datetime import datetime, timezone
import json
from pathlib import Path
import re
import sys
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
OUTPUT = ROOT / "Sources/Shared/PriceTable.swift"
OPENAI = "https://developers.openai.com/api/docs/pricing.md"
OPENROUTER = "https://openrouter.ai/api/v1/models"


def fetch(url: str) -> str:
    request = urllib.request.Request(url, headers={"User-Agent": "ouvi-update-prices"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read().decode()


def dollars(cell: str) -> float | None:
    match = re.fullmatch(r"\$([0-9.]+)", cell.strip())
    return float(match.group(1)) if match else None


def tables(markdown: str, heading: str) -> list[list[list[str]]]:
    """Every table under each `### heading` until the next `###`."""
    found = []
    for section in re.split(r"^### ", markdown, flags=re.M)[1:]:
        title, _, body = section.partition("\n")
        if title.strip() != heading:
            continue
        rows: list[list[str]] = []
        for line in body.splitlines() + [""]:
            if line.startswith("|"):
                cells = [c.strip() for c in line.strip().strip("|").split("|")]
                if not set("".join(cells)) <= set("- :"):
                    rows.append(cells)
            elif rows:
                found.append(rows)
                rows = []
    return found


def openai_prices() -> dict[str, list]:
    page = fetch(OPENAI)
    prices: dict[str, list] = {}
    standard = tables(page, "Standard pricing data")
    if not standard:
        sys.exit("OpenAI's page has no Standard pricing table; check its layout.")
    for table in standard:
        header, *rows = table
        assert header[0] == "Model" and "input" in header[1].lower() and "output" in header[2].lower(), header
        for row in rows:
            model = re.sub(r"\s*\(.*\)$", "", row[0])
            rates = dollars(row[1]), dollars(row[2])
            if None not in rates:
                prices[model] = [None, *rates]
    speech = [t for t in tables(page, "Grouped Pricing Table data") if "Estimated cost" in t[0] and "Use case" in t[0]]
    if len(speech) != 1:
        sys.exit("OpenAI's page has no single Speech and transcription table; check its layout.")
    header, *rows = speech[0]
    cost = header.index("Estimated cost")
    for row in rows:
        match = re.fullmatch(r"\$([0-9.]+) / minute", row[cost])
        if match and "transcri" in row[1].lower():
            prices["whisper-1" if row[0] == "Whisper" else row[0]] = [float(match.group(1)), None, None]
    for model in ("gpt-transcribe", "gpt-live-transcribe", "gpt-4.1-mini"):
        if model not in prices:
            sys.exit(f"OpenAI's page no longer lists {model}; check its layout.")
    return prices


def per_million(value: str) -> float:
    return round(float(value) * 1_000_000, 6)


def listed_rate(model: str) -> list | None:
    """The first provider's rate from a model's llms.txt, as [per minute, in, out]."""
    try:
        text = fetch(f"https://openrouter.ai/{model}/llms.txt")
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return None
        raise
    section = text.partition("## Pricing")[2].partition("\n## ")[0]
    for line in section.splitlines():
        if not line.startswith("- "):
            continue
        time = re.search(r"\$([0-9.]+)/(second|minute|hour)\b", line)
        if time:
            amount, unit = float(time.group(1)), time.group(2)
            return [round(amount * {"second": 60, "minute": 1, "hour": 1 / 60}[unit], 8), None, None]
        tokens = re.search(r"\$([0-9.]+)/M tokens input, \$([0-9.]+)/M tokens output", line)
        if tokens:
            return [None, float(tokens.group(1)), float(tokens.group(2))]
    return None


def openrouter_prices() -> dict[str, list]:
    prices: dict[str, list] = {}
    for model in json.loads(fetch(OPENROUTER))["data"]:
        pricing = model.get("pricing", {})
        try:
            rates = per_million(pricing["prompt"]), per_million(pricing["completion"])
        except (KeyError, ValueError):
            continue
        if min(rates) >= 0:  # Routers list -1: the price depends on the model chosen.
            prices[model["id"]] = [None, *rates]
    speech = [m["id"] for m in json.loads(fetch(OPENROUTER + "?output_modalities=transcription"))["data"]]
    # Realtime-only models are not in the catalog; take the ones ouvi suggests.
    contract = (ROOT / "Sources/Shared/Contract.swift").read_text()
    suggested = {m for m in re.findall(r'"([a-z0-9-]+/[a-z0-9.-]+)"', contract) if not m.startswith("audio/")}
    for model in sorted(set(speech) | suggested):
        if ":" in model or model in prices:
            continue
        rate = listed_rate(model)
        if rate:
            prices[model] = rate
    for model in ("openai/whisper-large-v3-turbo", "openai/gpt-4.1-mini", "elevenlabs/scribe-v2-realtime"):
        if model not in prices:
            sys.exit(f"OpenRouter no longer lists {model}; check the catalog.")
    return prices


def main() -> None:
    table = {f"openai:{k}": v for k, v in sorted(openai_prices().items())}
    table |= {f"openrouter:{k}": v for k, v in sorted(openrouter_prices().items())}
    today = datetime.now(timezone.utc).date().isoformat()
    data = json.dumps(table, separators=(",", ":")).replace("},", "},\n")
    data = re.sub(r'\],"', '],\n"', data)
    OUTPUT.write_text(f'''// Generated by scripts/update-prices.py (`just prices`) on {today}. Do not edit by hand.
// Each entry is "provider:model": [USD per minute of audio, USD per 1M input tokens,
// USD per 1M output tokens], null where the model is not billed that way.

extension Prices {{
    static let retrieved = "{today}"
    static let sources = [
        "OpenAI API pricing ({OPENAI})",
        "OpenRouter models API ({OPENROUTER}) and each speech model's llms.txt",
    ]
    static let json = #"""
{data}
"""#
}}
''')
    print(f"Wrote {len(table)} prices to {OUTPUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
