#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Export the reviewed Git index. A working directory can also contain keys,
# audio samples, local preferences, debug symbols and previous builds.
if [[ "$(git rev-parse --show-toplevel)" != "$(pwd -P)" ]]; then
    echo "Source packaging requires the project's own Git checkout." >&2
    exit 1
fi
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.source.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
git checkout-index --all --prefix="$stage/snapshot/"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$stage/snapshot/Resources/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
name="Mtranslator-$version"
archive="$name-source.zip"
mv "$stage/snapshot" "$stage/$name"

(
    cd "$stage"
    test -x "$name/Scripts/build.sh"
    test -f "$name/LICENSE"
    test -f "$name/Package.swift"
    /usr/bin/zip -q -X -y -r "$archive" "$name"
    /usr/bin/unzip -tq "$archive"
    shasum -a 256 "$archive" > "$archive.sha256"
)
mv "$stage/$archive" "$stage/$archive.sha256" dist/
printf '%s\n' "$PWD/dist/$archive" "$PWD/dist/$archive.sha256"
