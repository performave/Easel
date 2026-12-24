#!/bin/bash
# Builds the Easel that people install, for both kinds of Mac, and signs it.
#
#   scripts/package.sh           signs as Local.xcconfig says
#   SIGN_AS=- scripts/package.sh signs for nobody in particular (ad hoc)
#
# Leaves build/Easel-<version>.zip, its .sha256, and build/notes.md with that version's changelog.
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' project.yml)
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z.-]+)?$'
[[ "$version" =~ $semver ]] || { echo "MARKETING_VERSION is '$version', which isn't SemVer." >&2; exit 1; }

mkdir -p build
awk -v h="## [$version]" 'index($0, h) == 1 { on = 1; next } on && (/^## / || /^\[.*\]: /) { exit } on' CHANGELOG.md | sed '/./,$!d' > build/notes.md
[ -s build/notes.md ] || { echo "CHANGELOG.md has nothing under ## [$version]." >&2; exit 1; }

sign_as=${SIGN_AS:-$(sed -n 's/^CODE_SIGN_IDENTITY *= *//p' Local.xcconfig 2>/dev/null || true)}
[ -n "$sign_as" ] || { echo "Say who signs: set SIGN_AS, or make a Local.xcconfig (see Local.xcconfig.example)." >&2; exit 1; }
if [ "$sign_as" != - ]; then
  # -v lists only certificates that still work, so an expired or revoked one stops here.
  security find-identity -v -p codesigning | grep -Fq "\"$sign_as\"" || { echo "'$sign_as' isn't a working certificate in this keychain." >&2; exit 1; }
fi

xcodegen generate -q
xcodebuild build -quiet -project Easel.xcodeproj -scheme Easel -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO
app=build/DerivedData/Build/Products/Release/Easel.app
for arch in arm64 x86_64; do lipo "$app/Contents/MacOS/Easel" -verify_arch "$arch"; done

# The timestamp keeps the signature good after the certificate runs out. Ad hoc has nobody to vouch for.
if [ "$sign_as" = - ]; then stamp=--timestamp=none; else stamp=--timestamp; fi
codesign --force --sign "$sign_as" "$stamp" "$app"
codesign --verify --deep --strict "$app"

zip=Easel-$version.zip
rm -f "build/$zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "build/$zip"
(cd build && shasum -a 256 "$zip" | tee "$zip.sha256")
