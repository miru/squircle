#!/bin/sh
# Builds the macOS app as an app bundle with its icon:
#
#   target/Squircle.app
#
# It runs scripts/build-apple-core.sh first, every time, so that the Rust core
# and its Swift bindings always match the sources. When they were left over
# from before a `git pull`, the Swift code failed to compile with errors about
# names it could not find. When nothing in the core changed, that step takes
# a few seconds.
#
# This needs Xcode 26 or later (not only the Command Line Tools) and Rust:
# `actool` compiles the Icon Composer file apps/macos/Icon/AppIcon.icon, and
# older versions cannot read it.
#
# The bundle is signed ad hoc, for this Mac only. It is not notarised and
# is not meant to be handed to other people.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
app_src="$root/apps/macos"
target_dir=${CARGO_TARGET_DIR:-"$root/target"}
work="$target_dir/macos-app"
bundle="$target_dir/Squircle.app"

"$root/scripts/build-apple-core.sh"

swift build --package-path "$app_src" -c release --product Squircle
bin=$(swift build --package-path "$app_src" -c release --show-bin-path)

rm -rf "$bundle" "$work"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$work"
cp "$bin/Squircle" "$bundle/Contents/MacOS/Squircle"
cp "$app_src/Bundle/Info.plist" "$bundle/Contents/Info.plist"

# macOS 26 and later draw the icon from Assets.car; without it they show
# an older icon file inside a grey box. actool also writes AppIcon.icns,
# which macOS 14 and 15 use.
xcrun actool "$app_src/Icon/AppIcon.icon" --compile "$bundle/Contents/Resources" \
    --app-icon AppIcon --include-all-app-icons --enable-on-demand-resources NO \
    --development-region en --target-device mac --platform macosx \
    --minimum-deployment-target 14.0 \
    --output-partial-info-plist "$work/actool.plist" \
    --output-format human-readable-text --errors --warnings
# actool can exit with 0 after it failed, so look for what it should have made.
for made in Assets.car AppIcon.icns; do
    if [ ! -f "$bundle/Contents/Resources/$made" ]; then
        echo "actool did not write $made. See its messages above." >&2
        exit 1
    fi
done

codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"

echo "Built: $bundle"
echo "Open it with: open \"$bundle\""
