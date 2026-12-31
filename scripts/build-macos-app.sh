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
# The bundle is signed ad hoc, with the Hardened Runtime and the App
# Sandbox, and is not notarised. On another Mac, macOS
# refuses to open it until its owner allows it in System Settings. To make
# the file that is attached to a release, use scripts/package-macos-app.sh.
#
# The bundle contains the license texts of the software it is built from
# (scripts/third-party-notices.sh). The paths of the source files on this
# Mac are kept out of the program: see scripts/build-apple-core.sh for the
# Rust side; the Swift side is below.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
app_src="$root/apps/macos"
target_dir=${CARGO_TARGET_DIR:-"$root/target"}
work="$target_dir/macos-app"
bundle="$target_dir/Squircle.app"

"$root/scripts/build-apple-core.sh"

# Swift, too, would write the paths of the source files into the program.
swift build --package-path "$app_src" -c release --product Squircle \
    -Xswiftc -file-prefix-map -Xswiftc "$HOME=/home" \
    -Xswiftc -file-prefix-map -Xswiftc "$root=/squircle"
bin=$(swift build --package-path "$app_src" -c release --show-bin-path)

rm -rf "$bundle" "$work"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$work"
cp "$bin/Squircle" "$bundle/Contents/MacOS/Squircle"
# The linker leaves a list of the files the program was built from, for a
# debugger to find them. It is of no use on another Mac. Take it out.
xcrun strip -S "$bundle/Contents/MacOS/Squircle"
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

# The licenses: Squircle's own and those of what it contains.
cp "$root/LICENSE" "$bundle/Contents/Resources/LICENSE"
"$root/scripts/third-party-notices.sh" "$bundle/Contents/Resources"

# Hardened Runtime: macOS then refuses to load code into the app that was
# not signed with it, and to let another program read or change its memory.
# App Sandbox (the entitlements file): the app reaches only its own folder
# in ~/Library/Containers, the network as a client, and, to read once what
# earlier versions saved, its two old places in the user's Library.
entitlements="$app_src/Bundle/Squircle.entitlements"
plutil -lint "$entitlements" >/dev/null
codesign --force --sign - --options runtime --entitlements "$entitlements" "$bundle"
codesign --verify --strict "$bundle"
# An older codesign could leave an option out without saying so.
if ! codesign --display --verbose=2 "$bundle" 2>&1 | grep -q 'flags=.*runtime'; then
    echo "The bundle was signed without the Hardened Runtime." >&2
    exit 1
fi
if ! codesign --display --entitlements - "$bundle" 2>/dev/null |
    grep -q 'com.apple.security.app-sandbox'; then
    echo "The bundle was signed without the App Sandbox." >&2
    exit 1
fi

# Say so when a path of this Mac is still in the bundle. The app works all
# the same, so this does not stop the build; packaging for a release does.
"$root/scripts/check-macos-app-paths.sh" "$bundle" ||
    echo "Warning: do not hand this bundle on before that is fixed." >&2

echo "Built: $bundle"
echo "Open it with: open \"$bundle\""
