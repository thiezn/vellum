#!/bin/zsh
# Runs SwiftPM on VellumKit with the Metal toolchain on its path, which `swift build` does not find by itself.
#   Tools/kit.sh build | test --filter SceneCoreTests | run vellum-render lines /tmp/out
set -e
cache=${TMPDIR:-/tmp}/vellum-metal-toolchain
[[ -s $cache ]] || xcodebuild -showComponent MetalToolchain 2>/dev/null | sed -n 's/^Toolchain Identifier: //p' > $cache
export TOOLCHAINS=$(<$cache)
cmd=$1; shift
exec swift $cmd --package-path ${0:A:h}/../src/vellum/VellumKit "$@"
