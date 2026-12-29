#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/ModuleCache
xcrun swiftc -module-cache-path "$PWD/build/ModuleCache" \
    Sources/NotesEnhancer/Commands.swift Sources/NotesEnhancer/CommandPanel.swift Sources/NotesEnhancer/EditorPanels.swift Sources/NotesEnhancer/TypingPause.swift \
    Tests/PanelChecks.swift -o build/PanelChecks
build/PanelChecks
