#!/bin/zsh
# Renders a SwiftUI preview on the Mac through Xcode's MCP server.
#   Tools/preview.sh <window id> <file inside the project, e.g. Lab/LabView.swift> <output.png> [preview index]
t=$(mktemp)
${0:A:h}/xcode-mcp.py call RenderPreview "{\"workspaceIdentifier\":\"$1\",\"sourceFilePath\":\"vellum/vellum/$2\",\"previewDefinitionIndexInFile\":${4:-0},\"displayMode\":\"interactive\",\"snapshotDelay\":${DELAY:-3}}" > $t 2>&1
f=$(sed -n 's/.*"path": "\(.*png\)".*/\1/p' $t)
if [[ -n $f ]]; then cp "$f" $3 && echo "saved $3"; else head -c 900 $t; exit 1; fi
