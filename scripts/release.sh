#!/bin/bash
# Builds, signs, notarizes and publishes a release, then adds it to the Sparkle appcast. Runs ONLY on the
# Mac Mini: signing, notarization and Sparkle keys never leave it and never go to GitHub Actions (ADR-0028).
#
#   ./scripts/release.sh beta              agents may run this (ADR-0024)
#   ./scripts/release.sh stable            a human only: asks you to type the version to confirm
#   ./scripts/release.sh beta --dry-run    every check, archive, export and signature check; stops before
#                                          notarization, update signing and publishing
#
# What it does, in order (ADR-0014, ADR-0032):
#   1. Refuses to start without SPARKLE_PUBLIC_ED_KEY in project.yml, before building anything.
#   2. Checks: tools, a clean checkout of a commit that is on main, the tag is new, gh-pages exists, the Keychain holds the
#      private key that matches the public key, the new build number is above everything in the appcast.
#   3. ./scripts/check.sh, archive, export with Developer ID, verify every nested Sparkle helper is signed
#      with Developer ID + hardened runtime.
#   4. Notarize and staple, zip.
#   5. generate_appcast signs the zip and the appcast with the EdDSA key from the Keychain and adds one item
#      (beta items get <sparkle:channel>beta</sparkle:channel>). The result is checked before anything
#      goes public.
#   6. GitHub release with the zip; waits until the zip is downloadable.
#   7. Only then: one commit with the new appcast is pushed to gh-pages (atomic). Any failure before this
#      leaves the published appcast exactly as it was.
#
# One-time setup on the Mac Mini (the owner; never on CI, never by an agent without approval):
#   export DEXTERITY_TEAM_ID=XXXXXXXXXX                       # your Apple team id
#   xcrun notarytool store-credentials dexterity-notary \
#       --apple-id you@example.com --team-id "$DEXTERITY_TEAM_ID"   # app-specific password, stored in Keychain
#   brew install xcodegen gh
#
#   # Sparkle EdDSA key: the private key is created in the login Keychain and never leaves it.
#   xcodegen generate
#   xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -resolvePackageDependencies \
#       -clonedSourcePackagesDirPath build/release/SourcePackages
#   build/release/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account dexterity
#   # Copy the printed public key into project.yml (SPARKLE_PUBLIC_ED_KEY) and merge that in a PR.
#   # Show it again later: .../bin/generate_keys --account dexterity -p
#
#   # The update feed on GitHub Pages (branch gh-pages, served at FEED_URL below):
#   tmp="$(mktemp -d)" && git clone --quiet https://github.com/OlehDemishev/dexterity.git "$tmp" \
#     && git -C "$tmp" switch --quiet --orphan gh-pages && touch "$tmp/.nojekyll" \
#     && git -C "$tmp" add .nojekyll && git -C "$tmp" commit --quiet -m "Start the update feed" \
#     && git -C "$tmp" push origin gh-pages && rm -rf "$tmp"
#   gh api -X POST repos/OlehDemishev/dexterity/pages -f 'source[branch]=gh-pages' -f 'source[path]=/'
#   gh api -X PUT repos/OlehDemishev/dexterity/pages -F https_enforced=true
set -euo pipefail

REPO="OlehDemishev/dexterity"
# Must match UpdateConfiguration.feedURL in Kit (scripts/tests/release_test.sh checks it).
FEED_URL="https://olehdemishev.github.io/dexterity/appcast.xml"
APPCAST_NAME="appcast.xml"
PAGES_BRANCH="gh-pages"
BETA_CHANNEL="beta"
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-dexterity}"

die() {
  echo "error: $*" >&2
  exit 1
}

# The value of a build setting in project.yml (first match), without quotes or a trailing comment.
read_setting() {
  local name="$1" file="$2"
  grep -E "^[[:space:]]+${name}:" "$file" | head -1 \
    | sed -E 's/^[^:]*:[[:space:]]*//; s/[[:space:]]+#.*$//; s/[[:space:]]+$//; s/^"(.*)"$/\1/' \
    || true
}

# An EdDSA (ed25519) public key: 32 bytes in base64 = 43 characters and one "=".
valid_public_key() {
  [[ "${1:-}" =~ ^[A-Za-z0-9+/]{43}=$ ]]
}

# Prints the folder with Sparkle's command line tools inside a resolved package folder.
find_sparkle_bin() {
  local packages="$1" bin tool found
  bin="$packages/artifacts/sparkle/Sparkle/bin"
  if [[ ! -d "$bin" ]]; then
    found="$(find "$packages" -type f -name generate_appcast -path '*/bin/*' 2>/dev/null | head -1 || true)"
    [[ -n "$found" ]] && bin="$(dirname "$found")"
  fi
  for tool in generate_appcast sign_update generate_keys; do
    if [[ ! -x "$bin/$tool" ]]; then
      echo "error: Sparkle's $tool not found under $packages. Resolve the packages first:" >&2
      echo "  xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -resolvePackageDependencies -clonedSourcePackagesDirPath $packages" >&2
      return 1
    fi
  done
  echo "$bin"
}

