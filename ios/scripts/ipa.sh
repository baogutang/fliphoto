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

xcodebuild -project "$IOS/FliPhoto.xcodeproj" -scheme FliPhoto -sdk iphoneos -configuration Release \
  -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build \
  | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" || true
[[ -d "$APP" ]] || { echo "ipa.sh: build failed" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"
IPA="$OUT/FliPhoto-$VERSION-unsigned.ipa"
rm -f "$IPA"
(cd "$STAGE" && zip -qry "$IPA" Payload)
echo "$IPA"
