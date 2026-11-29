#!/usr/bin/env bash
# Runs a built app on a booted simulator, drives it with steps and takes screenshots
# (spike/one-runtime: the evidence for iOS).
#
#   native/ios/run.sh <udid> <App.app> <origin> <shots dir> <prefix> "<steps>" [--path /login]
#
# Installs the bundle, launches it at the server (`--origin`), with `--steps` (native/ios/src/shell.rs:
# `wait:<ms>`, `tap:<text>`, `type:<text>`, `enter`, `dump`, `pause:<name>`; `_` in a step's text is
# a space). At each `pause:<name>` it takes the simulator's screenshot as <shots dir>/<prefix>-<name>.png
# (`xcrun simctl io <udid> screenshot`) and lets the app go on. The app's log (its tmp/rocx.log in
# the simulator's container) is copied to <shots dir>/<prefix>.log at the end. The app is
# terminated after its last step.
set -euo pipefail

udid="$1"
bundle="$2"
origin="$3"
shots="$4"
prefix="$5"
steps="$6"
shift 6
extra=("$@")
id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Info.plist")"
mkdir -p "$shots"
xcrun simctl terminate "$udid" "$id" >/dev/null 2>&1 || true
xcrun simctl install "$udid" "$bundle"
data="$(xcrun simctl get_app_container "$udid" "$id" data)"
rm -f "$data/tmp/rocx.log" "$data"/tmp/go-*
xcrun simctl launch "$udid" "$id" --origin "$origin" --steps "$steps" ${extra[@]+"${extra[@]}"} >/dev/null
log="$data/tmp/rocx.log"
seen=0
deadline=$(( $(date +%s) + ${RUN_TIMEOUT:-120} ))
while true; do
    if [ -f "$log" ]; then
        lines=$(wc -l < "$log" | tr -d ' ')
        if [ "$lines" -gt "$seen" ]; then
            new="$(sed -n "$((seen + 1)),${lines}p" "$log")"
            seen=$lines
            while IFS= read -r line; do
                case "$line" in
                    *"rocx-step: paused "*)
                        name="${line##*rocx-step: paused }"
                        # Let the last frame reach the screen.
                        sleep 0.4
                        xcrun simctl io "$udid" screenshot "$shots/$prefix-$name.png" >/dev/null 2>&1
                        echo "run.sh: $shots/$prefix-$name.png" >&2
                        touch "$data/tmp/go-$name"
                        ;;
                    *"rocx-step: done"*)
                        cp "$log" "$shots/$prefix.log"
                        xcrun simctl terminate "$udid" "$id" >/dev/null 2>&1 || true
                        exit 0
                        ;;
                esac
            done <<< "$new"
        fi
    fi
    if [ "$(date +%s)" -gt "$deadline" ]; then
        echo "run.sh: timed out; the log so far:" >&2
        [ -f "$log" ] && tail -20 "$log" >&2 && cp "$log" "$shots/$prefix.log"
        xcrun simctl terminate "$udid" "$id" >/dev/null 2>&1 || true
        exit 1
    fi
    sleep 0.2
done
