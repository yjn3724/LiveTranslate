#!/bin/bash
# Source before any compilation. Keep every explicitly managed cache on the project volume.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$ROOT"
export TMPDIR="$ROOT/.build/tmp/"
export CLANG_MODULE_CACHE_PATH="$ROOT/.build/cache/clang"
export SWIFT_MODULE_CACHE_PATH="$ROOT/.build/cache/swift"
export SWIFTPM_MODULECACHE_OVERRIDE="$SWIFT_MODULE_CACHE_PATH"
export XDG_CACHE_HOME="$ROOT/.build/cache"
export LLVM_CACHE_DIR="$ROOT/.build/cache/llvm"
export CCHROOT="$ROOT/.build/cache"
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH" "$SWIFT_MODULE_CACHE_PATH" "$LLVM_CACHE_DIR" logs
SDK="$(xcrun --show-sdk-path)"
function compileNativeApp() {
    xcrun swiftc -target arm64-apple-macos26.0 -sdk "$SDK" -swift-version 5 -parse-as-library -module-cache-path "$SWIFT_MODULE_CACHE_PATH" -Xcc "-fmodules-cache-path=$CLANG_MODULE_CACHE_PATH" "$@"
}
