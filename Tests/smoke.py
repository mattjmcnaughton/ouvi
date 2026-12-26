"""Run on a Mac with an unlocked Keychain. No real keys or external requests."""

import base64
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import io
import json
import os
import pty
import select
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import uuid
import wave

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE))
from fake_provider import FakeProvider


class Realtime(BaseHTTPRequestHandler):
    """Minimal loopback WebSocket peer for OpenAI transcription, no SDK."""

    def receive(self):
        header = self.rfile.read(2)
        if not header or header[0] == 0x88:
            return None
        assert header[0] == 0x81 and header[1] & 128
        size = header[1] & 127
        if size >= 126:
            size = int.from_bytes(self.rfile.read(2 if size == 126 else 8), "big")
        mask = self.rfile.read(4)
        return json.loads(bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(size))))

    def send(self, kind, **fields):
        data = json.dumps({"type": kind, **fields}).encode()
        assert len(data) < 126
        self.wfile.write(bytes([0x81, len(data)]) + data)

    def do_GET(self):
        self.connection.settimeout(5)
        assert self.path == "/v1/realtime?intent=transcription"
        assert self.headers.get("Authorization") == self.server.authorization
        nonce = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        self.protocol_version = "HTTP/1.1"
        self.send_response_only(101)
        self.send_header("Connection", "Upgrade")
        self.send_header("Upgrade", "websocket")
        self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(nonce.encode()).digest()).decode())
        self.end_headers()
        self.send("session.created")
        audio = self.receive()["session"]["audio"]["input"]
        assert audio["format"]["rate"] == 24000 and audio["turn_detection"] is None
        self.send("session.updated")
        frame = self.receive()
        assert frame["type"] == "input_audio_buffer.append"
        pcm = base64.b64decode(frame["audio"])
        assert len(pcm) == 96000 and pcm[2:] == b"\x00\x40" * 47999
        self.send("conversation.item.input_audio_transcription.delta", delta="Draft")
        try:
            commit = self.receive()
        except ConnectionResetError:
            commit = None
        self.server.results.append((audio["transcription"], commit))
        if commit:
            if self.server.fail:
                self.send("error", message="private response")
            else:
                self.send("conversation.item.input_audio_transcription.completed", transcript="Corrected.")


