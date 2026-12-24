#!/bin/bash
# Uso: build.sh app|dmg
# Opcional: SIGN_ID="Developer ID Application: ..." e NOTARY_PROFILE=<perfil do notarytool>
set -euo pipefail
cd "$(dirname "$0")/.."

# Pasta oculta: em dist/, o Spotlight mostraria o app em dobro com o de Aplicativos.
APP=.build/app/Vitals.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
DMG="dist/Vitals-$VERSION.dmg"
SIGN_ID="${SIGN_ID:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

if [[ -n "$NOTARY_PROFILE" && -z "$SIGN_ID" ]]; then
  echo "NOTARY_PROFILE exige SIGN_ID" >&2
  exit 1
fi

swift build -c release
rm -rf "$APP"
mkdir -p dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Vitals "$APP/Contents/MacOS/Vitals"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
swift scripts/icon.swift "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

if [[ -n "$SIGN_ID" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
[[ "${1:-app}" == dmg ]] || exit 0

mkdir "$WORK/dmg"
ditto "$APP" "$WORK/dmg/Vitals.app"
ln -s /Applications "$WORK/dmg/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname Vitals -srcfolder "$WORK/dmg" -format UDZO "$DMG"

if [[ -n "$SIGN_ID" ]]; then
  codesign --timestamp --sign "$SIGN_ID" "$DMG"
fi
if [[ -n "$NOTARY_PROFILE" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi
find dist -maxdepth 1 -name "Vitals-*.dmg" ! -name "$(basename "$DMG")" -delete
echo "Gerado: $DMG"
