# Recipes for building, installing and removing ouvi on an Apple silicon Mac.
# Pick the Xcode with DEVELOPER_DIR, e.g.
#   DEVELOPER_DIR=/Applications/Xcode_16.4.app/Contents/Developer just build
# Stamp a version with OUVI_VERSION, e.g. OUVI_VERSION=0.1.1 just build
# Install somewhere other than ~/Applications with OUVI_INSTALL_DIR, e.g.
#   OUVI_INSTALL_DIR=/Applications just install

build_app := justfile_directory() / ".build/ouvi.app"
previous_app := justfile_directory() / ".build/ouvi.previous.app"
install_dir := env("OUVI_INSTALL_DIR", home_directory() / "Applications")
app := install_dir / "ouvi.app"
bundle_id := "com.mattjmcnaughton.ouvi"

[private]
default:
    @just --list

# Build .build/ouvi.app with bundle.sh (refuses to overwrite an existing build)
build:
    bash bundle.sh

# Render Resources/AppIcon.icns from Resources/AppIcon.svg after editing the SVG (inspect and commit the result; bundle.sh only copies it)
icon:
    #!/usr/bin/env bash
    set -euo pipefail
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    mkdir "$work/AppIcon.iconset"
    for size in 16 32 128 256 512; do
        sips -s format png -z "$size" "$size" Resources/AppIcon.svg \
            --out "$work/AppIcon.iconset/icon_${size}x${size}.png" > /dev/null
        sips -s format png -z "$((size * 2))" "$((size * 2))" Resources/AppIcon.svg \
            --out "$work/AppIcon.iconset/icon_${size}x${size}@2x.png" > /dev/null
    done
    iconutil -c icns "$work/AppIcon.iconset" -o Resources/AppIcon.icns
    echo "Wrote Resources/AppIcon.icns"

# Refresh Sources/Shared/PriceTable.swift from OpenAI's pricing page and OpenRouter's models API (review and commit the result; the app never fetches prices)
prices:
    python3 scripts/update-prices.py

# Move the build to ~/Applications/ouvi.app (the previous one is kept in .build) and open it
install: _quit
    #!/usr/bin/env bash
    set -euo pipefail
    if [ ! -d "{{build_app}}" ]; then
        echo "No build at {{build_app}}; run 'just build' first." >&2
        exit 1
    fi
    codesign --verify --deep --strict "{{build_app}}"
    mkdir -p "{{install_dir}}"
    if [ -L "{{app}}" ]; then
        echo "{{app}} is a symlink; remove it first." >&2
        exit 1
    fi
    if [ -e "{{app}}" ]; then
        # Keep the replaced app for rollback; only one previous copy is kept.
        rm -rf "{{previous_app}}"
        mv "{{app}}" "{{previous_app}}"
    fi
    mv "{{build_app}}" "{{app}}"
    echo "Installed {{app}}"
    open "{{app}}"

# Open the installed app
open:
    open "{{app}}"

# Open the folder holding app.log (content-free) in Finder
logs:
    #!/usr/bin/env bash
    set -euo pipefail
    state="${XDG_STATE_HOME:-}"
    # Relative XDG values are ignored, as the helper does.
    case "$state" in /*) ;; *) state="$HOME/.local/state" ;; esac
    folder="$state/ouvi/logs"
    if [ ! -d "$folder" ]; then
        echo "No logs yet at $folder; they appear once ouvi has run." >&2
        exit 1
    fi
    open "$folder"

# Remove ouvi: turn off its login item, then delete the app, settings, logs, saved API keys and microphone access
uninstall:
    #!/usr/bin/env bash
    set -euo pipefail
    helper=""
    for candidate in "{{app}}" "{{build_app}}" "{{previous_app}}"; do
        if [ -x "$candidate/Contents/Helpers/ouvi" ]; then
            helper="$candidate/Contents/Helpers/ouvi"
            break
        fi
    done
    if [ -z "$helper" ]; then
        echo "No ouvi app found at {{app}} or in .build." >&2
        exit 1
    fi
    # Relative XDG values are ignored, as the helper does.
    config="${XDG_CONFIG_HOME:-}"
    case "$config" in /*) ;; *) config="$HOME/.config" ;; esac
    state="${XDG_STATE_HOME:-}"
    case "$state" in /*) ;; *) state="$HOME/.local/state" ;; esac
    echo "This quits ouvi and permanently removes:"
    for candidate in "{{app}}" "{{build_app}}" "{{previous_app}}"; do
        if [ -e "$candidate" ]; then echo "  $candidate"; fi
    done
    echo "  its login item and microphone access"
    echo "  settings: $config/ouvi"
    echo "  logs and default saved transcripts: $state/ouvi"
    echo "  API keys saved for this settings folder (login Keychain, {{bundle_id}}.api-key)"
    read -r -p "Continue? [y/N] " answer
    if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
        echo "Nothing was removed."
        exit 0
    fi
    # Only the app itself can remove its login item.
    for candidate in "{{app}}" "{{build_app}}" "{{previous_app}}"; do
        if [ -x "$candidate/Contents/MacOS/ouvi" ]; then
            "$candidate/Contents/MacOS/ouvi" --unregister-login-item
            break
        fi
    done
    "{{just_executable()}}" --justfile "{{justfile()}}" _quit
    "$helper" uninstall --yes
    # Before deleting the app: tccutil resolves the bundle ID through it.
    if ! tccutil reset Microphone {{bundle_id}} > /dev/null 2>&1; then
        echo "Could not reset microphone access; remove ouvi under Privacy & Security > Microphone." >&2
    fi
    rm -rf "{{app}}" "{{build_app}}" "{{previous_app}}"
    echo "ouvi is uninstalled. The clone is left alone."

# Quit the menu bar app, so a bundle is never replaced under it. Matches the
# app's full path: the helper and the Homebrew-linked CLI are also named ouvi.
[private]
_quit:
    #!/usr/bin/env bash
    set -euo pipefail
    for candidate in "{{app}}" "{{build_app}}"; do
        pattern="^$candidate/Contents/MacOS/ouvi( |\$)"
        pkill -f "$pattern" || true
        while pgrep -f "$pattern" > /dev/null; do sleep 0.2; done
    done
