#!/bin/bash
# Tests of scripts/release.sh that need no keys, no network and publish nothing (#9).
# Sources release.sh (its main only runs when executed) and checks its helper functions on fake data.
#   scripts/tests/release_test.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=../release.sh
source "$ROOT/scripts/release.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FAILURES=0

pass() { :; }
fail() {
  echo "FAIL: $*" >&2
  FAILURES=$((FAILURES + 1))
}
# expect_ok "name" command...   /   expect_fail "name" command...
# Each runs in a subshell, so a `die` (exit) inside the function under test is caught.
expect_ok() {
  local name="$1"; shift
  if ( "$@" ) >/dev/null 2>&1; then pass; else fail "$name (expected success)"; fi
}
expect_fail() {
  local name="$1"; shift
  if ( "$@" ) >/dev/null 2>&1; then fail "$name (expected failure)"; else pass; fi
}
expect_eq() {
  [[ "$2" == "$3" ]] || fail "$1: got '$2', expected '$3'"
}

# 32 bytes of "A", base64: the shape of an EdDSA public key, not a real one.
FAKE_KEY="QUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUE="

# --- read_setting -----------------------------------------------------------------------------------
cat >"$TMP/project.yml" <<'EOF'
settings:
  base:
    MARKETING_VERSION: "0.2.0"
    SPARKLE_PUBLIC_ED_KEY: "" # empty until set up
    DEXTERITY_BUILD_CHANNEL: stable
    OTHER_KEY: 'single'
EOF
expect_eq "read_setting quoted" "$(read_setting MARKETING_VERSION "$TMP/project.yml")" "0.2.0"
expect_eq "read_setting empty with comment" "$(read_setting SPARKLE_PUBLIC_ED_KEY "$TMP/project.yml")" ""
expect_eq "read_setting bare" "$(read_setting DEXTERITY_BUILD_CHANNEL "$TMP/project.yml")" "stable"
expect_eq "read_setting missing" "$(read_setting NOPE "$TMP/project.yml")" ""
sed -i '' "s|SPARKLE_PUBLIC_ED_KEY: \"\"|SPARKLE_PUBLIC_ED_KEY: \"$FAKE_KEY\"|" "$TMP/project.yml"
expect_eq "read_setting key" "$(read_setting SPARKLE_PUBLIC_ED_KEY "$TMP/project.yml")" "$FAKE_KEY"

