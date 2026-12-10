#!/bin/bash
#
# Builds the application and its installers on a Mac.
#
#     bash build.sh                 build dist/<Name>-<version>.dmg and .pkg
#     bash build.sh --pkg-only      build just the installer package
#     bash build.sh --install       ... and copy the app to /Applications and start it
#     bash build.sh --run           ... and start the app from the build folder
#     bash build.sh --clean         remove build/ and dist/
#
# Needs Xcode or the Xcode Command Line Tools (xcode-select --install). Nothing else.
#
# Settings can be given as environment variables, for example:
#
#     APP_NAME="Stacks" BUNDLE_ID="com.yourcompany.stacks" VERSION=1.0 bash build.sh
#     SIGN_IDENTITY="Developer ID Application: Your Company (TEAMID)" \
#     INSTALLER_IDENTITY="Developer ID Installer: Your Company (TEAMID)" \
#     NOTARY_PROFILE="notary" bash build.sh
#
set -euo pipefail

APP_NAME="${APP_NAME:-Cascade}"                   # product name shown to the user
BUNDLE_ID="${BUNDLE_ID:-com.example.Cascade}"     # change before distributing
VERSION="${VERSION:-0.2.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
MIN_MACOS="${MIN_MACOS:-13.0}"
ARCHS="${ARCHS:-}"                                # "arm64", "x86_64" or "arm64 x86_64"; default: both if possible
SIGN_IDENTITY="${SIGN_IDENTITY:--}"               # "-" signs ad hoc (for use on this Mac)
INSTALLER_IDENTITY="${INSTALLER_IDENTITY:-}"      # optional, signs the .pkg
NOTARY_PROFILE="${NOTARY_PROFILE:-}"              # optional, notarytool keychain profile

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
DIST="$ROOT/dist"
APP="$BUILD/$APP_NAME.app"

DO_INSTALL=0
DO_RUN=0
PKG_ONLY=0
for argument in "$@"; do
    case "$argument" in
        --install) DO_INSTALL=1 ;;
        --pkg-only) PKG_ONLY=1 ;;
        --run) DO_RUN=1 ;;
        --clean) rm -rf "$BUILD" "$DIST"; echo "Removed build/ and dist/"; exit 0 ;;
        -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $argument (see --help)"; exit 2 ;;
    esac
done

say() { printf '\n==> %s\n' "$1"; }
fail() { printf '\nERROR: %s\n' "$1" >&2; exit 1; }

# ---------------------------------------------------------------------------------------
# 1. Preconditions
# ---------------------------------------------------------------------------------------
[ "$(uname -s)" = "Darwin" ] || fail "This script has to run on a Mac."

if ! xcrun --find swiftc >/dev/null 2>&1; then
    fail "No Swift compiler found. Install Xcode from the App Store, or run:  xcode-select --install"
fi
SDK="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
[ -n "$SDK" ] && [ -d "$SDK" ] || fail "The macOS SDK was not found. Run:  xcode-select --install"

# The module name has to be a valid identifier.
MODULE="$(printf '%s' "$APP_NAME" | tr -cd 'A-Za-z0-9_')"
[ -n "$MODULE" ] || MODULE="App"
case "$MODULE" in [0-9]*) MODULE="App$MODULE" ;; esac

HOST_ARCH="$(uname -m)"
if [ -z "$ARCHS" ]; then
    if [ "$HOST_ARCH" = "arm64" ]; then ARCHS="arm64 x86_64"; else ARCHS="x86_64 arm64"; fi
    ARCHS_REQUESTED=0
else
    ARCHS_REQUESTED=1
fi

say "Building $APP_NAME $VERSION ($BUILD_NUMBER) for macOS $MIN_MACOS or later"
echo "    Compiler: $(xcrun swiftc --version 2>&1 | head -1)"
echo "    SDK:      $SDK"

rm -rf "$BUILD"
mkdir -p "$BUILD" "$DIST"

# ---------------------------------------------------------------------------------------
# 2. Compile (all sources as one module; no Xcode project or package manager involved)
# ---------------------------------------------------------------------------------------
SOURCES=()
while IFS= read -r file; do
    SOURCES+=("$file")