# Checks `codesign -dvv` output: Developer ID, secure timestamp and (for executables) hardened runtime,
# all required for notarization.
check_signature_text() {
  local text="$1" label="$2" needs_runtime="$3"
  if ! grep -q '^Authority=Developer ID Application:' <<<"$text"; then
    echo "error: $label is not signed with Developer ID Application" >&2
    return 1
  fi
  if ! grep -q '^Timestamp=' <<<"$text"; then
    echo "error: $label has no secure timestamp" >&2
    return 1
  fi
  if [[ "$needs_runtime" == "yes" ]] && ! grep -qE '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime' <<<"$text"; then
    echo "error: $label is not signed with the hardened runtime" >&2
    return 1
  fi
}

# The app and every piece of Sparkle in it must be signed for notarization.
verify_app_signatures() {
  local app="$1" fw out item
  codesign --verify --deep --strict "$app" || die "codesign --verify failed for $app"
  fw="$app/Contents/Frameworks/Sparkle.framework"
  [[ -d "$fw" ]] || die "Sparkle.framework is missing from $app"
  out="$(codesign -dvv "$fw" 2>&1)" || die "cannot read the signature of $fw"
  check_signature_text "$out" "$fw" no || exit 1
  for item in "$app" "$fw/Versions/B/Autoupdate" "$fw/Versions/B/Updater.app" \
              "$fw/Versions/B/XPCServices/Downloader.xpc" "$fw/Versions/B/XPCServices/Installer.xpc"; do
    # The XPC services are optional for an app that is not sandboxed; check them when present.
    [[ -e "$item" ]] || continue
    out="$(codesign -dvv "$item" 2>&1)" || die "cannot read the signature of $item"
    check_signature_text "$out" "$item" yes || exit 1
  done
}

# All sparkle:version values of an appcast, one per line.
appcast_versions() {
  grep -oE '<sparkle:version>[^<]*</sparkle:version>' "$1" | sed -E 's/<[^>]*>//g' || true
}

# Sparkle compares CFBundleVersion (the commit count). A new item must be above every published one,
# or nobody gets it. A missing appcast (first release) is fine.
check_build_is_newest() {
  local appcast="$1" build="$2" version
  [[ -f "$appcast" ]] || return 0
  [[ "$build" =~ ^[0-9]+$ ]] || { echo "error: build number '$build' is not a number" >&2; return 1; }
  for version in $(appcast_versions "$appcast"); do
    if [[ ! "$version" =~ ^[0-9]+$ ]]; then
      echo "error: the appcast has a non-numeric version '$version'" >&2
      return 1
    fi
    if (( version >= build )); then
      echo "error: the appcast already has version $version; build $build would never be offered" >&2
      return 1
    fi
  done
}

# A release is built from exactly what is on main: no local edits or new files, and a commit that
# origin/main contains. Otherwise users would get code nobody reviewed, under a tag that does not match it.
#   [repository folder]
check_release_source() {
  local repo="${1:-.}"
  if [[ -n "$(git -C "$repo" status --porcelain)" ]]; then
    echo "error: there are uncommitted or untracked files; a release is built from a clean checkout" >&2
    return 1
  fi
  if ! git -C "$repo" merge-base --is-ancestor HEAD refs/remotes/origin/main; then
    echo "error: the current commit is not on origin/main; merge it first" >&2
    return 1
  fi
}

xpath() {
  xmllint --xpath "$2" "$1" 2>/dev/null || true
}

