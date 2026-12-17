#!/bin/bash
# Smoke test of the appcast step of scripts/release.sh with Sparkle's REAL tools (#9).
#
#   scripts/tests/appcast_smoke_test.sh [resolved-packages-folder]     (default: build/SourcePackages,
#                                                                      which ./scripts/check.sh fills)
#
# It runs release.sh's own prepare_appcast three times (beta into an empty feed, then stable, then beta)
# on tiny fake app bundles, and checks after each step that older items keep their channel, URL, length
# and signature, that every item signature verifies with the public key in the app (checked with CryptoKit,
# not Sparkle), that the feed is signed and carries the bundle identifier, and that the feed signature
# fails after one changed character.
#
# Keys: a THROWAWAY ed25519 seed (32 random bytes) in a private temp folder, passed with --ed-key-file,
# deleted on exit. It is never printed, never in the repo and never in the Keychain; the tools run with a
# temporary HOME, so they cannot reach the login Keychain or caches either. Nothing touches the network.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PACKAGES="${1:-$ROOT/build/SourcePackages}"
# shellcheck source=../release.sh
source "$ROOT/scripts/release.sh"

SPARKLE_BIN="$(find_sparkle_bin "$PACKAGES")" || exit 1

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
umask 077
mkdir "$TMP/key" "$TMP/home" "$TMP/pages" "$TMP/zips"
export HOME="$TMP/home" CFFIXED_USER_HOME="$TMP/home"

FAILURES=0
fail() {
  echo "FAIL: $*" >&2
  FAILURES=$((FAILURES + 1))
}
step() { echo "--- $*"; }

# Throwaway key and its public key.
head -c 32 /dev/urandom | base64 >"$TMP/key/seed"
KEY="file:$TMP/key/seed"
swiftc -O -o "$TMP/ed25519" "$ROOT/scripts/tests/ed25519.swift" 2>/dev/null
PUBLIC_KEY="$("$TMP/ed25519" public "$TMP/key/seed")"
valid_public_key "$PUBLIC_KEY" || { echo "derived public key has the wrong shape" >&2; exit 1; }

# make_zip build channel -> prints the zip path. A tiny signed app with Dexterity's Sparkle settings.
make_zip() {
  local build="$1" channel="$2" dir app tag zip
  dir="$TMP/apps/$build"
  app="$dir/Dexterity.app"
  mkdir -p "$app/Contents/MacOS"
  cp /usr/bin/true "$app/Contents/MacOS/Dexterity"
  cat >"$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.dexterity</string>
  <key>CFBundleName</key><string>Dexterity</string>
  <key>CFBundleExecutable</key><string>Dexterity</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>SUPublicEDKey</key><string>$PUBLIC_KEY</string>
  <key>DexterityBuildChannel</key><string>$channel</string>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SURequireSignedFeed</key><true/>
  <key>SURequireFeedBundleIdentifier</key><true/>
  <key>SUAllowsPackageUpdates</key><false/>
</dict></plist>
EOF
  codesign --force --sign - "$app" 2>/dev/null
  tag="v0.1.0"
  [[ "$channel" == "beta" ]] && tag="v0.1.0-beta.$build"
  zip="$TMP/zips/Dexterity-$tag.zip"
  ditto -c -k --keepParent "$app" "$zip"
  echo "$zip"
}

