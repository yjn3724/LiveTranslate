#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
compileNativeApp Sources/CaptionRules.swift Tests/{Fixtures,Check}.swift -o .build/Check
.build/Check