done < <(find "$ROOT/Sources/CascadeCore" "$ROOT/Sources/Cascade" -name '*.swift' | sort)
[ "${#SOURCES[@]}" -gt 0 ] || fail "No source files found under Sources/."

BUILT_ARCHS=""
for arch in $ARCHS; do
    mkdir -p "$BUILD/$arch"
    log="$BUILD/compile-$arch.log"
    echo "    Compiling for $arch (this takes a minute) ..."
    if xcrun swiftc -O -whole-module-optimization -swift-version 5 \
        -target "$arch-apple-macos$MIN_MACOS" -sdk "$SDK" \
        -module-name "$MODULE" \
        -o "$BUILD/$arch/$APP_NAME" \
        "${SOURCES[@]}" > "$log" 2>&1; then
        BUILT_ARCHS="$BUILT_ARCHS $arch"
        warnings="$(grep -c ' warning: ' "$log" || true)"
        [ "$warnings" = "0" ] || echo "      ($warnings compiler warnings, see build/compile-$arch.log)"
    else
        echo
        echo "    Compiling for $arch failed. First errors:"
        grep ' error: ' "$log" | head -25 | sed 's/^/      /' || true
        echo "    Full output: $log"
        if [ "$arch" = "$HOST_ARCH" ] || [ "$ARCHS_REQUESTED" = "1" ]; then
            fail "The build failed. Please send the file build/compile-$arch.log back so the errors can be fixed."
        fi
        echo "    Continuing without $arch: the app will only run on $HOST_ARCH Macs."
    fi
done
[ -n "$BUILT_ARCHS" ] || fail "Nothing was built."

BINARY="$BUILD/$APP_NAME"
set -- $BUILT_ARCHS
if [ "$#" -gt 1 ]; then
    lipo_inputs=()
    for arch in "$@"; do lipo_inputs+=("$BUILD/$arch/$APP_NAME"); done
    xcrun lipo -create -output "$BINARY" "${lipo_inputs[@]}"
else
    cp "$BUILD/$1/$APP_NAME" "$BINARY"
fi
echo "    Architectures: $(xcrun lipo -archs "$BINARY" 2>/dev/null || echo "$BUILT_ARCHS")"

# ---------------------------------------------------------------------------------------
# 3. Application bundle
# ---------------------------------------------------------------------------------------
say "Assembling $APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/$APP_NAME"
chmod 755 "$APP/Contents/MacOS/$APP_NAME"
printf 'APPL????' > "$APP/Contents/PkgInfo"

ICON_KEY=""
if [ -d "$ROOT/Resources/AppIcon.iconset" ] && xcrun iconutil -c icns "$ROOT/Resources/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns" >/dev/null 2>&1; then
    ICON_KEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
