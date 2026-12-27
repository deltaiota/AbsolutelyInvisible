#!/bin/bash
set -euo pipefail

# Keep signing material out of command arguments and child process environments.
key=${SPARKLE_PRIVATE_ED_KEY:?Missing signing key}
unset SPARKLE_PRIVATE_ED_KEY
: "${SPARKLE_PUBLIC_ED_KEY:?Missing public key}" "${TAG:?Missing release tag}"
archive=updates/AbsolutelyInvisible.zip
feed=updates/appcast.xml
prefix="https://github.com/deltaiota/AbsolutelyInvisible/releases/download/$TAG/"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

ditto -xk "$archive" "$work"
app="$work/Absolutely Invisible.app"
codesign --verify --deep --strict "$app"
info() { plutil -extract "$1" raw "$app/Contents/Info.plist"; }
[[ $(info CFBundleIdentifier) == d.iota.AbsolutelyInvisible ]]
[[ $(info CFBundleShortVersionString) == "${TAG#v}" ]]
[[ $(info CFBundleVersion) =~ ^[1-9][0-9]*$ ]]
[[ $(info SUPublicEDKey) == "$SPARKLE_PUBLIC_ED_KEY" ]]
[[ $(info SUFeedURL) == https://github.com/deltaiota/AbsolutelyInvisible/releases/latest/download/appcast.xml ]]
for flag in SURequireSignedFeed SURequireFeedBundleIdentifier SUVerifyUpdateBeforeExtraction; do
    [[ $(info "$flag") == true ]]
done

notes=updates/AbsolutelyInvisible.md
[[ $(head -1 "$notes") == "# Absolutely Invisible ${TAG#v}" ]]
sparkle/bin/generate_appcast --ed-key-file - --embed-release-notes --maximum-deltas 0 --download-url-prefix "$prefix" updates <<< "$key"
sparkle/bin/sign_update --verify --ed-key-file - "$feed" <<< "$key"
xml() { xmllint --nonet --xpath "string($1)" "$feed"; }
[[ $(xml '/rss/channel/*[local-name()="bundleIdentifier"]') == d.iota.AbsolutelyInvisible ]]
[[ $(xml '/rss/channel/item/*[local-name()="version"]') == "$(info CFBundleVersion)" ]]
[[ $(xml '/rss/channel/item/enclosure/@url') == "${prefix}AbsolutelyInvisible.zip" ]]
[[ $(xml '/rss/channel/item/description') == *"Absolutely Invisible ${TAG#v}"* ]]
signature=$(xml '/rss/channel/item/enclosure/@*[local-name()="edSignature"]')
[[ -n "$signature" ]]
sparkle/bin/sign_update --verify --ed-key-file - "$archive" "$signature" <<< "$key"
