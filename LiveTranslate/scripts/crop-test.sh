#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
compileNativeApp Sources/{Native,CaptionRules,Session,Capture,Film,Views,CropEditor}.swift Tests/{Fixtures,CropCheck}.swift -o .build/CropCheck
.build/CropCheck "$@"
