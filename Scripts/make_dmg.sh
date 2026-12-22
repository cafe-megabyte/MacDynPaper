#!/bin/zsh
# Packs the app into a disk image with a background picture, an icon and a link to Applications.
#
#   Scripts/make_dmg.sh ~/Desktop/MacDynPaper.app
#
# The result, MacDynPaper.dmg, is next to the app and replaces an older one. Only tools of macOS and
# Xcode are used. For a new version, call Scripts/release.sh, which also makes the update feed.
#
# If the keychain has the "Developer ID Application" certificate of the app's team, the image is signed.
# With NOTARY_PROFILE=<name>, a profile saved by `xcrun notarytool store-credentials`, it is also
# notarized. Neither is required: macOS checks the notarized app inside.
set -euo pipefail

SCRIPTS=${0:A:h}
ART=${SCRIPTS:h}/Support/DMG

fail() { print -u2 -- "error: $*"; exit 1; }

(( $# == 1 )) || { print -u2 "usage: ${0:t} <app>"; exit 64; }
app=${1:A}
[[ -d "$app/Contents" && "$app" == *.app ]] || fail "$1 is not an app"
name=${app:t:r}
volume=/Volumes/$name
dmg=${app:h}/$name.dmg

codesign --verify --deep --strict "$app" || fail "the app's signature is damaged"
[[ ! -e "$volume" ]] || fail "$volume is mounted, please eject it first"

work=$(mktemp -d)
device=""
cleanup() {
  if [[ -n "$device" ]]; then
    diskutil unmountDisk force "$device" > /dev/null || true
    diskutil eject "$device" > /dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

print -- "Creating the disk image"
size=$(( $(du -sm "$app" | cut -f 1) + 30 ))
diskutil image create blank --format RAW --size "${size}m" --volumeName "$name" --fs APFS "$work/rw.dmg" > /dev/null
device=$(diskutil image attach --nobrowse "$work/rw.dmg" | awk 'NR == 1 { print $1 }')
[[ -d "$volume" ]] || fail "the disk image was not mounted at $volume"

ditto "$app" "$volume/$name.app"
ln -s /Applications "$volume/Applications"
mkdir "$volume/.background"
cp "$ART/Background.tiff" "$volume/.background/"
cp "$ART/VolumeIcon.icns" "$volume/.VolumeIcon.icns"
swift "$SCRIPTS/dmg_layout.swift" "$volume" "$name.app"
rm -rf "$volume/.fseventsd" "$volume/.Trashes"
sync

# Spotlight or an antivirus tool may still hold the new volume for a moment.
for attempt in {1..10}; do
  diskutil eject "$device" > /dev/null 2>&1 && { device=""; break; }
  sleep 1
done
[[ -z "$device" ]] || fail "the disk image cannot be ejected"

diskutil image create from --format ULMO "$work/rw.dmg" "$work/$name.dmg" > "$work/log" 2>&1 || {
  cat "$work/log" >&2
  fail "the disk image cannot be compressed"
}

team=$(codesign -dvv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
identity=$(security find-identity -v -p codesigning | sed -nE "s/.*\"(Developer ID Application: .*\($team\))\".*/\1/p" | head -n 1)
if [[ -n "$identity" ]]; then
  print -- "Signing with $identity"
  codesign --sign "$identity" --timestamp "$work/$name.dmg"
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    print -- "Notarizing"
    xcrun notarytool submit "$work/$name.dmg" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$work/$name.dmg"
  fi
else
  print -- "Not signed: no Developer ID certificate of the app's team in the keychain"
fi

hdiutil verify -quiet "$work/$name.dmg"
mv -f "$work/$name.dmg" "$dmg"
print -- "$dmg"
