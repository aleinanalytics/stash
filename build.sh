#!/bin/zsh
# Builds Stash.app with the Swift compiler alone (Xcode is not required).
#
#   ./build.sh            build into build/Stash.app
#   ./build.sh install    build, copy to /Applications and open it
#   ./build.sh release    build a universal binary and zip it into dist/
#
# Environment:
#   VERSION=1.2.0 BUILD=7     version numbers (default 0.1.0 / 1)
#   ARCHS="arm64"             architectures (default: this Mac's for build/install, both for release)
#   SIGN_ID="Developer ID Application: ..."   sign with a real certificate instead of ad-hoc
set -euo pipefail
cd "${0:A:h}"

VERSION=${VERSION:-0.1.0}
BUILD=${BUILD:-1}
MIN_MACOS=14.0
MODE=${1:-build}
if [[ -z "${ARCHS:-}" ]]; then
  [[ "$MODE" == release ]] && ARCHS="arm64 x86_64" || ARCHS=$(uname -m)
fi

APP=build/Stash.app
WIDGET=$APP/Contents/PlugIns/StashWidget.appex
OBJ=build/obj
SWIFT_FLAGS=(-O -swift-version 5)

rm -rf "$APP" "$OBJ"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$WIDGET/Contents/MacOS" "$WIDGET/Contents/Resources" "$OBJ"

app_bins=() widget_bins=()
for arch in ${=ARCHS}; do
  target=$arch-apple-macos$MIN_MACOS
  echo "Compiling app ($arch)"
  swiftc $SWIFT_FLAGS -target $target -module-name Stash \
    Sources/Shared/*.swift Sources/App/*.swift -o $OBJ/Stash-$arch
  echo "Compiling widget ($arch)"
  # Xcode starts every app extension at _NSExtensionMain; without it the widget never shows up.
  swiftc $SWIFT_FLAGS -target $target -module-name StashWidget -parse-as-library -application-extension \
    Sources/Shared/*.swift Sources/Widget/*.swift \
    -Xlinker -e -Xlinker _NSExtensionMain -o $OBJ/StashWidget-$arch
  app_bins+=$OBJ/Stash-$arch
  widget_bins+=$OBJ/StashWidget-$arch
done
lipo -create $app_bins -output "$APP/Contents/MacOS/Stash"
lipo -create $widget_bins -output "$WIDGET/Contents/MacOS/StashWidget"

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Widget-Info.plist > "$WIDGET/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
for lang in Resources/*.lproj; do
  cp -R $lang "$APP/Contents/Resources/"
  cp -R $lang "$WIDGET/Contents/Resources/"
done

# Sign inside out: the widget first (with its sandbox), then the app.
if [[ -n "${SIGN_ID:-}" ]]; then
  SIGN=(--sign "$SIGN_ID" --options runtime --timestamp)
else
  SIGN=(--sign -)
fi
codesign --force $SIGN --entitlements Resources/Widget.entitlements "$WIDGET"
codesign --force $SIGN "$APP"
codesign --verify --strict "$APP"
echo "Built $APP ($VERSION, ${ARCHS})"

case $MODE in
  install)
    pkill -x Stash 2>/dev/null && sleep 0.5 || true
    rm -rf /Applications/Stash.app
    ditto "$APP" /Applications/Stash.app
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R /Applications/Stash.app
    open /Applications/Stash.app
    echo "Installed in /Applications/Stash.app"
    ;;
  release)
    mkdir -p dist
    ZIP=dist/Stash-$VERSION.zip
    rm -f $ZIP
    ditto -c -k --keepParent "$APP" $ZIP
    shasum -a 256 $ZIP
    echo "Release archive: $ZIP"
    ;;
esac
