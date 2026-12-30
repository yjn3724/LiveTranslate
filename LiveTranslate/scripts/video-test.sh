#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
compileNativeApp Sources/{Native,CaptionRules,Session,Capture,Film}.swift Tests/{Fixtures,RedWhite}.swift -o .build/FilmCheck
.build/FilmCheck "$@"
