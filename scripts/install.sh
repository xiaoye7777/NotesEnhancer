#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
destination="$HOME/Applications/NotesEnhancer.app"
if [[ -e "$destination" || -L "$destination" ]]; then
    echo "已安装。更新前请退出 NotesEnhancer，将原应用移出个人应用程序目录后再试。" >&2
    exit 1
fi
./scripts/build.sh
mkdir -p "$HOME/Applications"
ditto build/NotesEnhancer.app "$destination"
codesign --verify --strict "$destination"
echo "已安装到 $destination"