# --- check_release_source -----------------------------------------------------------------------------
# Throwaway repositories in the temp folder; "origin" is a local folder, so there is no network.
g() { git -C "$TMP/work" -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
git init --quiet --bare "$TMP/origin.git"
git init --quiet "$TMP/work"
g checkout -b main
echo one >"$TMP/work/file"
g add file
g commit -m one
g remote add origin "$TMP/origin.git"
g push origin main
g fetch origin
expect_ok "a clean commit on main can be released" check_release_source "$TMP/work"
echo edit >>"$TMP/work/file"
expect_fail "an uncommitted edit stops the release" check_release_source "$TMP/work"
g checkout -- file
touch "$TMP/work/new"
expect_fail "an untracked file stops the release" check_release_source "$TMP/work"
rm "$TMP/work/new"
g checkout -b feature
echo two >"$TMP/work/file"
g commit -am two
expect_fail "a local commit stops the release" check_release_source "$TMP/work"
g push origin feature
g fetch origin
expect_fail "a commit that is only on another branch stops the release" check_release_source "$TMP/work"
g checkout main
expect_ok "back on main it works again" check_release_source "$TMP/work"

# --- the repository itself ------------------------------------------------------------------------
expect_eq "MARKETING_VERSION is readable" "$(read_setting MARKETING_VERSION "$ROOT/project.yml" | grep -cE '^[0-9]+\.[0-9]+\.[0-9]+$')" "1"
repo_key="$(read_setting SPARKLE_PUBLIC_ED_KEY "$ROOT/project.yml")"
if [[ -n "$repo_key" ]]; then
  expect_ok "SPARKLE_PUBLIC_ED_KEY in project.yml is a valid key" valid_public_key "$repo_key"
fi
swift_feed="$(grep -oE 'feedURL = URL\(string: "[^"]+"' "$ROOT/Kit/Sources/DexterityCore/Updates/UpdateSettings.swift" | sed -E 's/.*"(.*)"/\1/')"
expect_eq "release.sh FEED_URL matches UpdateConfiguration.feedURL" "$FEED_URL" "$swift_feed"
expect_eq "feed is HTTPS" "${FEED_URL%%://*}" "https"
expect_eq "beta channel name matches Kit" "\"$BETA_CHANNEL\"" \
  "$(grep -oE 'betaChannelName = "[^"]+"' "$ROOT/Kit/Sources/DexterityCore/Updates/UpdateSettings.swift" | sed -E 's/.*= //')"

plist="$ROOT/App/Resources/Info.plist"
expect_eq "Info.plist SUPublicEDKey from the build setting" "$(plutil -extract SUPublicEDKey raw "$plist")" '$(SPARKLE_PUBLIC_ED_KEY)'
expect_eq "Info.plist build channel" "$(plutil -extract DexterityBuildChannel raw "$plist")" '$(DEXTERITY_BUILD_CHANNEL)'
expect_eq "Info.plist no system profile" "$(plutil -extract SUEnableSystemProfiling raw "$plist")" "false"
expect_eq "Info.plist signed feed" "$(plutil -extract SURequireSignedFeed raw "$plist")" "true"
expect_eq "Info.plist verify before extraction" "$(plutil -extract SUVerifyUpdateBeforeExtraction raw "$plist")" "true"
expect_eq "Info.plist no packages" "$(plutil -extract SUAllowsPackageUpdates raw "$plist")" "false"
expect_fail "Info.plist has no SUFeedURL (it comes from Kit)" plutil -extract SUFeedURL raw "$plist"
expect_fail "Info.plist does not turn on automatic checks without consent" plutil -extract SUEnableAutomaticChecks raw "$plist"

# --- valid_public_key -----------------------------------------------------------------------------
expect_ok "valid key" valid_public_key "$FAKE_KEY"
expect_fail "empty key" valid_public_key ""
expect_fail "short key" valid_public_key "QUFBQUFBQUFBQUFBQUFBQQ=="
expect_fail "not base64" valid_public_key "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!="
expect_fail "unexpanded setting" valid_public_key '$(SPARKLE_PUBLIC_ED_KEY)'

# --- find_sparkle_bin -----------------------------------------------------------------------------
expect_fail "no Sparkle tools" find_sparkle_bin "$TMP/nothing"
mkdir -p "$TMP/pk/artifacts/sparkle/Sparkle/bin"
for t in generate_appcast sign_update; do
  printf '#!/bin/sh\n' >"$TMP/pk/artifacts/sparkle/Sparkle/bin/$t"
  chmod +x "$TMP/pk/artifacts/sparkle/Sparkle/bin/$t"
done
expect_fail "one Sparkle tool missing" find_sparkle_bin "$TMP/pk"
printf '#!/bin/sh\n' >"$TMP/pk/artifacts/sparkle/Sparkle/bin/generate_keys"
chmod +x "$TMP/pk/artifacts/sparkle/Sparkle/bin/generate_keys"
expect_eq "Sparkle tools found" "$(find_sparkle_bin "$TMP/pk")" "$TMP/pk/artifacts/sparkle/Sparkle/bin"
mkdir -p "$TMP/pk2/artifacts/other/layout"
mv "$TMP/pk/artifacts/sparkle/Sparkle/bin" "$TMP/pk2/artifacts/other/layout/bin"
expect_eq "Sparkle tools found elsewhere" "$(find_sparkle_bin "$TMP/pk2")" "$TMP/pk2/artifacts/other/layout/bin"

# --- check_signature_text -------------------------------------------------------------------------
good_sig='Executable=/x/Dexterity.app/Contents/MacOS/Dexterity
Identifier=app.dexterity
CodeDirectory v=20500 size=1234 flags=0x10000(runtime) hashes=28+7 location=embedded
Authority=Developer ID Application: Example (TEAMID1234)
Authority=Developer ID Certification Authority
Authority=Apple Root CA
Timestamp=17 Dec 2026 at 10:00:00'
expect_ok "Developer ID + runtime + timestamp" check_signature_text "$good_sig" app yes
expect_fail "Apple Development is not enough" check_signature_text "${good_sig/Developer ID Application/Apple Development}" app yes
expect_fail "no hardened runtime" check_signature_text "${good_sig/0x10000(runtime)/0x0(none)}" app yes
expect_ok "frameworks need no runtime flag" check_signature_text "${good_sig/0x10000(runtime)/0x0(none)}" fw no
expect_fail "no timestamp" check_signature_text "${good_sig/Timestamp=/Signed Time=}" app yes
expect_fail "ad-hoc" check_signature_text 'CodeDirectory v=20400 size=1 flags=0x2(adhoc) hashes=1
Signature=adhoc' app yes

# --- appcasts -------------------------------------------------------------------------------------
# write_appcast FILE "version:channel:url:length:signature" ...   (empty channel = stable)
write_appcast() {
  local file="$1" spec version channel url length sig
  shift
  {
    echo '<?xml version="1.0" standalone="yes"?>'
    echo '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">'
    echo '<channel><title>Dexterity</title>'
    for spec in "$@"; do
      IFS=: read -r version channel url length sig <<<"$spec"
      url="${url//|/:}"
      echo "<item><title>$version</title><sparkle:version>$version</sparkle:version>"
      echo "<sparkle:shortVersionString>0.1.0</sparkle:shortVersionString>"
      [[ -n "$channel" ]] && echo "<sparkle:channel>$channel</sparkle:channel>"
      echo "<enclosure url=\"$url\" length=\"$length\" type=\"application/octet-stream\" sparkle:edSignature=\"$sig\"/></item>"
    done
    echo '</channel></rss>'
  } >"$file"
}
U="https|//github.com/OlehDemishev/dexterity/releases/download/v0.1.0-beta.42/Dexterity-v0.1.0-beta.42.zip"
URL="${U//|/:}"
STABLE_U="https|//github.com/OlehDemishev/dexterity/releases/download/v0.1.0/Dexterity-v0.1.0.zip"
STABLE_URL="${STABLE_U//|/:}"

write_appcast "$TMP/beta.xml" "30::$STABLE_U:10:sigA" "42:beta:$U:1234:sigB"
expect_ok "good beta item" check_appcast_item "$TMP/beta.xml" 42 beta "$URL" 1234
expect_fail "beta item checked as stable" check_appcast_item "$TMP/beta.xml" 42 stable "$URL" 1234
expect_fail "wrong URL" check_appcast_item "$TMP/beta.xml" 42 beta "$STABLE_URL" 1234
expect_fail "wrong length (another file was signed)" check_appcast_item "$TMP/beta.xml" 42 beta "$URL" 999
expect_fail "missing item" check_appcast_item "$TMP/beta.xml" 43 beta "$URL" 1234

write_appcast "$TMP/beta-no-channel.xml" "42::$U:1234:sigB"
expect_fail "a beta without a channel would reach stable users" check_appcast_item "$TMP/beta-no-channel.xml" 42 beta "$URL" 1234
expect_ok "the same item is a fine stable item" check_appcast_item "$TMP/beta-no-channel.xml" 42 stable "$URL" 1234

write_appcast "$TMP/stable-with-channel.xml" "42:stable:$U:1234:sigB"
expect_fail "a stable item must not carry a channel" check_appcast_item "$TMP/stable-with-channel.xml" 42 stable "$URL" 1234

write_appcast "$TMP/unsigned.xml" "42:beta:$U:1234:"
expect_fail "unsigned item" check_appcast_item "$TMP/unsigned.xml" 42 beta "$URL" 1234

write_appcast "$TMP/http.xml" "42:beta:http|//example.com/a.zip:1234:sig"
expect_fail "plain HTTP download" check_appcast_item "$TMP/http.xml" 42 beta "http://example.com/a.zip" 1234

write_appcast "$TMP/dup.xml" "42:beta:$U:1234:sig" "42:beta:$U:1234:sig"
expect_fail "duplicate version" check_appcast_item "$TMP/dup.xml" 42 beta "$URL" 1234

printf '<rss><channel><item>' >"$TMP/broken.xml"
expect_fail "broken XML" check_appcast_item "$TMP/broken.xml" 42 beta "$URL" 1234

# --- check_build_is_newest ------------------------------------------------------------------------
expect_ok "first release (no appcast yet)" check_build_is_newest "$TMP/none.xml" 42
expect_eq "versions listed" "$(appcast_versions "$TMP/beta.xml" | tr '\n' ' ')" "30 42 "
expect_ok "newer build" check_build_is_newest "$TMP/beta.xml" 43
expect_fail "same build" check_build_is_newest "$TMP/beta.xml" 42
expect_fail "older build" check_build_is_newest "$TMP/beta.xml" 31
expect_fail "non-numeric build" check_build_is_newest "$TMP/beta.xml" "42a"
write_appcast "$TMP/odd.xml" "1.0::$STABLE_U:10:sig"
expect_fail "non-numeric version in appcast" check_build_is_newest "$TMP/odd.xml" 42

# --- usage ----------------------------------------------------------------------------------------
expect_fail "no channel" bash "$ROOT/scripts/release.sh"
expect_fail "unknown channel" bash "$ROOT/scripts/release.sh" nightly
# Without a public key the script stops before building anything (the key check comes first).
if [[ -z "$repo_key" ]]; then
  out="$(DEXTERITY_TEAM_ID=TEST bash "$ROOT/scripts/release.sh" beta --dry-run 2>&1 || true)"
  [[ "$out" == *"SPARKLE_PUBLIC_ED_KEY"* ]] || fail "release.sh without a key should stop with a clear message, got: $out"
fi

if (( FAILURES )); then
  echo "release_test: $FAILURES failure(s)" >&2
  exit 1
fi
echo "release_test: all passed"
