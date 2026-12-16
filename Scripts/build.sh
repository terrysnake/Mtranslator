#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH" dist

swift build -c release --arch arm64
bin="$(swift build -c release --arch arm64 --show-bin-path)"

# Assemble a fresh bundle so an old build cannot leak files into the ZIP.
stage="$(mktemp -d "$PWD/dist/.package.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Mtranslator.app"
executable="$app/Contents/MacOS/Mtranslator"
archive="Mtranslator-arm64.zip"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/Mtranslator" "$executable"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
install -m 644 Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
install -m 644 LICENSE "$app/Contents/Resources/LICENSE"

# Remove debug paths only from the distribution copy, before signing.
xcrun strip -S "$executable"
if LC_ALL=C grep -aFq -e "$PWD/" -e '/Users/' -e '/private/var/folders/' "$executable"; then
    echo "Refusing to package an executable containing a local build path." >&2
    exit 1
fi

identity="${SIGN_IDENTITY:--}"
if [[ "$identity" == "-" ]]; then
    codesign --force --sign - --timestamp=none "$app"
else
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --strict "$app"
# Skip Unix extra fields, including the builder's UID and GID.
(cd "$stage" && /usr/bin/zip -q -X -y -r "$archive" Mtranslator.app)
ditto -x -k "$stage/$archive" "$stage/check"
codesign --verify --strict "$stage/check/Mtranslator.app"
(cd "$stage" && shasum -a 256 "$archive" > "$archive.sha256")

# Replace only generated outputs after checking the archived copy.
if [[ -e dist/Mtranslator.app || -L dist/Mtranslator.app ]]; then
    mv dist/Mtranslator.app "$stage/previous.app"
fi
mv "$app" "$stage/$archive" "$stage/$archive.sha256" dist/
printf '%s\n' "$PWD/dist/Mtranslator.app" "$PWD/dist/$archive" "$PWD/dist/$archive.sha256"
