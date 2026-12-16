#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo"
if [[ "$(uname -s)" != Darwin ]] || ! command -v xcodebuild >/dev/null; then
  echo "需要 macOS 和 Xcode。Windows 可通过仓库中的 GitHub Actions 工作流编译。" >&2
  exit 1
fi

temp="$(mktemp -d "${TMPDIR:-/tmp}/deepseek-ipa.XXXXXX")"
trap 'rm -rf "$temp"' EXIT

xcodebuild \
  -project DeepSeekAPI.xcodeproj \
  -scheme DeepSeekAPI \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$temp/DerivedData" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
  build

app="$temp/DerivedData/Build/Products/Release-iphoneos/DeepSeekAPI.app"
binary="$app/DeepSeekAPI"
test -s "$binary"
test -s "$app/Info.plist"
xcrun lipo "$binary" -verify_arch arm64
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleSupportedPlatforms:0' "$app/Info.plist")" = iPhoneOS

if /usr/bin/codesign -d "$app" >/dev/null 2>&1; then
  /usr/bin/codesign --remove-signature "$app"
fi
rm -rf "$app/_CodeSignature"
rm -f "$app/embedded.mobileprovision"

mkdir -p "$temp/package/Payload" "$repo/dist"
mv "$app" "$temp/package/Payload/DeepSeekAPI.app"
python3 scripts/package-ipa.py "$temp/package/Payload/DeepSeekAPI.app" "$temp/DeepSeekAPI-unsigned.ipa"
unzip -tq "$temp/DeepSeekAPI-unsigned.ipa"
mv -f "$temp/DeepSeekAPI-unsigned.ipa" "$repo/dist/DeepSeekAPI-unsigned.ipa"
echo "IPA: $repo/dist/DeepSeekAPI-unsigned.ipa"