elif [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    ICON_KEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    $ICON_KEY
    <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null || fail "The generated Info.plist is not valid."

# ---------------------------------------------------------------------------------------
# 4. Code signature
# ---------------------------------------------------------------------------------------
# Files that came out of a downloaded archive can carry attributes (quarantine, Finder
# information) that do not belong in a signed bundle.
xattr -cr "$APP" 2>/dev/null || true
if [ "$SIGN_IDENTITY" = "-" ]; then
    say "Signing ad hoc (for use on this Mac; see README for distribution)"
    codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
else
    say "Signing with: $SIGN_IDENTITY"
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP"
fi
codesign --verify --strict "$APP" || fail "The code signature could not be verified."

# ---------------------------------------------------------------------------------------
# 5. Installers
# ---------------------------------------------------------------------------------------
DMG="$DIST/$APP_NAME-$VERSION.dmg"
PKG="$DIST/$APP_NAME-$VERSION.pkg"
if [ "$PKG_ONLY" = "0" ]; then
    say "Creating disk image"
    STAGE="$BUILD/dmg"
    rm -rf "$STAGE"; mkdir -p "$STAGE"
    ditto "$APP" "$STAGE/$APP_NAME.app"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
    if [ "$SIGN_IDENTITY" != "-" ]; then
        codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    fi
fi

say "Creating installer package"
PKGROOT="$BUILD/pkgroot"
rm -rf "$PKGROOT"; mkdir -p "$PKGROOT/Applications"
ditto "$APP" "$PKGROOT/Applications/$APP_NAME.app"
COMPONENTS="$BUILD/components.plist"
pkgbuild --analyze --root "$PKGROOT" "$COMPONENTS" >/dev/null
# Always install into /Applications, never "update" a copy found elsewhere (such as build/).
/usr/libexec/PlistBuddy -c "Set :0:BundleIsRelocatable false" "$COMPONENTS" >/dev/null 2>&1 || true
PKG_ARGS=(--root "$PKGROOT" --component-plist "$COMPONENTS" --identifier "$BUNDLE_ID.pkg" --version "$VERSION" --install-location /)
pkgbuild "${PKG_ARGS[@]}" "$BUILD/Application.pkg" >/dev/null
productbuild --synthesize --package "$BUILD/Application.pkg" "$BUILD/Distribution" >/dev/null
# Show setup instructions before installation and again on the completion screen.
sed -i '' '/<installer-gui-script[^>]*>/a\
    <welcome file="Welcome.txt"/>\
    <conclusion file="Completion.txt"/>
' "$BUILD/Distribution"
PRODUCT_ARGS=(--distribution "$BUILD/Distribution" --resources "$ROOT/Resources/Installer" --package-path "$BUILD")
if [ -n "$INSTALLER_IDENTITY" ]; then
    PRODUCT_ARGS+=(--sign "$INSTALLER_IDENTITY" --timestamp)
fi
productbuild "${PRODUCT_ARGS[@]}" "$BUILD/Release.pkg" >/dev/null
mv "$BUILD/Release.pkg" "$PKG"

if [ -n "$NOTARY_PROFILE" ]; then
    [ "$SIGN_IDENTITY" != "-" ] || fail "Notarization needs a Developer ID signature (set SIGN_IDENTITY)."
    say "Notarizing (this can take a few minutes)"
    if [ "$PKG_ONLY" = "0" ]; then
        xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
    fi
    if [ -n "$INSTALLER_IDENTITY" ]; then
        xcrun notarytool submit "$PKG" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$PKG"
    fi
fi

# ---------------------------------------------------------------------------------------
# 6. Done
# ---------------------------------------------------------------------------------------
say "Finished"
echo "    App:        $APP"
if [ "$PKG_ONLY" = "0" ]; then echo "    Disk image: $DMG"; fi
echo "    Installer:  $PKG"

if [ "$DO_INSTALL" = "1" ]; then
    say "Installing into /Applications"
    # Ask a running copy to quit; it puts every window back before it exits.
    pkill -x "$APP_NAME" >/dev/null 2>&1 && sleep 2 || true
    rm -rf "/Applications/$APP_NAME.app" 2>/dev/null \
        || fail "Could not replace /Applications/$APP_NAME.app (it may have been installed by the .pkg). Move it to the Trash and run this again."
    ditto "$APP" "/Applications/$APP_NAME.app"
    open "/Applications/$APP_NAME.app"
    echo "    Started /Applications/$APP_NAME.app"
elif [ "$DO_RUN" = "1" ]; then
    pkill -x "$APP_NAME" >/dev/null 2>&1 && sleep 2 || true
    open "$APP"
    echo "    Started $APP"
else
    echo
    echo "    Next: open $PKG to install $APP_NAME,"
    echo "    or run:  bash build.sh --install"
fi
echo
echo "    The first time it starts, macOS asks for Accessibility access:"
echo "    System Settings > Privacy & Security > Accessibility > switch on $APP_NAME."
if [ "$SIGN_IDENTITY" = "-" ]; then
    echo "    After every rebuild that entry belongs to the old build. If $APP_NAME keeps asking,"
    echo "    remove it from the list (or run: tccutil reset Accessibility $BUNDLE_ID) and add it again."
fi