def smoke(root, server):
    app = root / "ouvi.app"
    shutil.copytree(ROOT / ".build" / app.name, app)
    helper = app / "Contents/Helpers/ouvi"
    verify = ["codesign", "--verify", "--deep", "--strict", app]
    subprocess.run(verify, check=True)
    assert not (app / "Contents/Resources/python").exists()
    for binary in (helper, app / "Contents/MacOS/ouvi"):
        libs = subprocess.check_output(["otool", "-L", binary], text=True)
        for line in libs.splitlines()[1:]:
            assert line.strip().startswith(("/System/Library/", "/usr/lib/", "@rpath/libswift")), line
    probe = root / "probe"
    subprocess.run([
        "xcrun", "swiftc", "-target", "arm64-apple-macos15.3", 
        *sorted((ROOT / "Sources/Shared").glob("*.swift")), *sorted((ROOT / "Sources/App").glob("*.swift")),
        HERE / "RequestProbe.swift",
        "-o", probe,
    ], check=True)
    env = dict(os.environ, XDG_CONFIG_HOME=str(root / "config"), XDG_STATE_HOME=str(root / "state"))

    def run(*args, data=b"", error=None):
        process = subprocess.run(args, input=data, env=env, capture_output=True, timeout=10)
        if error:
            assert process.returncode != 0 and not process.stdout and process.stderr.strip() == error, process.stderr
        else:
            assert process.returncode == 0, process.stderr
        return process.stdout

    def save(error=None, **changes):
        run(helper, "settings", "set", data=json.dumps({**settings, **changes}).encode(), error=error)

    def misuse(*args):
        """Arguments a command can't use print its usage to stderr and exit 2."""
        process = subprocess.run(args, env=env, capture_output=True, timeout=10)
        assert process.returncode == 2 and not process.stdout and process.stderr.startswith(b"ouvi "), process

    def terminal(*args, answer=None):
        """Runs the helper on a pseudo-terminal, as a person typing it would, and returns its exit code and output."""
        pid, fd = pty.fork()
        if pid == 0:
            os.execve(str(args[0]), [str(a) for a in args], env)
        output, deadline = b"", time.monotonic() + 10
        while time.monotonic() < deadline:
            if answer and b"API key" in output:
                os.write(fd, answer)
                answer = None
            if not select.select([fd], [], [], 0.1)[0]:
                continue
            try:
                chunk = os.read(fd, 1024)
            except OSError:
                break
            if not chunk:
                break
            output += chunk
        _, status = os.waitpid(pid, 0)
        os.close(fd)
        return os.waitstatus_to_exitcode(status), output

    settings = dict(editor_mode="vim", network_isolation="required", vocabulary=["Ouvi", "Test"],
                    transcription_mode="external", provider="custom", base_url=server.base_url,
                    external_model="fixture")
    wav = HERE / "fixtures/speech.wav"
    run(helper, "transcribe", wav, error=b"configuration")
    # At a terminal the same failure says what to do, and still names its code.
    status, output = terminal(helper, "transcribe", wav)
    assert status == 2 and b"Save a Speech provider" in output and b"(configuration)" in output, output
    version = subprocess.check_output(["plutil", "-extract", "CFBundleShortVersionString", "raw", "-o", "-",
                                       app / "Contents/Info.plist"])
    assert run(helper, "--version") == version.strip() + b"\n"
    for flag in ("-h", "help"):
        assert run(helper, flag).startswith(b"ouvi transcribe FILE")
    assert run(helper, "modes", "--help").startswith(b"ouvi modes")
    for args in (["bogus"], ["transcribe"], ["uninstall"], ["key", "set", "nobody"], ["modes", "bogus"]):
        misuse(helper, *args)
    for url in ("http://example.org", "http://localhost@example.org", "https://invalid/?key=bad"):
        save(b"config_invalid: provider or base URL", base_url=url)
    save(b"config_invalid: settings", transcription_mode="local")
    save(b"config_invalid: streaming", provider="openrouter", external_model=None, base_url=None, use_streaming=True)
    save(b"config_invalid: streaming", provider="openai", external_model="gpt-live-transcribe", base_url=None)
    save(b"config_invalid: vocabulary", vocabulary=["bad\nterm"])
    save(b"config_invalid: transcripts folder", transcripts_dir="../relative")
    save(b"config_invalid: provider or base URL", cleanup_base_url="http://example.org/v1")
    save(b"config_invalid: model", cleanup_model="bad model")
    # Into-app delivery stays off unless set, and its chord must be valid and unique.
    for chord in ("ctrl+option+space", "space"):
        save(b"config_invalid: settings", paste_shortcut=chord)
    # The recording indicator's style and position are closed sets.
    save(b"config_invalid: settings", indicator_style="banner")
    save(b"config_invalid: settings", indicator_position="middle")
    save(b"config_invalid: settings", ovo_style="chick")
    save(b"config_invalid: settings", ovo_size="huge")
    save(b"config_invalid: settings", theme="plaid")
    # Where Ovo was dropped: fractions of the screen, so never off it.
    for offset in ({"x": 1.5, "y": 0.5}, {"x": 0.5, "y": -0.1}):
        save(b"config_invalid: settings", indicator_position="custom", indicator_offset=offset)
    save(indicator_style="ovo", indicator_position="bottom_right", indicator_for_record=True,
         ovo_style="ghost", theme="holiday")
    shown = json.loads(run(helper, "settings", "show"))["settings"]
    assert (shown["indicator_style"], shown["indicator_position"], shown["indicator_for_record"]) == ("ovo", "bottom_right", True)
    assert (shown["ovo_style"], shown["theme"]) == ("ghost", "holiday")
    assert (shown["indicator_offset"], shown["ovo_size"]) == (None, "medium")
    # At the text cursor is a switch of its own, off unless turned on, and not a position.
    assert shown["indicator_at_cursor"] is False
    save(b"config_invalid: settings", indicator_position="cursor")
    save(indicator_style="orb", indicator_position="bottom", indicator_at_cursor=True)
    shown = json.loads(run(helper, "settings", "show"))["settings"]
    assert (shown["indicator_at_cursor"], shown["indicator_position"]) == (True, "bottom")
    save(indicator_style="ovo", indicator_position="custom", indicator_offset={"x": 0.25, "y": 1}, ovo_size="large")
    shown = json.loads(run(helper, "settings", "show"))["settings"]
    assert (shown["indicator_position"], shown["indicator_offset"], shown["ovo_size"]) == \
        ("custom", {"x": 0.25, "y": 1}, "large")
    save()
    run(helper, "postprocess", data=b"off", error=b"configuration")
    config = root / "config/ouvi/config.json"
    assert config.stat().st_mode & 0o777 == 0o600
    run(probe, helper, "cancel")
    run(probe, helper, "changed")
    assert not server.requests
    save()
    assert run(probe, helper, "send") == b"Fixture.\n"
    request, = server.requests
    assert request["path"] == "/v1/audio/transcriptions" and "authorization" not in request["headers"]
    assert request["file_meta"] == {"filename": "audio.wav", "content_type": "audio/wav"}
    fields = request["fields"].copy()
    with wave.open(io.BytesIO(fields.pop("file"))) as audio:
        assert (audio.getnchannels(), audio.getsampwidth(), audio.getframerate()) == (1, 2, 16000)
        assert audio.readframes(40000) == b"\x00\x40" * 32000
    assert fields == {"model": b"fixture", "response_format": b"json", "language": b"en"}
    # The usage log is off by default; on, it records metadata only, never text.
    usage = root / "state/ouvi/usage/usage.jsonl"
    assert not usage.exists()
    save(track_usage=True)
    server.reply = {"status": 200, "json": {"text": "Private words.", "usage": {"seconds": 2.0, "cost": 0.0001}}}
    assert run(probe, helper, "send") == b"Private words.\n"
    entry, = [json.loads(line) for line in usage.read_text().splitlines()]
    assert entry.pop("time") and entry.pop("duration_ms") >= 0, entry
    assert entry == {"stage": "transcription", "mode": "batch", "provider": "custom", "model": "fixture",
                     "audio_seconds": 2.0, "bytes_sent": int(server.requests[-1]["headers"]["content-length"]),
                     "bytes_received": len(json.dumps(server.reply["json"])), "reported_cost": 0.0001}, entry
    assert usage.stat().st_mode & 0o777 == 0o600 and usage.parent.stat().st_mode & 0o777 == 0o700
    listed = run(helper, "usage").decode()
    assert "All time: 1 requests, 0.0 min of audio" in listed and "Costs are off" in listed and "$" not in listed, listed
    chat = dict(track_usage=True, show_costs=True, postprocess=True, cleanup_provider="custom",
                cleanup_base_url=server.base_url, cleanup_model="edit")
    save(**chat)
    server.reply = {"status": 200, "json": {"choices": [{"message": {"content": "2"}}],
                                            "usage": {"prompt_tokens": 2000, "completion_tokens": 500}}}
    assert run(helper, "postprocess", data=b"um two") == b"2\n"
    entry = json.loads(usage.read_text().splitlines()[-1])
    assert (entry["stage"], entry["model"], entry["input_tokens"], entry["output_tokens"]) == ("post_processing", "edit", 2000, 500)
    assert "audio_seconds" not in entry and "reported_cost" not in entry
    assert b"Private" not in usage.read_bytes() and b"um two" not in usage.read_bytes()
    listed = run(helper, "usage", "--days", "7").decode()
    assert "Estimated cost: $0.0001 (1 without a price, not counted)" in listed, listed
    assert "Set a price: ouvi usage price custom edit --per-million IN OUT" in listed, listed
    run(helper, "usage", "price", "custom", "edit", "--per-million", "0.4", "1.6")
    assert (root / "config/ouvi/prices.json").stat().st_mode & 0o777 == 0o600
    listed = run(helper, "usage").decode()
    assert "Estimated cost: $0.0017\n" in listed and "no price" not in listed, listed
    for bad in (["price", "custom", "bad model", "--per-minute", "1"], ["price", "custom", "edit", "--per-minute", "-1"],
                ["clear"], ["--days", "0"]):
        assert subprocess.run([helper, "usage", *bad], env=env, capture_output=True).returncode == 2, bad
    run(helper, "usage", "clear", "--yes")
    assert not usage.exists()
    server.reply = {"status": 200, "json": {"text": "Fixture."}}
    shown = json.loads(run(helper, "settings", "show"))
    assert not shown["settings"]["use_streaming"]
    assert all(isinstance(m["streaming"], bool) for p in shown["presets"].values() for m in p["models"])
    with HTTPServer(("127.0.0.1", 0), Realtime) as live:
        live.results = []
        live.fail = False
        live.authorization = None
        threading.Thread(target=live.serve_forever, daemon=True).start()
        url = f"http://127.0.0.1:{live.server_port}/v1"
        save(use_streaming=True, base_url=url, track_usage=True)
        assert run(probe, helper, "stream") == b"Corrected.\n"
        entry, = [json.loads(line) for line in usage.read_text().splitlines()]
        assert (entry["mode"], entry["audio_seconds"]) == ("stream", 2.0), entry
        assert entry["bytes_sent"] > 128000 and entry["bytes_received"] > 0, entry
        run(helper, "usage", "clear", "--yes")
        run(probe, helper, "stream-cancel")
        save(use_streaming=True, base_url=url, send_vocabulary=True)
        live.fail = True
        run(probe, helper, "stream-error")
        live.fail = False
        live.authorization = "Bearer live-only"
        save(provider="openai", use_streaming=True, base_url=url)
        # Typed at a terminal, the key is asked for without echoing it.
        status, output = terminal(helper, "key", "set", "openai", answer=b"live-only\n")
        assert status == 0 and b"API key for OpenAI" in output and b"live-only" not in output, output
        assert run(probe, helper, "stream") == b"Corrected.\n"
        # Streaming and post-processing exclude each other. New settings with both are refused.
        # A file from before the rule that has both keeps streaming and reads post-processing
        # as off, so the stream still runs and no transcript goes to a second provider.
        before = config.read_bytes()
        save(b"config_invalid: streaming with post-processing", provider="openai", use_streaming=True,
             base_url=url, postprocess=True)
        assert config.read_bytes() == before
        config.write_text(json.dumps({**json.loads(before), "postprocess": True, "mode": "message"}))
        shown = json.loads(run(helper, "settings", "show"))["settings"]
        assert (shown["use_streaming"], shown["postprocess"], shown["mode"]) == (True, False, "message"), shown
        assert run(probe, helper, "stream") == b"Corrected.\n"
        requests = len(server.requests)
        run(helper, "postprocess", data=b"um two", error=b"configuration")
        assert len(server.requests) == requests
        # Any later save writes the file with one of them on.
        run(helper, "modes", "use", "email")
        saved = json.loads(config.read_text())
        assert (saved["use_streaming"], saved["postprocess"], saved["mode"]) == (True, False, "email"), saved
        config.write_bytes(before)
        live.shutdown()
        commit = {"type": "input_audio_buffer.commit"}
        assert live.results == [({"model": "fixture"}, commit), ({"model": "fixture"}, None),
                                ({"model": "fixture", "prompt": "Vocabulary: Ouvi, Test."}, commit),
                                ({"model": "fixture"}, commit), ({"model": "fixture"}, commit)]
    save(send_vocabulary=True)
    try:
        run(helper, "key", "set", "custom", data=b"fixture-only-token\n")
        shown = run(helper, "settings", "show")
        assert json.loads(shown)["api_keys"]["custom"]
        assert b"fixture-only-token" not in shown + config.read_bytes()
        assert run(helper, "transcribe", wav) == b"Fixture.\n"
        assert server.requests[-1]["headers"]["authorization"] == "Bearer fixture-only-token"
        assert server.requests[-1]["fields"]["prompt"] == b"Vocabulary: Ouvi, Test."
        other = server.base_url + "/other"
        save(base_url=other)
        run(helper, "transcribe", wav, error=b"credential_unavailable")
        # No key is chosen per Custom address; the keyed address keeps its key.
        misuse(helper, "key", "none", "openai")
        run(helper, "key", "none", "custom")
        shown = json.loads(run(helper, "settings", "show"))
        assert shown["key_status"] == "none" and not shown["api_keys"]["custom"]
        assert run(probe, helper, "send") == b"Fixture.\n"
        assert server.requests[-1]["path"] == "/v1/other/audio/transcriptions"
        assert "authorization" not in server.requests[-1]["headers"]
        save(base_url=server.base_url + "/third")
        assert json.loads(run(helper, "settings", "show"))["key_status"] == "required"
        before = len(server.requests)
        run(helper, "transcribe", wav, error=b"credential_unavailable")
        # The app refuses before recording, not after.
        assert subprocess.run([probe, helper, "send"], env=env, capture_output=True, timeout=10).returncode != 0
        assert len(server.requests) == before
        save()
        assert run(helper, "transcribe", wav) == b"Fixture.\n"
        assert server.requests[-1]["headers"]["authorization"] == "Bearer fixture-only-token"
        save(base_url=other)
        run(helper, "key", "remove", "custom")
        run(helper, "transcribe", wav, error=b"credential_unavailable")
        save(send_vocabulary=True)
        server.reply = {"status": 307, "location": server.base_url + "/redirected"}
        before = len(server.requests)
        run(helper, "transcribe", wav, error=b"external_failed")
        assert len(server.requests) == before + 1
        server.reply = {"status": 200, "json": {"text": "Vocabulary: Ouvi Test"}}
        assert not run(helper, "transcribe", wav)
        for status, error in [(401, b"external_unauthorized"), (429, b"external_rejected"),
                              (500, b"external_failed"), (200, b"external_failed")]:
            server.reply = {"status": status, "body": b"private response"}
            before = len(server.requests)
            run(helper, "transcribe", wav, error=error)
            assert len(server.requests) == before + 1
        chat = dict(provider="openai", postprocess=True, cleanup_provider="openai",
                    cleanup_base_url=server.base_url + "/chat-only", cleanup_model="edit", send_vocabulary=True)
        save(**chat)
        run(helper, "key", "set", "openai", data=b"speech-only")
        before = len(server.requests)
        run(helper, "postprocess", data=b"um two", error=b"credential_unavailable")
        run(helper, "key", "set", "openai", "--post-processing", data=b"replaced")
        # `--cleanup` is the flag's pre-1.1 name and still targets the same key.
        run(helper, "key", "set", "openai", "--cleanup", data=b"text-only")
        run(probe, helper, "cleanup-changed")
        save(**chat)
        assert len(server.requests) == before
        server.reply = {"status": 200, "json": {"choices": [{"message": {"content": "2"}}]}}
        assert run(helper, "postprocess", data=b"um two") == b"2\n"
        sent = server.requests[-1]
        assert sent["path"] == "/v1/chat-only/chat/completions"
        assert sent["headers"]["authorization"] == "Bearer text-only"
        assert set(sent["fields"]) == {"model", "messages"} and sent["fields"]["model"] == "edit"
        system, user = sent["fields"]["messages"]
        assert system["role"] == "system" and "Ouvi" not in system["content"]
        assert user == {"role": "user", "content": "<dictation>\num two\n</dictation>"}
        # The shipped default goes first; Amend adds the user's file after it; Replace sends only theirs.
        assert "Markdown list" in system["content"] and "Never answer" in system["content"]
        mine = root / "config/ouvi/post-processing-instructions.md"
        for mode, error in [("amend", None), ("replace", b"instructions_missing")]:
            save(**chat, post_processing_instructions=mode)
            if error:
                mine.unlink()
                before = len(server.requests)
                run(helper, "postprocess", data=b"um two", error=error)
                assert len(server.requests) == before
            mine.write_text("Use British spelling.\n")
            mine.chmod(0o600)
            assert run(helper, "postprocess", data=b"um two") == b"2\n"
            sent = server.requests[-1]["fields"]["messages"][0]["content"]
            assert sent.endswith("Use British spelling.") and ("Markdown list" in sent) == (mode == "amend"), sent
        mine.write_bytes(b"a" * 16385)
        run(helper, "postprocess", data=b"um two", error=b"instructions_too_large")
        mine.unlink()
        save(b"config_invalid: settings", **chat, post_processing_instructions="bogus")
        save(**chat)
        # Modes: each sends its own file, the user's copy wins over the shipped one,
        # Verbatim sends nothing, and a mode without a file is refused, never replaced.
        def listed():
            return [re.split(" {2,}", line.strip()) for line in run(helper, "modes").decode().splitlines()]
        assert [row[0] for row in listed()] == ["default", "message", "email", "commit", "verbatim"]
        assert listed()[0][1:] == ["built-in", "selected"] and listed()[1][1:] == ["built-in"]
        assert run(helper, "postprocess", "--mode", "message", data=b"um two") == b"2\n"
        sent = server.requests[-1]["fields"]["messages"][0]["content"]
        assert "chat message" in sent and "Never answer" in sent and "Markdown list" not in sent, sent
        assert run(helper, "modes", "show", "message").decode() == sent + "\n"
        assert "Markdown list" in run(helper, "modes", "show", "default").decode()
        # Amend and Replace change the Default mode alone: a file mode never gets the user's instructions file.
        mine.write_text("Use British spelling.\n")
        mine.chmod(0o600)
        for setting in ("amend", "replace"):
            save(**chat, post_processing_instructions=setting)
            assert run(helper, "modes", "show", "message").decode() == sent + "\n"
            assert run(helper, "modes", "show", "default").decode().endswith("Use British spelling.\n")
        mine.unlink()
        save(**chat)
        # Default has no file of its own to edit: `ouvi instructions` owns it.
        run(helper, "modes", "edit", "default", error=b"mode_missing")
        before = len(server.requests)
        assert run(helper, "postprocess", "--mode", "verbatim", data=b"um two") == b"um two\n"
        for missing in ("standup", "../message", "Message"):
            run(helper, "postprocess", "--mode", missing, data=b"um two", error=b"mode_missing")
        misuse(helper, "postprocess", "--mode")
        run(helper, "modes", "use", "standup", error=b"mode_missing")
        assert len(server.requests) == before
        # Editing a shipped mode starts a private copy of it; a new name starts from the default.
        modes = root / "config/ouvi/modes"
        env["VISUAL"] = "sh -c 'grep -q \"chat message\" \"$0\" && printf \"Write like a pirate.\\n\" > \"$0\"'"
        run(helper, "modes", "edit", "message")
        assert (modes / "message.md").read_text() == "Write like a pirate.\n"
        assert modes.stat().st_mode & 0o777 == 0o700 and (modes / "message.md").stat().st_mode & 0o777 == 0o600
        assert run(helper, "modes", "path", "message").decode().strip() == str(modes / "message.md")
        env["VISUAL"] = "sh -c 'grep -q \"Markdown list\" \"$0\" && printf \"Three bullets.\\n\" > \"$0\"'"
        run(helper, "modes", "edit", "standup")
        del env["VISUAL"]
        assert listed()[1] == ["message", "edited"] and listed()[4] == ["standup", "custom"]
        for mode, text in [("message", "Write like a pirate."), ("standup", "Three bullets.")]:
            assert run(helper, "postprocess", "--mode", mode, data=b"um two") == b"2\n"
            sent = server.requests[-1]["fields"]["messages"][0]["content"]
            assert sent.endswith("\n\n" + text) and "chat message" not in sent and "Markdown list" not in sent, sent
        # The selected mode is what `postprocess` uses without `--mode`; an app's rule is settings.
        run(helper, "modes", "use", "standup")
        run(helper, "modes", "app", "com.tinyspeck.slackmacgap", "message")
        run(helper, "modes", "app", "com.apple.Terminal", "verbatim")
        run(helper, "modes", "app", "com.apple.Terminal", "commit")
        run(helper, "modes", "app", "not an app", "message", error=b"config_invalid: modes")
        run(helper, "modes", "app", "com.apple.mail", "nope", error=b"mode_missing")
        shown = json.loads(run(helper, "settings", "show"))["settings"]
        assert shown["mode"] == "standup" and shown["mode_apps"] == [
            {"app": "com.tinyspeck.slackmacgap", "mode": "message"}, {"app": "com.apple.Terminal", "mode": "commit"}]
        assert listed()[4] == ["standup", "custom", "selected"]
        assert listed()[1] == ["message", "edited", "com.tinyspeck.slackmacgap"]
        assert run(helper, "postprocess", data=b"um two") == b"2\n"
        assert server.requests[-1]["fields"]["messages"][0]["content"].endswith("Three bullets.")
        run(helper, "modes", "app", "com.apple.Terminal", "none")
        assert len(json.loads(run(helper, "settings", "show"))["settings"]["mode_apps"]) == 1
        # A blank or oversized copy is a problem to fix, not a reason to send ouvi's text.
        before = len(server.requests)
        (modes / "message.md").write_text("\n")
        run(helper, "postprocess", "--mode", "message", data=b"um two", error=b"mode_missing")
        (modes / "message.md").write_bytes(b"a" * 16385)
        run(helper, "postprocess", "--mode", "message", data=b"um two", error=b"instructions_too_large")
        (modes / "standup.md").unlink()
        run(helper, "postprocess", data=b"um two", error=b"mode_missing")
        assert len(server.requests) == before
        save(b"config_invalid: modes", **chat, mode="Bad Mode")
        save(b"config_invalid: modes", **chat, mode_apps=[{"app": "a b", "mode": "message"}])
        save(b"config_invalid: modes", **chat, mode_apps=[{"app": "com.apple.mail", "mode": "email"}] * 2)
        save(**chat)
        assert json.loads(run(helper, "settings", "show"))["settings"]["mode"] == "default"
        server.reply = {"status": 200, "json": {"text": "Speech."}}
        assert run(helper, "transcribe", wav) == b"Speech.\n"
        uploaded = server.requests[-1]
        assert uploaded["headers"]["authorization"] == "Bearer speech-only"
        assert uploaded["file_meta"] == {"filename": "audio.m4a", "content_type": "audio/mp4"}
        m4a_bytes = uploaded["fields"]["file"]
        assert m4a_bytes[4:8] == b"ftyp" and b"moov" in m4a_bytes and b"mp4a" in m4a_bytes and b"mdat" in m4a_bytes
        assert len(m4a_bytes) < wav.stat().st_size
        save(provider="openrouter", base_url=server.base_url, external_model=None)
        run(helper, "key", "set", "openrouter", data=b"router-only")
        assert run(helper, "transcribe", wav) == b"Speech.\n"
        router_upload = server.requests[-1]
        assert router_upload["file_meta"] == {"filename": "audio.m4a", "content_type": "audio/mp4"}
        assert router_upload["fields"]["file"][4:8] == b"ftyp" and b"mp4a" in router_upload["fields"]["file"]
        save(**{**chat, "cleanup_base_url": server.base_url})
        for code, error in [(307, b"external_failed"), (403, b"external_unauthorized")]:
            server.reply = {"status": code, "body": b"private", "location": server.base_url + "/redirect"}
            before = len(server.requests)
            run(helper, "postprocess", data=b"um two", error=error)
            assert len(server.requests) == before + 1
            assert server.requests[-1]["headers"]["authorization"] == "Bearer speech-only"
        # An answer to the dictation, not an edit of it, is refused.
        server.reply = {"status": 200, "json": {"choices": [{"message": {"content": "x" * 2000}}]}}
        run(helper, "postprocess", data=b"um two", error=b"external_failed")
        save()
        server.reply = {"hang": True}
        before = len(server.requests)
        with subprocess.Popen([probe, helper, "interrupt"], env=env, stdin=subprocess.PIPE) as child:
            for _ in range(100):
                if len(server.requests) > before:
                    break
                time.sleep(0.05)
            child.communicate(b"cancel\n", timeout=5)
            assert not child.returncode and len(server.requests) == before + 1
        default = root / "state/ouvi/transcripts"
        chosen = root / "chosen"
        for folder in (default, chosen):
            folder.mkdir(parents=True, mode=0o700)
            (folder / "fixture.txt").write_text("example")
        save(save_transcripts=True, transcripts_dir=str(chosen))
        name = f"ouvi-2026-01-02T030405Z-{str(uuid.uuid4()).upper()}.txt"
        os.close(os.open(chosen / name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600))
        (chosen / name).write_text("um two")
        inode = (chosen / name).stat().st_ino
        listed = run(helper, "transcripts", "list").decode()
        assert listed.startswith("1  ") and listed.endswith("  um two\n") and listed.count("\n") == 1, listed
        env["VISUAL"] = "sh -c 'printf \"two minutes\\n\" > \"$0.new\" && chmod 644 \"$0.new\" && mv \"$0.new\" \"$0\"'"
        run(helper, "transcripts", "edit")
        assert run(helper, "transcripts", "show", "1") == b"two minutes\n"
        assert (chosen / name).read_bytes() == b"two minutes" and (chosen / name).stat().st_ino == inode
        assert (chosen / name).stat().st_mode & 0o777 == 0o600
        assert sorted(os.listdir(chosen)) == ["fixture.txt", name]
        env["VISUAL"] = "false"
        run(helper, "transcripts", "edit", error=b"editor_failed")
        run(helper, "transcripts", "show", "2", error=b"transcript_not_found")
        del env["VISUAL"]
    finally:
        run(helper, "uninstall", "--yes")
    assert not config.exists() and not default.exists() and (chosen / "fixture.txt").exists()
    save(**chat)
    shown = json.loads(run(helper, "settings", "show"))
    assert not shown["api_keys"]["openai"] and not shown["cleanup_key"]
    save()
    shown = json.loads(run(helper, "settings", "show"))
    assert not shown["api_keys"]["custom"] and shown["key_status"] == "optional"
    run(helper, "uninstall", "--yes")
    subprocess.run(verify, check=True)


if __name__ == "__main__":
    server = FakeProvider()
    try:
        with tempfile.TemporaryDirectory() as directory:
            smoke(Path(directory), server)
    finally:
        server.close()
    print("ouvi bundle and loopback transcription passed")
