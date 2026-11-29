#!/usr/bin/env bash
# Drives an app's APK (native/android/build/<app>/<app>.apk) on an emulator, by the views
# uiautomator reports. ANDROID_SERIAL picks the emulator (emulator-5560 by default).
#
#   android.sh open <app> <port> <path>   installed, started at <path> (serve it on the port it was built for)
#   android.sh texts | fields              the views' texts (or text fields) and bounds
#   android.sh tap <text>                  the centre of the first view whose text contains it
#   android.sh type <text> | key <KEYCODE> | xy <x> <y> | swipe <x1> <y1> <x2> <y2> | shot <file.png> | close <app>
adb="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb -s ${ANDROID_SERIAL:-emulator-5560}"
repo="$(cd "$(dirname "$0")/../.." && pwd)"
dump() { $adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; $adb exec-out cat /sdcard/ui.xml; }
case "$1" in
  open)
    $adb install -r "$repo/native/android/build/$2/$2.apk" >/dev/null
    $adb shell am force-stop "dev.rocx.example.$2"
    $adb shell am start -W -n "dev.rocx.example.$2/dev.rocx.phone.RocxActivity" --es origin "http://10.0.2.2:$3" --es path "$4" | grep -E "Status|TotalTime" ;;
  texts) dump | tr '<' '\n' | grep -oE '(text|content-desc)="[^"]+"[^>]*bounds="[^"]*"' | sed -E 's/" .*bounds=/" /' ;;
  fields) dump | tr '<' '\n' | grep -E 'EditText' | grep -oE 'text="[^"]*"|bounds="[^"]*"' | paste - - ;;
  tap)
    b=$(dump | tr '<' '\n' | grep -E "(text|content-desc)=\"[^\"]*$2" | head -1 | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' | grep -oE '[0-9]+')
    set -- $b
    [ -z "${4:-}" ] && { echo "no view says it"; exit 1; }
    $adb shell input tap $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 )) ;;
  type) $adb shell input text "$2" ;;
  key) $adb shell input keyevent "$2" ;;
  xy) $adb shell input tap "$2" "$3" ;;
  swipe) $adb shell input swipe "$2" "$3" "$4" "$5" 400 ;;
  shot) $adb exec-out screencap -p > "$2" ;;
  close) $adb shell am force-stop "dev.rocx.example.$2"; $adb uninstall "dev.rocx.example.$2" >/dev/null ;;
esac
