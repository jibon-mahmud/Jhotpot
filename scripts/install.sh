#!/bin/bash
# Builds (if needed) and installs Jhotpot.app into /Applications, then launches it.
#   scripts/install.sh            reuse build/Jhotpot.app if present, otherwise build it
#   scripts/install.sh --rebuild  always rebuild first
# The previous name, ClipFlow.app, is removed so only one copy is installed.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == "--rebuild" || ! -d build/Jhotpot.app ]]; then
    scripts/build_app.sh
fi

pkill -x Jhotpot 2>/dev/null && sleep 0.5 || true
pkill -x ClipFlow 2>/dev/null && sleep 0.5 || true
rm -rf /Applications/Jhotpot.app /Applications/ClipFlow.app
ditto build/Jhotpot.app /Applications/Jhotpot.app
open /Applications/Jhotpot.app
echo "Installed /Applications/Jhotpot.app"
