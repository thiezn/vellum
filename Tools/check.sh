#!/bin/zsh
# Builds the app for macOS and iOS and runs every package test suite, side by side, each in its own build folder.
# Prints each problem once and a verdict per part. Exit code 0 means everything passed.
#   Tools/check.sh            everything
#   Tools/check.sh mac        only the named parts: mac, ios, phone (a Release build for real devices), tests
root=${0:A:h}/..
out=${VELLUM_BUILD:-${TMPDIR:-/tmp}/vellum-check}
parts=(${@:-mac ios phone tests})
[[ $# == 0 ]] && parts=(mac ios phone tests)
mkdir -p $out
rm -f $out/*.code
app() {
  xcodebuild -project $root/src/vellum/vellum.xcodeproj -scheme vellum -destination "generic/platform=$2" -derivedDataPath $out/$1 \
    ONLY_ACTIVE_ARCH=YES ARCHS=arm64 CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=$3 -configuration ${4:-Debug} build > $out/$1.log 2>&1
  echo $? > $out/$1.code
}
tests() {
  $root/Tools/kit.sh build --build-tests > $out/tests.log 2>&1 || { echo 1 > $out/tests.code; return }
  for suite in $root/src/vellum/VellumKit/Tests/*(/:t); do
    { $root/Tools/kit.sh test --skip-build --filter "^$suite\." > $out/$suite.log 2>&1; echo $? > $out/$suite.code } &
  done
  wait
  echo 0 > $out/tests.code
}
for part in $parts; do
  case $part in
    mac) app mac macOS YES & ;;
    ios) app ios "iOS Simulator" NO & ;;
    phone) app phone iOS NO Release & ;;
    tests) tests & ;;
  esac
done
wait
bad=0
for file in $out/*.code; do
  name=${file:t:r}
  if (( $(<$file) == 0 )); then
    echo "$name: passed $(sed -n 's/.*Test run with \([1-9][0-9]* tests\).*passed after \(.*\)\./(\1, \2)/p' $out/$name.log | tail -1)"
  else
    bad=1
    echo "$name: FAILED (log: $out/$name.log)"
    sed -E $'s/\x1b\\[[0-9;]*m//g; s/\x1b\\]8;;[^\\\\]*\\\\//g' $out/$name.log | grep -E "^/.*(error|warning): |^error: |recorded an issue" | grep -v "SwiftCompile\|CompileMetalFile" | awk '!s[$0]++' | sed "s#$HOME/Development/vellum/src/vellum/##g" | head -30 | cut -c1-330
  fi
done
exit $bad
