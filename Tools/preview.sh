#!/bin/zsh
# Settled Mac preview of a SwiftUI file: Tools/preview.sh <Xcode window id> <Lab/LabView.swift> <output.png> [preview index]
# Xcode's own snapshot can catch an animation halfway, so this pictures the preview's window once it has come to rest.
t=$(mktemp)
${0:A:h}/xcode-mcp.py call RenderPreview "{\"workspaceIdentifier\":\"$1\",\"sourceFilePath\":\"vellum/vellum/$2\",\"previewDefinitionIndexInFile\":${4:-0},\"displayMode\":\"interactive\",\"snapshotDelay\":1}" > $t 2>&1
grep -q '"type": "error"\|errored' $t && { cat $t; exit 1 }
sleep ${WAIT:-3}
pid=$(pgrep -f "DerivedData/vellum-.*/Vellum.app/Contents/MacOS/Vellum" | tail -1)
id=$([[ -n $pid ]] && xcrun swift - $pid <<'S'
import CoreGraphics
import Foundation
let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
let mine = all.filter { $0[kCGWindowOwnerPID as String] as? Int == Int(CommandLine.arguments[1]) && $0[kCGWindowLayer as String] as? Int == 0 }
// The newest window is the preview's.
if let n = mine.compactMap({ $0[kCGWindowNumber as String] as? Int }).max() { print(n) }
S
)
[[ -n $id ]] && screencapture -x -o -l$id $3 && echo "saved $3" || { echo "no preview window"; exit 1 }
