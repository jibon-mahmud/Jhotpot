#!/bin/bash
# Security and privacy audit for the source tree and the built app. Fails on any finding.
#
#   scripts/audit.sh            checks sources, then build/Jhotpot.app if it exists
#
# Checks:
#  1. No networking APIs anywhere in Sources (the app must have no network code). The only
#     allowed web addresses are the two About-page links, which macOS opens in the browser.
#  2. No print/NSLog outside debug-only files, and every os.Logger interpolation is an explicit
#     `privacy: .public` count/name (clipboard content, queries and keystrokes must never be logged).
#  3. No Xcode-only macros (@State, #Preview).
#  4. The entitlements file grants nothing.
#  5. The built app: Hardened Runtime on, valid signature, no entitlements, LSUIElement set.
set -uo pipefail
cd "$(dirname "$0")/.."

FAIL=0
pass() { printf '  \033[32mok\033[0m   %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAIL=1; }

echo "Source checks"

NET="$(grep -rnE 'URLSession|NWConnection|NWListener|NWPathMonitor|import Network|CFSocket|CFStream|WKWebView|URLRequest|SCNetworkReachability|URL\(string: *"https?:' Sources \
     | grep -vE '^Sources/ClipFlow/Settings/AboutSettingsView\.swift:[0-9]+: *Link\(destination: URL\(string: "https://(jibonmahmud\.com|wa\.me/8801760410113)"\)' || true)"
[[ -z "$NET" ]] && pass "no networking APIs" || { fail "networking APIs found:"; echo "$NET"; }

PRINTS="$(grep -rnE '\bprint\(|NSLog\(' Sources | grep -v '/Debug' || true)"
[[ -z "$PRINTS" ]] && pass "no print/NSLog outside debug-only files" || { fail "print/NSLog found:"; echo "$PRINTS"; }

# Every interpolation inside a log call must be marked privacy: .public (only counts/names are logged).
LEAKS="$(grep -rnE 'log\.(info|debug|error|warning|notice|fault)\(' Sources \
    | perl -ne '$i = () = /\\\(/g; $p = () = /privacy: \.public/g; print if $i > $p' || true)"
[[ -z "$LEAKS" ]] && pass "log statements interpolate only explicit public counts/names" || { fail "log interpolation without privacy: .public:"; echo "$LEAKS"; }

MACROS="$(grep -rnE '@State[[:space:]]|#Preview' Sources | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)"
[[ -z "$MACROS" ]] && pass "no Xcode-only macros" || { fail "@State/#Preview found:"; echo "$MACROS"; }

if /usr/libexec/PlistBuddy -c "Print" Resources/ClipFlow.entitlements 2>/dev/null | grep -q '='; then
    fail "entitlements file grants something"
else
    pass "entitlements file is empty"
fi

APP="build/Jhotpot.app"
if [[ -d "$APP" ]]; then
    echo "Built app checks ($APP)"
    if codesign --verify --strict "$APP" 2>/dev/null; then pass "signature valid"; else fail "signature invalid"; fi
    FLAGS="$(codesign -dv "$APP" 2>&1 | grep -o 'flags=[^ ]*' || true)"
    [[ "$FLAGS" == *runtime* ]] && pass "Hardened Runtime on ($FLAGS)" || fail "Hardened Runtime missing ($FLAGS)"
    ENT="$(codesign -d --entitlements - "$APP" 2>/dev/null | grep -c '<key>' || true)"
    [[ "$ENT" == "0" ]] && pass "no entitlements in signature" || fail "signature has $ENT entitlement(s)"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$APP/Contents/Info.plist" 2>/dev/null)" == "true" ]] \
        && pass "LSUIElement (no Dock icon)" || fail "LSUIElement not set"
else
    echo "(build/Jhotpot.app not found; run scripts/build_app.sh to include built-app checks)"
fi

echo
if [[ $FAIL -eq 0 ]]; then echo "Audit passed."; else echo "Audit FAILED."; fi
exit $FAIL
