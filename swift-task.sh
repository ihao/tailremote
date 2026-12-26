#!/bin/bash
set -eu
cd "$(dirname "$0")/macos"
work="$(cd .. && pwd)/.cache"
mkdir -p "$work"
export CLANG_MODULE_CACHE_PATH="$work/clang" SWIFTPM_MODULECACHE_OVERRIDE="$work/manifest"
cmd="$1"; shift
exec swift "$cmd" --cache-path "$work/packages" --config-path "$work/config" --security-path "$work/security" -j 5 "$@"