# One line per item: version|channel|url|length|signature
snapshot() {
  local appcast="$1" version item
  while IFS= read -r version; do
    item="//*[local-name()='item'][*[local-name()='version']='$version']"
    printf '%s|%s|%s|%s|%s\n' "$version" \
      "$(xpath "$appcast" "string($item/*[local-name()='channel'])")" \
      "$(xpath "$appcast" "string($item/*[local-name()='enclosure']/@url)")" \
      "$(xpath "$appcast" "string($item/*[local-name()='enclosure']/@length)")" \
      "$(xpath "$appcast" "string($item/*[local-name()='enclosure']/@*[local-name()='edSignature'])")"
  done < <(appcast_versions "$appcast")
}

# release build channel: what release.sh steps 5 and 7 do, without GitHub.
release() {
  local build="$1" channel="$2" zip tag before after line version ch url length sig
  zip="$(make_zip "$build" "$channel")"
  tag="$(basename "$zip" .zip)"
  tag="${tag#Dexterity-}"
  step "$channel build $build ($tag)"
  before="$(if [[ -f "$TMP/pages/appcast.xml" ]]; then snapshot "$TMP/pages/appcast.xml"; fi)"
  if ! prepare_appcast "$SPARKLE_BIN" "$TMP/pages/appcast.xml" "$TMP/stage" "$zip" "$tag" "$channel" "$build" "$KEY" \
       >"$TMP/generate.log" 2>&1; then
    cat "$TMP/generate.log" >&2
    fail "prepare_appcast for $build"
    return
  fi
  grep -iE 'warning|error' "$TMP/generate.log" | sed 's/^/    generate_appcast: /' || true
  cp "$TMP/stage/appcast.xml" "$TMP/pages/appcast.xml"
  after="$(snapshot "$TMP/pages/appcast.xml")"
  echo "$after" | sed -E 's/\|[^|]+$/|<signature>/; s/^/    /'

  # Every older item is still there, unchanged.
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    grep -qxF "$line" <<<"$after" || fail "item changed or dropped after $build: $line"
  done <<<"$before"
  [[ "$(wc -l <<<"$after" | tr -d ' ')" == "$(( $(grep -c . <<<"$before" || true) + 1 ))" ]] \
    || fail "expected exactly one new item after $build"

  # Every item: channel as published, signature valid for its own zip with the app's public key.
  while IFS='|' read -r version ch url length sig; do
    local item_zip="$TMP/zips/$(basename "$url")"
    [[ -f "$item_zip" ]] || { fail "no zip for $url"; continue; }
    [[ "$length" == "$(stat -f%z "$item_zip")" ]] || fail "length of $version"
    "$TMP/ed25519" verify "$PUBLIC_KEY" "$item_zip" "$sig" || fail "signature of $version does not verify with the app's key"
    case "$version" in
      "$STABLE_BUILD") [[ -z "$ch" ]] || fail "stable $version has channel '$ch'" ;;
      *) [[ "$ch" == "beta" ]] || fail "beta $version has channel '$ch'" ;;
    esac
  done <<<"$after"

  check_appcast_item "$TMP/pages/appcast.xml" "$build" "$channel" "$(release_download_url "$tag" "Dexterity-$tag.zip")" \
    "$(stat -f%z "$TMP/zips/Dexterity-$tag.zip")" || fail "check_appcast_item for $build"
  "$SPARKLE_BIN/sign_update" --ed-key-file "$TMP/key/seed" --verify "$TMP/pages/appcast.xml" >/dev/null 2>&1 \
    || fail "sign_update --verify rejects the feed after $build"
  [[ "$(xpath "$TMP/pages/appcast.xml" "string(//*[local-name()='channel']/*[local-name()='bundleIdentifier'])")" == "app.dexterity" ]] \
    || fail "the feed has no sparkle:bundleIdentifier app.dexterity (SURequireFeedBundleIdentifier would reject it)"
}

STABLE_BUILD=20
release 10 beta
release "$STABLE_BUILD" stable
release 30 beta

step "an older build is refused"
if prepare_appcast "$SPARKLE_BIN" "$TMP/pages/appcast.xml" "$TMP/stage" "$(make_zip 25 beta)" v0.1.0-beta.25 beta 25 "$KEY" \
     >/dev/null 2>&1; then
  fail "build 25 after 30 should be refused"
fi

step "one changed character breaks the feed signature"
sed 's|<sparkle:channel>beta</sparkle:channel>|<sparkle:channel>betb</sparkle:channel>|' \
  "$TMP/pages/appcast.xml" >"$TMP/tampered.xml"
cmp -s "$TMP/pages/appcast.xml" "$TMP/tampered.xml" && fail "the tamper did not change the file"
if "$SPARKLE_BIN/sign_update" --ed-key-file "$TMP/key/seed" --verify "$TMP/tampered.xml" >/dev/null 2>&1; then
  fail "sign_update --verify accepts a tampered feed"
fi
sed 's|v0.1.0-beta.10/|v0.1.0-beta.1O/|' "$TMP/pages/appcast.xml" >"$TMP/tampered-url.xml"
if "$SPARKLE_BIN/sign_update" --ed-key-file "$TMP/key/seed" --verify "$TMP/tampered-url.xml" >/dev/null 2>&1; then
  fail "sign_update --verify accepts a feed with a changed URL"
fi

step "a published feed changed on gh-pages is never re-signed"
# Someone with access to gh-pages moves beta 10 into the stable channel. The next release must refuse to
# build on that feed, or generate_appcast would sign the change with our key.
awk '/<sparkle:channel>beta<\/sparkle:channel>/ && !done { done = 1; next } { print }' \
  "$TMP/pages/appcast.xml" >"$TMP/pages-tampered.xml"
cmp -s "$TMP/pages/appcast.xml" "$TMP/pages-tampered.xml" && fail "the gh-pages tamper did not change the file"
if prepare_appcast "$SPARKLE_BIN" "$TMP/pages-tampered.xml" "$TMP/stage" "$(make_zip 40 beta)" v0.1.0-beta.40 beta 40 "$KEY" \
     >"$TMP/tampered.log" 2>&1; then
  fail "prepare_appcast builds on (and re-signs) a feed that was changed outside release.sh"
fi
grep -q "does not verify with our key" "$TMP/tampered.log" || fail "a tampered feed is refused for another reason: $(tail -1 "$TMP/tampered.log")"

step "a folder or a link where the feed belongs is refused, not taken as a first release"
mkdir "$TMP/feed-dir"
ln -s "$TMP/pages/appcast.xml" "$TMP/feed-link"
for odd in "$TMP/feed-dir" "$TMP/feed-link" ; do
  if prepare_appcast "$SPARKLE_BIN" "$odd" "$TMP/stage" "$(make_zip 41 beta)" v0.1.0-beta.41 beta 41 "$KEY" \
       >"$TMP/odd.log" 2>&1; then
    fail "prepare_appcast accepted $(basename "$odd") as the published feed"
  fi
  grep -q "is not a regular file" "$TMP/odd.log" || fail "$(basename "$odd") refused for another reason: $(tail -1 "$TMP/odd.log")"
done

# To look at the result: SMOKE_KEEP_APPCAST=/some/file scripts/tests/appcast_smoke_test.sh
if [[ -n "${SMOKE_KEEP_APPCAST:-}" ]]; then
  cp "$TMP/pages/appcast.xml" "$SMOKE_KEEP_APPCAST"
fi

if (( FAILURES )); then
  echo "appcast_smoke_test: $FAILURES failure(s)" >&2
  exit 1
fi
echo "appcast_smoke_test: all passed (Sparkle tools from $SPARKLE_BIN)"
