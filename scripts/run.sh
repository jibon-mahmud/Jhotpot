#!/bin/bash
# Development loop: build a native-arch app bundle, stop any running copy, launch the new one.
# Running the real .app (not `swift run`) matters: permissions such as Accessibility are tied to it.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build_app.sh --native
pkill -x Jhotpot 2>/dev/null && sleep 0.5 || true
pkill -x ClipFlow 2>/dev/null && sleep 0.5 || true
open build/Jhotpot.app
echo "Jhotpot is running. Look for its icon in the menu bar."
