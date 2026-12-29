#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/ModuleCache
xcrun swiftc -module-cache-path "$PWD/build/ModuleCache" \
    Sources/NotesEnhancer/Commands.swift Sources/NotesEnhancer/RefreshScheduler.swift Tests/CommandChecks.swift -o build/CommandChecks
build/CommandChecks
