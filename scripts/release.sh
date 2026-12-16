#!/bin/bash
# Builds, signs, notarizes and publishes a release. Runs ONLY on the Mac Mini: signing and notarization
# keys never leave it and never go to GitHub Actions (ADR-0028).
#
#   ./scripts/release.sh beta            agents may run this (ADR-0024)
#   ./scripts/release.sh stable          a human only: asks you to type the version to confirm
#
# One-time setup on the Mac Mini:
#   export DEXTERITY_TEAM_ID=XXXXXXXXXX                       # your Apple team id
#   xcrun notarytool store-credentials dexterity-notary \
#       --apple-id you@example.com --team-id "$DEXTERITY_TEAM_ID"   # app-specific password, stored in Keychain
#   brew install xcodegen gh
set -euo pipefail
cd "$(dirname "$0")/.."

CHANNEL="${1:-}"
if [[ "$CHANNEL" != "beta" && "$CHANNEL" != "stable" ]]; then
  echo "usage: $0 beta|stable" >&2
  exit 2
fi
: "${DEXTERITY_TEAM_ID:?set DEXTERITY_TEAM_ID}"
NOTARY_PROFILE="${NOTARY_PROFILE:-dexterity-notary}"

VERSION="$(grep -E '^[[:space:]]+MARKETING_VERSION:' project.yml | head -1 | sed -E 's/.*"(.*)".*/\1/')"
BUILD="$(git rev-list --count HEAD)"
TAG="v${VERSION}"
[[ "$CHANNEL" == "beta" ]] && TAG="v${VERSION}-beta.${BUILD}"

if [[ "$CHANNEL" == "stable" ]]; then
  # The stable channel is released by a person, after reading Fable's release report (ADR-0024, ADR-0025).
  if [[ ! -t 0 ]]; then
    echo "Stable releases need a person at the keyboard." >&2
    exit 1
  fi
  read -r -p "Type the version ($VERSION) to publish it to the STABLE channel: " ANSWER
  [[ "$ANSWER" == "$VERSION" ]] || { echo "Aborted."; exit 1; }
fi

./scripts/check.sh

BUILD_DIR="build/release"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

echo "==> Archive"
xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -configuration Release \
  -archivePath "$BUILD_DIR/Dexterity.xcarchive" \
  CURRENT_PROJECT_VERSION="$BUILD" DEVELOPMENT_TEAM="$DEXTERITY_TEAM_ID" \
  archive -quiet

echo "==> Export with Developer ID"
xcodebuild -exportArchive -archivePath "$BUILD_DIR/Dexterity.xcarchive" \
  -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$BUILD_DIR/export" -quiet

APP="$BUILD_DIR/export/Dexterity.app"
ZIP="$BUILD_DIR/Dexterity-${TAG}.zip"

echo "==> Notarize"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"
rm "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> Publish on GitHub"
PRERELEASE=()
[[ "$CHANNEL" == "beta" ]] && PRERELEASE=(--prerelease)
# (bash 3.2 on macOS: an empty array needs this form under `set -u`)
gh release create "$TAG" "$ZIP" ${PRERELEASE[@]+"${PRERELEASE[@]}"} --title "Dexterity $TAG" --generate-notes

# TODO (ADR-0014): sign the update with Sparkle's sign_update (EdDSA key in the Mac Mini Keychain),
# add it to the beta or stable appcast with generate_appcast, and push the appcast to GitHub Pages.
# TODO (ADR-0014): update the Homebrew cask for stable releases.

echo "==> Released $TAG ($CHANNEL)"
