#!/usr/bin/env bash
# Builds an UNSIGNED FliPhoto.ipa for devices (no Apple developer account needed).
#
#   ios/scripts/ipa.sh                → ios/build/FliPhoto-<version>-unsigned.ipa
#
# The IPA has no signature and cannot be installed as is. Sign it yourself before installing
# (Xcode with your own team, or a sideloading tool that re-signs with your Apple ID).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS="$(cd "$HERE/.." && pwd)"
DERIVED="$IOS/build/DerivedData-device"
OUT="$IOS/build"
APP="$DERIVED/Build/Products/Release-iphoneos/FliPhoto.app"

rm -rf "$APP"
xcodebuild -project "$IOS/FliPhoto.xcodeproj" -scheme FliPhoto -sdk iphoneos -configuration Release \
  -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build \
  2>&1 | awk '/error:|warning:|BUILD (SUCCEEDED|FAILED)/ { print }' >&2
[[ -d "$APP" ]] || { echo "ipa.sh: build failed" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")"
STAGE="$(mktemp -d "$OUT/ipa-stage.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"
IPA="$OUT/FliPhoto-$VERSION-unsigned.ipa"
(cd "$STAGE" && zip -qry unsigned.ipa Payload)
entries="$(unzip -Z1 "$STAGE/unsigned.ipa")"
if ! grep -Fxq 'Payload/FliPhoto.app/PlugIns/FliPhotoWidget.appex/Info.plist' <<< "$entries"; then
  echo "ipa.sh: FliPhotoWidget.appex is missing from the IPA" >&2
  exit 1
fi
if grep -Eq '\.xctest(/|$)|UITests-Runner\.app(/|$)' <<< "$entries"; then
  echo "ipa.sh: a test bundle is present in the IPA" >&2
  exit 1
fi
mv -f "$STAGE/unsigned.ipa" "$IPA"
echo "$IPA"
