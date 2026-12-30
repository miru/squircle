#!/bin/sh
# Builds the macOS app and packs it into the file that is attached to a
# release on GitHub:
#
#   target/Squircle-<version>-macos-<arm64 or x86_64>.zip
#
# It stops, and writes no file, when the bundle is not fit to be given to
# others: when a license text is missing, or when a path of this Mac (which
# contains the name of the home folder) is still inside.
#
# The app is built for the kind of Mac this runs on: on a Mac with Apple
# silicon it does not run on Intel Macs, and the other way round. It is
# signed ad hoc and not notarised, so macOS on another Mac refuses to open
# it until its owner allows it under System Settings > Privacy & Security.
#
# Uploading the file is not part of this script.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
target_dir=${CARGO_TARGET_DIR:-"$root/target"}
bundle="$target_dir/Squircle.app"
resources="$bundle/Contents/Resources"

"$root/scripts/build-macos-app.sh"

for file in LICENSE THIRD-PARTY-NOTICES.txt RUST-STANDARD-LIBRARY-COPYRIGHT.html; do
    if [ ! -s "$resources/$file" ]; then
        echo "$file is missing from the bundle." >&2
        exit 1
    fi
done
"$root/scripts/check-macos-app-paths.sh" "$bundle"
codesign --verify --strict "$bundle"

version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$bundle/Contents/Info.plist")
zip="$target_dir/Squircle-$version-macos-$(uname -m).zip"
rm -f "$zip"
# Without the extra attributes of the files on this Mac.
ditto -c -k --norsrc --noextattr --keepParent "$bundle" "$zip"

echo
echo "Packed: $zip"
shasum -a 256 "$zip"
