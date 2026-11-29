#!/usr/bin/env bash
# The four examples on a booted simulator, driven by the shell's steps (native/ios/run.sh), a
# screenshot at each pause. Each app's server must answer at <origin>, one at a time (serve each deploy build
# in turn); the bundles are native/ios/build.sh's.
#
#   test/conformance/ios-steps.sh <udid> <origin> <out dir> <app>
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
udid="$1"; origin="$2"; out="$3"; app="$4"
case "$app" in
  hello) steps="wait:3000 pause:before tap:Clicked wait:600 tap:Clicked wait:600 tap:Clicked wait:1000 pause:tapped dump" ;;
  tasks) steps="wait:3000 tap:Website_relaunch wait:2500 pause:list type:Order_new_signs tap:Add wait:2500 pause:added dump" ;;
  board) steps="wait:3000 tap:Cyd wait:3000 pause:boards tap:Acme_Rocket_Launch wait:3000 pause:board dump" ;;
  # Applause's button says its emoji and its count (12 on a fresh database).
  journal) steps="wait:3000 tap:A_field_guide_to_rain_sounds wait:2500 pause:post tap:12 wait:2500 pause:reacted dump" ;;
esac
"$repo/native/ios/run.sh" "$udid" "$(ls -d "$repo/native/ios/build/$app/"*.app)" "$origin" "$out" "ios-$app" "$steps"