# Checks the item generate_appcast made for this release before anything is published.
#   appcast build channel(beta|stable) expected-url expected-length
check_appcast_item() {
  local appcast="$1" build="$2" channel="$3" url="$4" length="$5" item count got
  xmllint --noout "$appcast" || { echo "error: $appcast is not valid XML" >&2; return 1; }
  item="//*[local-name()='item'][*[local-name()='version']='$build']"
  count="$(xpath "$appcast" "count($item)")"
  [[ "$count" == "1" ]] || { echo "error: expected one item for version $build, found ${count:-0}" >&2; return 1; }

  got="$(xpath "$appcast" "string($item/*[local-name()='channel'])")"
  if [[ "$channel" == "$BETA_CHANNEL" ]]; then
    [[ "$got" == "$BETA_CHANNEL" ]] || { echo "error: the beta item is not on the beta channel (got '$got')" >&2; return 1; }
  else
    # A stable item has no channel element at all: everyone reads the default channel.
    count="$(xpath "$appcast" "count($item/*[local-name()='channel'])")"
    [[ "$count" == "0" ]] || { echo "error: the stable item must not have a channel (got '$got')" >&2; return 1; }
  fi

  got="$(xpath "$appcast" "string($item/*[local-name()='enclosure']/@url)")"
  [[ "$got" == "$url" ]] || { echo "error: download URL is '$got', expected '$url'" >&2; return 1; }
  got="$(xpath "$appcast" "string($item/*[local-name()='enclosure']/@length)")"
  [[ "$got" == "$length" ]] || { echo "error: download length is '$got', expected '$length'" >&2; return 1; }
  got="$(xpath "$appcast" "string($item/*[local-name()='enclosure']/@*[local-name()='edSignature'])")"
  [[ -n "$got" ]] || { echo "error: the item has no EdDSA signature" >&2; return 1; }
  [[ "$url" == https://* ]] || { echo "error: download URL is not HTTPS" >&2; return 1; }
}

# Waits until a URL answers 200 after redirects (GitHub release assets take a moment).
wait_for_url() {
  local url="$1" tries="${2:-30}" i=0
  while (( i < tries )); do
    curl -fsSIL --max-time 20 -o /dev/null "$url" 2>/dev/null && return 0
    i=$((i + 1))
    sleep 5
  done
  return 1
}

main() {
  cd "$(dirname "$0")/.."

  local CHANNEL="" DRY_RUN=0 arg
  for arg in "$@"; do
    case "$arg" in
      beta|stable) CHANNEL="$arg" ;;
      --dry-run) DRY_RUN=1 ;;
      *) CHANNEL="invalid" ;;
    esac
  done
  if [[ "$CHANNEL" != "beta" && "$CHANNEL" != "stable" ]]; then
    echo "usage: $0 beta|stable [--dry-run]" >&2
    exit 2
  fi
  : "${DEXTERITY_TEAM_ID:?set DEXTERITY_TEAM_ID}"
  local NOTARY_PROFILE="${NOTARY_PROFILE:-dexterity-notary}"

  # 1. No public key, no release: an update the app cannot verify would never install.
  local PUBLIC_KEY
  PUBLIC_KEY="$(read_setting SPARKLE_PUBLIC_ED_KEY project.yml)"
  if ! valid_public_key "$PUBLIC_KEY"; then
    die "SPARKLE_PUBLIC_ED_KEY in project.yml is empty or not an EdDSA public key. Do the one-time Sparkle setup at the top of $0 first."
  fi

  local VERSION BUILD TAG COMMIT
  VERSION="$(read_setting MARKETING_VERSION project.yml)"
  BUILD="$(git rev-list --count HEAD)"
  COMMIT="$(git rev-parse HEAD)"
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

  # 2. Everything that can fail cheaply fails before the build.
  echo "==> Preflight"
  local tool
  for tool in gh xcodegen xmllint curl ditto; do
    command -v "$tool" >/dev/null || die "$tool not found"
  done
  git fetch --quiet origin
  check_release_source || exit 1
  [[ -z "$(git ls-remote --tags origin "refs/tags/$TAG")" ]] || die "tag $TAG already exists"
  git ls-remote --exit-code --heads origin "$PAGES_BRANCH" >/dev/null \
    || die "branch $PAGES_BRANCH does not exist: do the one-time GitHub Pages setup at the top of $0"

  local BUILD_DIR="build/release"
  local PACKAGES="$BUILD_DIR/SourcePackages"
  local PAGES_DIR="$BUILD_DIR/pages"
  local STAGE="$BUILD_DIR/appcast"
  rm -rf "$BUILD_DIR"
  mkdir -p "$BUILD_DIR"

  xcodegen generate --quiet
  xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -resolvePackageDependencies \
    -clonedSourcePackagesDirPath "$PACKAGES" -quiet
  local SPARKLE_BIN
  SPARKLE_BIN="$(find_sparkle_bin "$PACKAGES")" || exit 1

  local KEYCHAIN_KEY
  KEYCHAIN_KEY="$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p)" \
    || die "no Sparkle private key for account '$SPARKLE_ACCOUNT' in the Keychain"
  [[ "$KEYCHAIN_KEY" == "$PUBLIC_KEY" ]] \
    || die "the Keychain key does not match SPARKLE_PUBLIC_ED_KEY in project.yml; updates would be rejected"

  git clone --quiet --depth 1 --branch "$PAGES_BRANCH" "$(git remote get-url origin)" "$PAGES_DIR"
  check_build_is_newest "$PAGES_DIR/$APPCAST_NAME" "$BUILD" || exit 1

  # 3. Build.
  ./scripts/check.sh

  echo "==> Archive"
  xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -configuration Release \
    -archivePath "$BUILD_DIR/Dexterity.xcarchive" -clonedSourcePackagesDirPath "$PACKAGES" \
    CURRENT_PROJECT_VERSION="$BUILD" DEVELOPMENT_TEAM="$DEXTERITY_TEAM_ID" DEXTERITY_BUILD_CHANNEL="$CHANNEL" \
    archive -quiet

  echo "==> Export with Developer ID"
  xcodebuild -exportArchive -archivePath "$BUILD_DIR/Dexterity.xcarchive" \
    -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$BUILD_DIR/export" -quiet

  local APP="$BUILD_DIR/export/Dexterity.app"
  local ZIP_NAME="Dexterity-${TAG}.zip"
  local ZIP="$BUILD_DIR/$ZIP_NAME"
  local DOWNLOAD_URL="https://github.com/$REPO/releases/download/$TAG/$ZIP_NAME"

  echo "==> Verify signatures and Info.plist"
  verify_app_signatures "$APP"
  local plist="$APP/Contents/Info.plist"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$plist")" == "$PUBLIC_KEY" ]] || die "SUPublicEDKey in the app is wrong"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :DexterityBuildChannel' "$plist")" == "$CHANNEL" ]] || die "DexterityBuildChannel in the app is wrong"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")" == "$BUILD" ]] || die "CFBundleVersion in the app is wrong"

  if (( DRY_RUN )); then
    echo "==> Dry run: $TAG ($CHANNEL) built and checked in $APP. Stopped before notarization, signing and publishing."
    exit 0
  fi

  # 4. Notarize.
  echo "==> Notarize"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  spctl --assess --type execute "$APP" || die "Gatekeeper rejects the notarized app"
  rm "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"

  # 5. Sign the update and build the new appcast locally. Nothing is public yet.
  echo "==> Sign the update and prepare the appcast"
  mkdir -p "$STAGE"
  [[ -f "$PAGES_DIR/$APPCAST_NAME" ]] && cp "$PAGES_DIR/$APPCAST_NAME" "$STAGE/$APPCAST_NAME"
  cp "$ZIP" "$STAGE/$ZIP_NAME"
  local CHANNEL_ARGS=()
  [[ "$CHANNEL" == "beta" ]] && CHANNEL_ARGS=(--channel "$BETA_CHANNEL")
  # --maximum-versions 0 keeps every item (the default would prune per channel); no deltas.
  # (bash 3.2 on macOS: an empty array needs this form under `set -u`)
  "$SPARKLE_BIN/generate_appcast" --account "$SPARKLE_ACCOUNT" \
    --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
    --link "https://github.com/$REPO" \
    --maximum-versions 0 --maximum-deltas 0 \
    ${CHANNEL_ARGS[@]+"${CHANNEL_ARGS[@]}"} \
    -o "$STAGE/$APPCAST_NAME" "$STAGE"
  check_appcast_item "$STAGE/$APPCAST_NAME" "$BUILD" "$CHANNEL" "$DOWNLOAD_URL" "$(stat -f%z "$ZIP")" || exit 1
  "$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$STAGE/$APPCAST_NAME" \
    || die "the appcast signature does not verify"

  # 6. The release asset goes up first.
  echo "==> Publish on GitHub"
  local PRERELEASE=()
  [[ "$CHANNEL" == "beta" ]] && PRERELEASE=(--prerelease)
  gh release create "$TAG" "$ZIP" ${PRERELEASE[@]+"${PRERELEASE[@]}"} --target "$COMMIT" \
    --title "Dexterity $TAG" --generate-notes
  local recover="cp $STAGE/$APPCAST_NAME $PAGES_DIR/ && git -C $PAGES_DIR add -A && git -C $PAGES_DIR commit -m 'Appcast: $TAG' && git -C $PAGES_DIR push origin HEAD:$PAGES_BRANCH"
  wait_for_url "$DOWNLOAD_URL" \
    || die "release $TAG exists but $DOWNLOAD_URL is not downloadable; the appcast was NOT changed. When the file downloads, run: $recover"

  # 7. Then the appcast, in one commit.
  echo "==> Publish the appcast"
  cp "$STAGE/$APPCAST_NAME" "$PAGES_DIR/$APPCAST_NAME"
  touch "$PAGES_DIR/.nojekyll"
  git -C "$PAGES_DIR" add "$APPCAST_NAME" .nojekyll
  git -C "$PAGES_DIR" commit --quiet -m "Appcast: $TAG ($CHANNEL)"
  git -C "$PAGES_DIR" push --quiet origin "HEAD:$PAGES_BRANCH" \
    || die "release $TAG exists but pushing the appcast failed; the published appcast was NOT changed. Retry: git -C $PAGES_DIR push origin HEAD:$PAGES_BRANCH"

  # TODO (ADR-0014): update the Homebrew cask for stable releases.

  echo "==> Released $TAG ($CHANNEL). GitHub Pages serves the new appcast at $FEED_URL within a few minutes."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
