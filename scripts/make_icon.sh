#!/bin/bash
# Generates Resources/AppIcon.icns from a script-drawn .iconset (no asset catalog / actool).
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="Resources/AppIcon.icns"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

swiftc -O scripts/IconGenerator.swift -o "$TMP/icongen" 2>/dev/null
"$TMP/icongen" "$TMP/AppIcon.iconset" >/dev/null
iconutil --convert icns "$TMP/AppIcon.iconset" --output "$OUT"
echo "Icon: $OUT"
