#!/bin/bash
# Compares Apple's on-device SpeechTranscriber with your configured ouvi
# provider on one recording of you reading a fixed passage, and prints a
# results block to paste back into the Amp thread. The block holds no keys,
# provider URLs or audio; the recording is deleted when the script ends.
#
# Needs an Apple Silicon Mac on macOS 26 or later with Xcode (or its Command
# Line Tools) for macOS 26. Run from a checkout of spike/on-device:
#   bash spike/check-on-device.sh
# Test hook: AUDIO=file skips recording and uses that file instead.
set -uo pipefail
cd "$(dirname "$0")/.."

passage="Refactor the JSON parser so a missing base URL throws a config error. Add an XCTest case for it, run the smoke tests, and check the WebSocket timeout in the helper. Then push the branch to GitHub, open a pull request against main, and ask Matt to review it by Thursday."

work=$(mktemp -d /tmp/ouvi-on-device.XXXXXX)
results=$work/results.txt
mkdir -p "$work/audio"
trap 'rm -rf "$work/audio" "$work/config" "$work/state"' EXIT
full=$work/audio/full.wav
trimmed=$work/audio/trimmed.wav

add() { printf '%s\n' "$*" >> "$results"; }
ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }

finish() {
    echo
    echo "Paste everything between the scissors lines into the Amp thread:"
    echo "-----8<-----"
    cat "$results"
    echo "-----8<-----"
    echo "Also saved at $results. The recording was deleted."
    exit "${1:-0}"
}

# Runs a helper `transcribe` and records its text, or its error code, and time.
helper() {
    local label=$1; shift
    local start text code
    start=$(ms)
    text=$("$@" 2>"$work/code")
    code=$?
    add "[$label]"
    if (( code == 0 )); then add "text: $text"; else add "error: $(head -1 "$work/code")"; fi
    add "timing: $(( $(ms) - start )) ms for the whole helper run"
}

add "=== ouvi on-device check ==="
add "mac: macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(sysctl -n machdep.cpu.brand_string), $(uname -m)"
add "swift: $(xcrun swiftc --version 2>&1 | head -1)"
add "spike: $(git rev-parse --short HEAD 2>/dev/null || echo unknown)"

[[ $(uname -m) == arm64 ]] || { add "stopped: this Mac is not Apple Silicon"; finish 1; }
(( $(sw_vers -productVersion | cut -d. -f1) >= 26 )) || { add "stopped: SpeechTranscriber needs macOS 26 or later"; finish 1; }

