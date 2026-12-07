#!/bin/bash
# Builds Jhotpot.app with only the Command Line Tools (no Xcode).
#
#   scripts/build_app.sh            universal release build (arm64 + x86_64, falls back to native)
#   scripts/build_app.sh --native   release build for this Mac's architecture only (faster)
#
# Output: build/Jhotpot.app
set -euo pipefail
cd "$(dirname "$0")/.."

# The app is called Jhotpot; the Swift package product is still "ClipFlow" internally.
# The bundle identifier stays dev.clipflow.ClipFlow so history, settings, the Keychain key and
# privacy permissions carry over from earlier ClipFlow builds.
PRODUCT="ClipFlow"
APP_NAME="Jhotpot"
BUNDLE_ID="dev.clipflow.ClipFlow"
MIN_MACOS="15.0"
SIGN_IDENTITY_NAME="ClipFlow Local Signing"
APP="build/$APP_NAME.app"

NATIVE_ONLY=0
[[ "${1:-}" == "--native" ]] && NATIVE_ONLY=1

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[33mwarning:\033[0m %s\n' "$*" >&2; }

# --- 0. Guard against Xcode-only macros -------------------------------------
# @State is an external macro in the macOS 27 SDK and #Preview always is; their plugins ship
# only with Xcode, so either one breaks a Command Line Tools build.
# (Comment lines are ignored.)
MACRO_USES="$(grep -rnE '@State[[:space:]]|#Preview' Sources | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)"
if [[ -n "$MACRO_USES" ]]; then
    echo "error: Sources use @State or #Preview, which need Xcode's macro plugins:" >&2
    echo "$MACRO_USES" >&2
    exit 1
fi

# --- 1. Compile --------------------------------------------------------------
NATIVE_ARCH="$(uname -m)"
ARCHS=("$NATIVE_ARCH")
if [[ $NATIVE_ONLY -eq 0 ]]; then
    [[ "$NATIVE_ARCH" == "arm64" ]] && ARCHS=(arm64 x86_64) || ARCHS=(x86_64 arm64)
fi

BINARIES=()
SLICES="build/slices"
rm -rf "$SLICES" && mkdir -p "$SLICES"
for arch in "${ARCHS[@]}"; do
    step "Building release binary for $arch"
    triple="$arch-apple-macosx$MIN_MACOS"
    # A separate scratch folder per architecture: cross-triple builds in the default .build folder
    # overwrite each other's output and break `swift test`'s macro plugin setup.
    scratch=".build/app-$arch"
    if swift build -c release --triple "$triple" --scratch-path "$scratch" --product "$PRODUCT"; then
        bin_dir="$(swift build -c release --triple "$triple" --scratch-path "$scratch" --show-bin-path)"
        cp "$bin_dir/$PRODUCT" "$SLICES/$APP_NAME-$arch"
        BINARIES+=("$SLICES/$APP_NAME-$arch")
    elif [[ "$arch" != "$NATIVE_ARCH" ]]; then
        warn "could not build for $arch with this toolchain; continuing with $NATIVE_ARCH only"
    else
        echo "error: native build failed" >&2
        exit 1
    fi
done

# --- 2. Assemble the bundle by hand -------------------------------------------
step "Assembling $APP"
rm -rf "$APP" build/ClipFlow.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

if [[ ${#BINARIES[@]} -gt 1 ]]; then
    lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/$APP_NAME"
else
    cp "${BINARIES[0]}" "$APP/Contents/MacOS/$APP_NAME"
fi
echo "Architectures: $(lipo -archs "$APP/Contents/MacOS/$APP_NAME")"

cp Resources/Info.plist "$APP/Contents/Info.plist"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Localized .strings files (plain .strings, no String Catalog).
for lproj in Resources/*.lproj; do
    [[ -d "$lproj" ]] && cp -R "$lproj" "$APP/Contents/Resources/"
done

# App icon from a script-drawn .iconset.
[[ -f Resources/AppIcon.icns ]] || scripts/make_icon.sh
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# --- 3. Sign (Hardened Runtime) -----------------------------------------------
# A stable self-signed identity (scripts/setup_signing.sh) keeps the code identity the same across
# rebuilds, so the Accessibility permission does not have to be granted again after every build.
step "Signing"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$SIGN_IDENTITY_NAME\""; then
    IDENTITY="$SIGN_IDENTITY_NAME"
    echo "Using stable identity: $IDENTITY"
else
    IDENTITY="-"
    warn "signing ad-hoc. macOS may ask for Accessibility again after each rebuild."
    warn "run scripts/setup_signing.sh once to create a stable local signing identity."
fi

codesign --force --options runtime --timestamp=none \
    --identifier "$BUNDLE_ID" \
    --entitlements Resources/ClipFlow.entitlements \
    --sign "$IDENTITY" \
    "$APP"
codesign --verify --strict --verbose=1 "$APP"

step "Done: $APP"
