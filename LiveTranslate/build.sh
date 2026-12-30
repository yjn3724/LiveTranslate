#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/scripts/env.sh"
if [[ ! -s Resources/LiveTranslate.icns || scripts/Icon.swift -nt Resources/LiveTranslate.icns ]]; then bash scripts/icon.sh; fi
compileNativeApp -O -whole-module-optimization Sources/*.swift Tests/Fixtures.swift -o .build/LiveTranslate
APP="$ROOT/LiveTranslate.app"
if [[ -e "$APP/Contents/Resources/ja1.wav" ]]; then
    echo "请在干净的目录中构建，避免旧版测试资源进入新包。" >&2
    exit 1
fi
mkdir -p "$APP/Contents/"{MacOS,Resources}
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ -f Resources/LiveTranslate.icns ]]; then
  cp Resources/LiveTranslate.icns "$APP/Contents/Resources/"
  plutil -replace CFBundleIconFile -string LiveTranslate "$APP/Contents/Info.plist"
fi
install -m 755 .build/LiveTranslate "$APP/Contents/MacOS/LiveTranslate"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
