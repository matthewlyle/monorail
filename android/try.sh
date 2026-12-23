#!/bin/zsh
# Opens tinytunes in a pretend Pixel. Extra words go to the emulator, such as -no-audio.
set -e
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}; adb=$sdk/platform-tools/adb; phone=emulator-5580
export ANDROID_HOME=$sdk ANDROID_SDK_ROOT=$sdk
if [ "$($adb -s $phone get-state 2>/dev/null)" != device ]; then
  nohup $sdk/emulator/emulator -avd tinytunes-pixel -port 5580 -gpu host "$@" >/dev/null 2>&1 &!
fi
$adb -s $phone wait-for-device shell 'while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 1; done'
$adb -s $phone install -r "${0:a:h}/tinytunes.apk"
$adb -s $phone shell am start -n com.matthewlyle.tinytunes/.MainActivity