echo "Building the probe and the spike's helper (about a minute)..."
if ! xcrun swiftc -O -target arm64-apple-macos26.0 spike/probe.swift -o "$work/probe" 2>"$work/build.log" ||
   ! xcrun swiftc -O -target arm64-apple-macos15.3 Sources/Shared/*.swift Sources/Helper/*.swift \
        -o "$work/ouvi-helper" 2>>"$work/build.log"; then
    add "stopped: build failed"
    grep -m 5 'error:' "$work/build.log" >> "$results"
    finish 1
fi

add ""
add "-- SpeechTranscriber on this Mac"
"$work/probe" status >> "$results"
case $(sed -n 's/^model_status: //p' "$results") in
    installed) add "download: not needed" ;;
    n/a) add "stopped: no SpeechTranscriber model for this Mac or language"; finish 0 ;;
    *)
        echo "Downloading Apple's speech model. macOS fetches it from Apple once..."
        "$work/probe" install >> "$results" || finish 1
        ;;
esac
add "spike helper on-device status: $("$work/ouvi-helper" on-device status)"

if [[ -n ${AUDIO:-} ]]; then
    afconvert -f WAVE -d LEI16@16000 -c 1 "$AUDIO" "$full" || { add "stopped: could not read AUDIO"; finish 1; }
    add "recording: supplied file"
else
    echo
    echo "Read this aloud at your normal dictation pace:"
    echo
    echo "$passage" | fold -s -w 76 | sed 's/^/    /'
    echo
    read -r -p "Press Enter to start recording. "
    echo "Recording. Press Enter right after you say \"Thursday\"."
    echo "(The first time, macOS asks to let your terminal use the microphone.)"
    seconds=$("$work/probe" record "$work/audio/recording.caf") || { add "stopped: recording failed"; finish 1; }
    afconvert -f WAVE -d LEI16@16000 -c 1 "$work/audio/recording.caf" "$full"
    add "recording: $seconds s, input: $(system_profiler SPAudioDataType 2>/dev/null |
        awk '/^        [^ ].*:$/ { name = $0 } /Default Input Device: Yes/ { sub(/^ +/, "", name); sub(/:$/, "", name); print name }')"
fi
echo "Transcribing..."

add ""
add "-- The whole recording"
add "[apple, all audio at once]"
"$work/probe" batch "$full" >> "$results" 2>&1
add "[apple, fed at real-time speed with live previews]"
"$work/probe" stream "$full" >> "$results" 2>&1

cut=$("$work/probe" trim "$full" "$trimmed")
add ""
add "-- Stop right after the last word (trailing ${cut} s cut, 0.1 s kept after speech)"
add "[apple, all audio at once]"
"$work/probe" batch "$trimmed" >> "$results" 2>&1
add "[apple, fed at real-time speed with live previews]"
"$work/probe" stream "$trimmed" >> "$results" 2>&1

# The spike's real helper path, in a throwaway profile with networking denied.
export -n XDG_CONFIG_HOME XDG_STATE_HOME
profile=(env XDG_CONFIG_HOME="$work/config" XDG_STATE_HOME="$work/state")
"${profile[@]}" "$work/ouvi-helper" settings set <<< \
    '{"provider":"apple","transcription_mode":"external","editor_mode":"standard","vocabulary":[],"network_isolation":"required","send_vocabulary":false}'
offline=(sandbox-exec -p '(version 1)(allow default)(deny network*)')
add ""
add "-- ouvi's spike helper with provider apple, network denied"
helper "helper, whole recording" "${profile[@]}" "${offline[@]}" "$work/ouvi-helper" transcribe "$full"
helper "helper, stop right after the last word" "${profile[@]}" "${offline[@]}" "$work/ouvi-helper" transcribe "$trimmed"

# Your installed ouvi with your saved provider and key, untouched.
cloud=$(command -v ouvi || true)
for path in "$HOME/Applications/ouvi.app/Contents/Helpers/ouvi" /Applications/ouvi.app/Contents/Helpers/ouvi; do
    [[ -z $cloud && -x $path ]] && cloud=$path
done
add ""
if [[ -z $cloud ]]; then
    add "-- cloud: skipped, no installed ouvi found"
else
    provider=$("$cloud" settings show 2>/dev/null | python3 -I -c '
import json, sys
shown = json.load(sys.stdin)
s = shown.get("settings") or {}
p = s.get("provider", "none")
m = s.get("external_model") or shown.get("presets", {}).get(p, {}).get("model", "?")
print(f"{p} {m}" + (", streaming on (this check uploads after Stop)" if s.get("use_streaming") else ""))
' 2>/dev/null || echo "unknown")
    add "-- cloud: your installed ouvi ($provider)"
    helper "cloud, whole recording" "$cloud" transcribe "$full"
    helper "cloud, stop right after the last word" "$cloud" transcribe "$trimmed"
fi

add ""
add "-- Summary (word error rate against the passage; last word = Thursday)"
python3 -I - "$results" "$passage" >> "$results" <<'PY'
import re, sys
lines, reference = open(sys.argv[1]).read().splitlines(), sys.argv[2]
words = lambda s: re.findall(r"[a-z0-9]+", s.lower())
def wer(hyp, ref):
    row = list(range(len(hyp) + 1))
    for i, r in enumerate(ref, 1):
        prev, row[0] = row[0], i
        for j, h in enumerate(hyp, 1):
            prev, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, prev + (r != h))
    return row[-1] / len(ref)
section = label = ""
for line in lines:
    if line.startswith("-- "): section = "stop at last word" if "last word" in line else ""
    elif line.startswith("["): label = line.strip("[]")
    elif line.startswith("text: "):
        hyp = words(line[6:])
        kept = "yes" if "thursday" in hyp[-3:] else "NO"
        name = label if "last word" in label or not section else f"{label}, {section}"
        print(f"{name}: WER {wer(hyp, words(reference)):.1%}, last word kept: {kept}")
PY
add "=== end ==="
finish 0
