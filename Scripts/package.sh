#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TAG:?Set TAG to the release tag}"
[[ $TAG =~ ^v?[0-9]+(\.[0-9]+){1,2}$ ]] || exit 2
version=${TAG#v}
notes="ReleaseNotes/$version.md"
[[ $(head -1 "$notes") == "# Absolutely Invisible $version" ]]
out="build/releases/$TAG"
mkdir -p build/releases
[[ ! -e $out ]] || { echo "$out already exists" >&2; exit 1; }
work=$(mktemp -d build/releases/.package.XXXXXX)
trap 'rm -rf "$work"' EXIT
xcodebuild -quiet build -project AbsolutelyInvisible.xcodeproj -scheme AbsolutelyInvisible \
    -configuration Release -destination 'generic/platform=macOS' -derivedDataPath build \
    -onlyUsePackageVersionsFromResolvedFile CODE_SIGN_IDENTITY=-
app="$work/Absolutely Invisible.app"
ditto "build/Build/Products/Release/Absolutely Invisible.app" "$app"
info="$app/Contents/Info.plist"
[[ $(plutil -extract CFBundleShortVersionString raw "$info") == "$version" ]]
[[ $(plutil -extract CFBundleIdentifier raw "$info") == d.iota.AbsolutelyInvisible ]]
framework="$app/Contents/Frameworks/Sparkle.framework"
helpers="$framework/Versions/Current"
sign=(codesign --force --sign 'Apple Development' --options runtime --timestamp=none)
"${sign[@]}" --preserve-metadata=entitlements "$helpers/XPCServices/Downloader.xpc"
for helper in XPCServices/Installer.xpc Autoupdate Updater.app; do
    "${sign[@]}" "$helpers/$helper"
done
"${sign[@]}" "$framework"
"${sign[@]}" "$app"
codesign --verify --deep --strict "$app"
mkdir "$work/output"
ditto -ck --sequesterRsrc --keepParent "$app" "$work/output/AbsolutelyInvisible.zip"
cp "$notes" "$work/output/AbsolutelyInvisible.md"
(cd "$work/output" && shasum -a 256 AbsolutelyInvisible.zip > SHA256SUMS)
mv "$work/output" "$out"
echo "$out"
cat "$out/SHA256SUMS"
