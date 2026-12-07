#!/bin/bash
# Runs the ClipFlowCore unit tests (Swift Testing) with only the Command Line Tools.
#
#   scripts/test.sh                       all tests (Keychain test skipped)
#   CLIPFLOW_KEYCHAIN_TESTS=1 scripts/test.sh   also exercise the real Keychain
#
# Why a wrapper: with the Command Line Tools, SwiftPM's incremental build sometimes forgets to load
# the Swift Testing macro plugin after a source file changes ("plugin for module 'TestingMacros' not
# found"). Passing the plugin folder explicitly makes every run reliable. Plain `swift test` still
# works on a clean build.
set -euo pipefail
cd "$(dirname "$0")/.."

TOOLCHAIN_BIN="$(dirname "$(xcrun --find swift)")"
PLUGINS="$TOOLCHAIN_BIN/../lib/swift/host/plugins/testing"

ARGS=()
if [[ -d "$PLUGINS" ]]; then
    ARGS+=(-Xswiftc -plugin-path -Xswiftc "$(cd "$PLUGINS" && pwd)")
fi

swift test "${ARGS[@]}" "$@"
