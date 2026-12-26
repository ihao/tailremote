#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
src="$PWD"
out="${1:-$src/release}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
app="$out/TailRemote · Headscale.app"
if [[ -e "$app" ]]; then echo '请选择空的构建目录。' >&2;exit 1;fi
export TAILRTC_MBEDTLS_PREFIX="$PWD/tailrtc/.deps/mbedtls-min"
export TAILRTC_DTLS_SERVER_ONLY=1
bash tailrtc/scripts/build_mbedtls_min.sh
args=(-c release --product TailRemote -Xswiftc -DTAILREMOTE_RELEASE_APP -Xswiftc -Osize -Xcc -Oz -Xlinker -dead_strip)
bash swift-task.sh build "${args[@]}"
product="$(bash swift-task.sh build -c release --show-bin-path)"
bin="$app/Contents/MacOS/TailRemoteHeadscale"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources" "$app/Contents/Library/LaunchDaemons"
cp macos/Packaging/Info.plist "$app/Contents/"
cp macos/Packaging/TailRemote.icns "$resources/"
cp macos/Packaging/local.naban.TailRemoteHeadscale.daemon.plist "$app/Contents/Library/LaunchDaemons/"
cp "$product/TailRemote" "$bin"
if [[ -f .headscale-local.plist && -z "${HEADSCALE_SIGN_IDENTITY:-}" ]]; then
    plutil -lint .headscale-local.plist
    cp .headscale-local.plist "$resources/HeadscaleNetwork.plist"
fi
cp -R web "$resources/Web"
# Scope offline translations to the macOS package. Keep other upstream platforms unchanged.
grep -Fq '__TAILREMOTE_I18N_BASE__' web/i18n.js
printf '%s\n' 'globalThis.__TAILREMOTE_I18N_BASE__ = "/i18n";' | cat - web/i18n.js > "$resources/Web/i18n.js"
cp LICENSE THIRD_PARTY_LICENSES.md HEADSCALE.md "$resources/"
cp tailrtc/.deps/src/mbedtls-3.6.8/LICENSE "$resources/MBEDTLS-LICENSE.txt"
COPYFILE_DISABLE=1 tar -czf "$resources/Source.tar.gz" --exclude=.build --exclude=.deps --exclude=__pycache__ --exclude=.DS_Store macos/Sources macos/Tests macos/Package.swift macos/Packaging tailrtc web shared LICENSE THIRD_PARTY_LICENSES.md HEADSCALE.md build-headscale.sh swift-task.sh updates scripts/ahao-follow.py tests/macos/test_ahao_follow.py
if [[ -n "${HEADSCALE_SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$HEADSCALE_SIGN_IDENTITY" "$app"
else
    codesign --force --options runtime --timestamp=none --sign - "$app"
fi
codesign --verify --deep --strict "$app"
"$bin" --test-parser
printf '%s\n' "$app"
