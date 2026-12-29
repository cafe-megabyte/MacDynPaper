#!/bin/zsh
# Makes the files of a new release from the notarized app: the disk image and the update feed.
#
#   Scripts/release.sh ~/Desktop/MacDynPaper.app [notes.md]
#
# Next to the app it writes
#   MacDynPaper.dmg    for people, and what Sparkle downloads
#   appcast.xml        the feed: tells installed copies about the new version
# Both belong into the GitHub release "v<version>". Installed copies read the feed of the latest
# release (SUFeedURL in Support/MacDynPaper-Info.plist), so every release needs its own appcast.xml.
# The notes (Markdown) appear in the update window.
#
# For every version:
#   1. Raise MARKETING_VERSION in Config/Version.xcconfig, commit and push.
#   2. In Xcode: Product > Archive, then Distribute App > Direct Distribution, and export the notarized app.
#   3. Run this script.
#   4. On GitHub create the release "v<version>", attach both files and publish it as the latest release.
#
# Once, before the first release: create the key that signs the updates, and put its public half into the app.
#   Vendor/Sparkle/bin/generate_keys
#   /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $(Vendor/Sparkle/bin/generate_keys -p)" Support/MacDynPaper-Info.plist
# Keep a copy of the private key in a safe place (generate_keys -x <file> exports it, -f <file> imports it on
# another Mac), and never put it into the repository.
#
# Works offline. The private key that signs the update is in the login keychain (Vendor/Sparkle/bin/
# generate_keys). Options for trying the script out:
#   --test                    accepts an app that is not notarized
#   SPARKLE_KEY_FILE=<file>   private key from a file instead of the keychain
set -euo pipefail

SCRIPTS=${0:A:h}
SPARKLE=${SCRIPTS:h}/Vendor/Sparkle/bin

fail() { print -u2 -- "error: $*"; exit 1; }

test=no
[[ "${1:-}" == --test ]] && { test=yes; shift; }
(( $# == 1 || $# == 2 )) || { print -u2 "usage: ${0:t} [--test] <app> [notes.md]"; exit 64; }
app=${1:A}
notes=${2:+${2:A}}
[[ -d "$app/Contents" ]] || fail "$1 is not an app"
[[ -z "$notes" || -f "$notes" ]] || fail "$2 not found"
[[ -z "$notes" || "$notes" == *.(md|txt|html) ]] || fail "the notes must be a .md, .txt or .html file"

info() { plutil -extract "$1" raw -o - "$app/Contents/Info.plist" 2>/dev/null || true; }
name=${app:t:r}
version=$(info CFBundleShortVersionString)
feed=$(info SUFeedURL)
key=$(info SUPublicEDKey)
repository=${feed%/releases/latest/download/appcast.xml}

# Mistakes that would only show on other people's Macs.
[[ "$repository" == https://github.com/*/* && "$repository" != "$feed" ]] || fail "unexpected SUFeedURL: $feed"
[[ -n "$key" ]] || fail "the app has no public key (SUPublicEDKey), see the top of this script"
if [[ -z "${SPARKLE_KEY_FILE:-}" ]]; then
  [[ "$("$SPARKLE/generate_keys" -p)" == "$key" ]] || fail "the private key in the keychain does not belong to the app's public key"
fi
if [[ "$test" == no ]]; then
  xcrun stapler validate -q "$app" || fail "the app is not notarized (or the ticket is not stapled)"
  spctl --assess --type execute "$app" || fail "macOS would not open the app"
fi

"$SCRIPTS/make_dmg.sh" "$app"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "${app:h}/$name.dmg" "$work/"
[[ -z "$notes" ]] || cp "$notes" "$work/$name.${notes:e}"

print -- "Creating the update feed"
keyOptions=()
[[ -z "${SPARKLE_KEY_FILE:-}" ]] || keyOptions=(--ed-key-file "$SPARKLE_KEY_FILE")
"$SPARKLE/generate_appcast" "${keyOptions[@]}" \
  --download-url-prefix "$repository/releases/download/v$version/" \
  --full-release-notes-url "$repository/releases" --link "$repository" \
  --embed-release-notes --maximum-deltas 0 -o "$work/appcast.xml" "$work"
grep -q 'sparkle:edSignature=' "$work/appcast.xml" || fail "the update is not signed"
mv -f "$work/appcast.xml" "${app:h}/appcast.xml"

print -- "
Version $version ($(info CFBundleVersion)) is ready:
  ${app:h}/$name.dmg
  ${app:h}/appcast.xml

On GitHub: $repository/releases/new?tag=v$version
Attach both files, then publish it as the latest release. Older releases can stay."
