#!/bin/bash
# Builds the app, publishes it as a GitHub release and updates the Homebrew
# cask in the tap repository. Needs `gh auth login` and an existing
# mdenizay/homebrew-tap repository.
# Usage: tools/release.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="mdenizay/whatsapp-zen"
TAP="mdenizay/homebrew-tap"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/app/Info.plist")"
ZIP="$ROOT/dist/WhatsApp-Zen-$VERSION.zip"

"$ROOT/build.sh"
rm -f "$ZIP"
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$ROOT/dist/WhatsApp Zen.app" "$ZIP"

# Notarize when the app is Developer ID signed and credentials are stored
# (xcrun notarytool store-credentials whatsapp-zen ...). The ticket is stapled
# to the app, so the zip is made again afterwards.
NOTARIZED=no
# (Read into a variable first: with pipefail, `codesign | grep -q` fails when
# grep exits early.)
SIGNATURE="$(codesign -dvv "$ROOT/dist/WhatsApp Zen.app" 2>&1 || true)"
if [[ "$SIGNATURE" == *"Authority=Developer ID Application"* ]]; then
    if xcrun notarytool history --keychain-profile whatsapp-zen >/dev/null 2>&1; then
        xcrun notarytool submit "$ZIP" --keychain-profile whatsapp-zen --wait
        xcrun stapler staple "$ROOT/dist/WhatsApp Zen.app"
        rm -f "$ZIP"
        ditto -c -k --norsrc --noextattr --noqtn --keepParent "$ROOT/dist/WhatsApp Zen.app" "$ZIP"
        NOTARIZED=yes
    fi
fi
# Stapling registers the build with Launch Services again; only the copy in
# /Applications should show up in Spotlight and Launchpad.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$ROOT/dist/WhatsApp Zen.app" 2>/dev/null || true
echo "Notarized: $NOTARIZED"
if [ "$NOTARIZED" != yes ]; then
    echo "Refusing to publish a build Gatekeeper would block." >&2
    exit 1
fi
SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"

# Release notes: this version's section of the change log.
NOTES="$(mktemp)"
awk -v v="## $VERSION" '$0 == v {on = 1; next} /^## / {on = 0} on' "$ROOT/CHANGELOG.md" > "$NOTES"
if [ -s "$NOTES" ]; then
    gh release create "v$VERSION" "$ZIP" --repo "$REPO" --title "v$VERSION" --notes-file "$NOTES"
else
    gh release create "v$VERSION" "$ZIP" --repo "$REPO" --title "v$VERSION" --generate-notes
fi
rm -f "$NOTES"

WORK="$(mktemp -d)"
gh repo clone "$TAP" "$WORK/tap"
mkdir -p "$WORK/tap/Casks"
sed -e "s/VERSION/$VERSION/" -e "s/SHA256/$SHA/" "$ROOT/packaging/whatsapp-zen.rb" \
    | grep -v '^# ' > "$WORK/tap/Casks/whatsapp-zen.rb"
git -C "$WORK/tap" add Casks/whatsapp-zen.rb
git -C "$WORK/tap" commit -m "whatsapp-zen $VERSION"
git -C "$WORK/tap" push
rm -rf "$WORK"
echo "Released v$VERSION"
