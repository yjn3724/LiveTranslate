#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
compileNativeApp scripts/Icon.swift -o .build/icon-tool
.build/icon-tool
/usr/bin/iconutil -c icns .build/LiveTranslate.iconset -o Resources/LiveTranslate.icns
