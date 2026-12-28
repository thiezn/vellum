#!/bin/zsh
# Screenshots of the built app in a simulator: Tools/shoot.sh <device id> <output.png> [launch arguments...]
# Uses the build made by Tools/check.sh ios.
root=${0:A:h}/..
build=${VELLUM_BUILD:-${TMPDIR:-/tmp}/vellum-check}/ios/Build/Products/Debug-iphonesimulator/Vellum.app
device=$1; out=$2; shift 2
xcrun simctl bootstatus $device -b >/dev/null 2>&1
if [[ -z $SKIP_INSTALL ]]; then
  [[ -d $build ]] || { echo "no build at $build: run Tools/check.sh ios first"; exit 1 }
  xcrun simctl install $device $build 2>/dev/null || { echo "install failed"; exit 1 }
fi
xcrun simctl launch --terminate-running-process $device nl.mortimer.vellum "$@" >/dev/null 2>&1 || echo "launch failed"
sleep ${WAIT:-4}
xcrun simctl io $device screenshot $out >/dev/null 2>&1 && echo "saved $out"
