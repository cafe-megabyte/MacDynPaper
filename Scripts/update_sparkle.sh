#!/bin/zsh
# Replaces the copy of Sparkle in Vendor/Sparkle with another release.
#
#   Scripts/update_sparkle.sh           latest release
#   Scripts/update_sparkle.sh 2.11.0    this release
#
# The only script that needs the internet; the project itself builds offline from Vendor/Sparkle.
# Sparkle comes from its releases on GitHub. The download must match the checksum that GitHub lists
# for it. Afterwards build and test the app, then commit Vendor/Sparkle.
set -euo pipefail

VENDOR="${0:A:h:h}/Vendor/Sparkle"
API=https://api.github.com/repos/sparkle-project/Sparkle/releases

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() { print -u2 -- "error: $*"; exit 1; }
field() { plutil -extract "$1" raw -o - "$work/release.json" 2>/dev/null; }

curl -fsSL -o "$work/release.json" "$API/${1:+tags/}${1:-latest}" || fail "release ${1:-latest} not found"
version=$(field tag_name)
[[ "$version" == <->.<->* ]] || fail "unexpected version: $version"

current=none
[[ -f "$VENDOR/VERSION" ]] && current=$(<"$VENDOR/VERSION")
print -- "Sparkle in the project: $current, on GitHub: $version"
[[ "$current" == "$version" ]] && { print -- "Nothing to do."; exit 0 }

url="" digest=""
for (( i = 0; i < $(field assets); i++ )); do
  [[ $(field "assets.$i.name") == "Sparkle-$version.tar.xz" ]] || continue
  url=$(field "assets.$i.browser_download_url")
  digest=$(field "assets.$i.digest")
done
[[ -n "$url" && "$digest" == sha256:* ]] || fail "no Sparkle-$version.tar.xz with a checksum in the release"

print -- "Downloading $url"
curl -fL --progress-bar -o "$work/sparkle.tar.xz" "$url"
[[ "sha256:$(shasum -a 256 "$work/sparkle.tar.xz" | cut -d ' ' -f 1)" == "$digest" ]] || fail "wrong checksum"

mkdir "$work/x" "$work/new" "$work/new/bin"
tar -xf "$work/sparkle.tar.xz" -C "$work/x"
codesign --verify --deep --strict "$work/x/Sparkle.framework" || fail "Sparkle.framework is damaged"

# Only what the app and Scripts/release.sh need: no debug symbols, no test app.
ditto "$work/x/Sparkle.framework" "$work/new/Sparkle.framework"
cp "$work/x/LICENSE" "$work/new/"
cp "$work/x/bin/"{generate_appcast,generate_keys,sign_update} "$work/new/bin/"
print -- "$version" > "$work/new/VERSION"

mkdir -p "${VENDOR:h}"
rm -rf "$VENDOR"
ditto "$work/new" "$VENDOR"
print -- "Vendor/Sparkle is now $version. Changes: https://github.com/sparkle-project/Sparkle/releases"
