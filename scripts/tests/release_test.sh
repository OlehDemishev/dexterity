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
Timestamp=17 Dec 2026 at 10:00:00
TeamIdentifier=TEAMID1234'
T=TEAMID1234
expect_ok "Developer ID + team + runtime + timestamp" check_signature_text "$good_sig" app yes $T
expect_fail "Apple Development is not enough" check_signature_text "${good_sig/Developer ID Application/Apple Development}" app yes $T
expect_fail "another team" check_signature_text "$good_sig" app yes OTHERTEAM1
expect_fail "a team id that only starts the same" check_signature_text "$good_sig" app yes TEAMID
expect_fail "no team given" check_signature_text "$good_sig" app yes ""
expect_fail "no hardened runtime" check_signature_text "${good_sig/0x10000(runtime)/0x0(none)}" app yes $T
expect_ok "frameworks need no runtime flag" check_signature_text "${good_sig/0x10000(runtime)/0x0(none)}" fw no $T
expect_fail "no timestamp" check_signature_text "${good_sig/Timestamp=/Signed Time=}" app yes $T
expect_fail "ad-hoc" check_signature_text 'CodeDirectory v=20400 size=1 flags=0x2(adhoc) hashes=1
Signature=adhoc
TeamIdentifier=not set' app yes $T

# --- verify_app_signatures (with a fake codesign; real signing needs the team certificate) ----------
# Fake bundle layout like the real Sparkle.framework: Versions/B with a Current symlink.
make_fake_app() {
  local app="$1" fw
  fw="$app/Contents/Frameworks/Sparkle.framework"
  mkdir -p "$app/Contents/MacOS" "$fw/Versions/B/XPCServices/Downloader.xpc" "$fw/Versions/B/XPCServices/Installer.xpc" \
    "$fw/Versions/B/Updater.app"
  touch "$fw/Versions/B/Autoupdate"
  ln -s B "$fw/Versions/Current"
}
# Signs everything as good_sig, except paths listed in FAKE_UNSIGNED (Apple Development) or
# FAKE_NO_RUNTIME (no hardened runtime).
FAKE_UNSIGNED=""
FAKE_NO_RUNTIME=""
codesign() {
  local path="${*: -1}" text="$good_sig"
  [[ "$1" == "--verify" ]] && return 0
  [[ -n "$FAKE_UNSIGNED" && "$path" == *"$FAKE_UNSIGNED" ]] && text="${good_sig/Developer ID Application/Apple Development}"
  [[ -n "$FAKE_NO_RUNTIME" && "$path" == *"$FAKE_NO_RUNTIME" ]] && text="${good_sig/0x10000(runtime)/0x0(none)}"
  echo "$text" >&2
}
make_fake_app "$TMP/ok/Dexterity.app"
expect_ok "fully signed app" verify_app_signatures "$TMP/ok/Dexterity.app" $T
expect_fail "wrong team" verify_app_signatures "$TMP/ok/Dexterity.app" OTHERTEAM1
FAKE_UNSIGNED="Autoupdate"
expect_fail "Autoupdate not signed with Developer ID" verify_app_signatures "$TMP/ok/Dexterity.app" $T
FAKE_UNSIGNED="Installer.xpc"
expect_fail "a present XPC service is checked too" verify_app_signatures "$TMP/ok/Dexterity.app" $T
FAKE_UNSIGNED=""
FAKE_NO_RUNTIME="Updater.app"
expect_fail "Updater.app without hardened runtime" verify_app_signatures "$TMP/ok/Dexterity.app" $T
FAKE_NO_RUNTIME="Sparkle.framework"
expect_ok "the framework itself needs no runtime flag" verify_app_signatures "$TMP/ok/Dexterity.app" $T
FAKE_NO_RUNTIME=""
make_fake_app "$TMP/noxpc/Dexterity.app"
rm -rf "$TMP/noxpc/Dexterity.app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices"
expect_ok "XPC services are optional" verify_app_signatures "$TMP/noxpc/Dexterity.app" $T
make_fake_app "$TMP/noauto/Dexterity.app"
rm "$TMP/noauto/Dexterity.app/Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate"
expect_fail "Autoupdate is required" verify_app_signatures "$TMP/noauto/Dexterity.app" $T
make_fake_app "$TMP/noupd/Dexterity.app"
rm -rf "$TMP/noupd/Dexterity.app/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app"
expect_fail "Updater.app is required" verify_app_signatures "$TMP/noupd/Dexterity.app" $T
make_fake_app "$TMP/nofw/Dexterity.app"
rm -rf "$TMP/nofw/Dexterity.app/Contents/Frameworks/Sparkle.framework"
expect_fail "Sparkle.framework is required" verify_app_signatures "$TMP/nofw/Dexterity.app" $T
unset -f codesign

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
write_appcast "$TMP/nine.xml" "9::$STABLE_U:10:sig" "099::$STABLE_U:10:sig"
expect_ok "numbers compare as numbers, not text or octal" check_build_is_newest "$TMP/nine.xml" 100
expect_fail "leading zeros still compare as decimal" check_build_is_newest "$TMP/nine.xml" 99

# --- set_key_args ---------------------------------------------------------------------------------
set_key_args keychain:dexterity
expect_eq "keychain key source" "${KEY_ARGS[*]}" "--account dexterity"
set_key_args file:/tmp/k
expect_eq "file key source" "${KEY_ARGS[*]}" "--ed-key-file /tmp/k"
expect_fail "empty key source" set_key_args ""
expect_fail "unknown key source" set_key_args "env:KEY"
expect_fail "keychain without account" set_key_args "keychain:"

# --- arguments and version ------------------------------------------------------------------------
parse_args beta && expect_eq "beta" "$CHANNEL/$DRY_RUN" "beta/0"
parse_args stable --dry-run && expect_eq "stable dry run" "$CHANNEL/$DRY_RUN" "stable/1"
parse_args --dry-run beta && expect_eq "flag first" "$CHANNEL/$DRY_RUN" "beta/1"
for args in "" "garbage beta" "beta garbage" "stable beta" "beta beta" "--dry-run" "beta --force" "Beta"; do
  # shellcheck disable=SC2086
  if parse_args $args; then fail "parse_args '$args' should fail"; fi
done
expect_ok "x.y.z" valid_version 0.1.0
expect_ok "x.y.z with big numbers" valid_version 10.20.300
for v in "" 0.1 0.1.0-beta 1.0.0.0 v1.0.0 "1.0.0 "; do
  expect_fail "version '$v'" valid_version "$v"
done

# --- usage ----------------------------------------------------------------------------------------
# Usage errors exit with 2, before anything else happens.
expect_exit() {
  local name="$1" want="$2" got=0
  shift 2
  "$@" >/dev/null 2>&1 || got=$?
  [[ "$got" == "$want" ]] || fail "$name: exit $got, expected $want"
}
expect_exit "no channel" 2 bash "$ROOT/scripts/release.sh"
expect_exit "unknown channel" 2 bash "$ROOT/scripts/release.sh" nightly
expect_exit "garbage before the channel" 2 bash "$ROOT/scripts/release.sh" garbage beta
expect_exit "two channels" 2 bash "$ROOT/scripts/release.sh" stable beta
expect_exit "unknown flag" 2 bash "$ROOT/scripts/release.sh" beta --force

# The stable confirmation: no terminal, wrong answer and end of input all abort.
out="$(confirm_stable 0.1.0 </dev/null 2>&1)" && fail "confirm_stable without a terminal should abort"
[[ "$out" == *"person at the keyboard"* ]] || fail "confirm_stable without a terminal: got '$out'"
# `expect` (part of macOS) gives the shell a terminal, waits for the question, then answers. Piping into
# `script` instead is a race: it may send end of input before the answer.
#   confirm_with keys -> prints what the terminal showed
confirm_with() {
  RELEASE_SH="$ROOT/scripts/release.sh" ANSWER="$1" expect -c '
    set timeout 20
    spawn -noecho bash -c {source "$RELEASE_SH"; confirm_stable 0.1.0 && echo CONFIRMED}
    expect {
      "STABLE channel: " { send -- $env(ANSWER) }
      timeout { puts "NO QUESTION"; exit 1 }
      eof { puts "NO QUESTION"; exit 1 }
    }
    expect eof' 2>&1 || true
}
out="$(confirm_with $'\x04')"
[[ "$out" == *"Aborted: no answer."* && "$out" != *CONFIRMED* ]] || fail "end of input should abort, got: $out"
out="$(confirm_with $'0.2.0\r')"
[[ "$out" == *"Aborted."* && "$out" != *CONFIRMED* ]] || fail "a wrong version should abort, got: $out"
out="$(confirm_with $'0.1.0\r')"
[[ "$out" == *CONFIRMED* ]] || fail "the right version should confirm, got: $out"
# Without a public key the script stops before building anything (the key check comes first).
if [[ -z "$repo_key" ]]; then
  out="$(DEXTERITY_TEAM_ID=TEST bash "$ROOT/scripts/release.sh" beta --dry-run 2>&1 || true)"
  [[ "$out" == *"SPARKLE_PUBLIC_ED_KEY"* ]] || fail "release.sh without a key should stop with a clear message, got: $out"
fi

# --- check_feed_present ---------------------------------------------------------------------------
(
  released_tags_other_than() { [[ "$1" == "v1.0.0" ]] && return 0; echo "v0.1.0-beta.5"; }
  touch "$TMP/feed-present.xml"
  check_feed_present "$TMP/feed-present.xml" v0.1.0-beta.9 2>/dev/null || fail "an existing feed should pass"
  check_feed_present "$TMP/no-feed.xml" v1.0.0 2>/dev/null || fail "no feed and no other release: the very first release"
  out="$(check_feed_present "$TMP/no-feed.xml" v0.1.0-beta.9 2>&1)" && fail "a missing feed after a release should stop"
  [[ "$out" == *"v0.1.0-beta.5"* && "$out" == *"Restore it"* ]] || fail "missing-feed message should name the releases: $out"
  released_tags_other_than() { return 1; }
  check_feed_present "$TMP/no-feed.xml" v0.1.0-beta.9 2>/dev/null && fail "tags that cannot be listed must stop, not count as none"
  exit "$FAILURES"
) || FAILURES=$((FAILURES + 1))

# --- publish_appcast ------------------------------------------------------------------------------
# Against a local bare repository; the signing step is replaced, appcast_smoke_test.sh covers it.
(
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
  export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
  prepare_appcast() { mkdir -p "$3" && { cat "$2" 2>/dev/null || true; echo "item $7"; } >"$3/$APPCAST_NAME"; }
  sleep() { :; }
  # No release tags yet (offline): the first publish starts the feed.
  released_tags_other_than() { :; }
  origin="$TMP/origin.git" pages="$TMP/pages" other="$TMP/other"
  published() { git -C "$origin" show "$PAGES_BRANCH:$APPCAST_NAME" 2>/dev/null; }
  publish() { publish_appcast bin "$pages" "$TMP/publish-stage" zip "v$1" beta "$1" key 2>/dev/null; }

  git init --quiet --bare "$origin"
  git init --quiet "$other"
  git -C "$other" checkout --quiet -b "$PAGES_BRANCH"
  touch "$other/.nojekyll"
  git -C "$other" add .nojekyll
  git -C "$other" commit --quiet -m start
  git -C "$other" push --quiet "$origin" "$PAGES_BRANCH"
  git clone --quiet --branch "$PAGES_BRANCH" "$origin" "$pages"

  publish 1 || fail "publish_appcast should publish"
  expect_eq "published feed" "$(published)" "item 1"

  # A commit that fails must not be reported as published.
  printf '#!/bin/sh\nexit 1\n' >"$pages/.git/hooks/pre-commit"
  chmod +x "$pages/.git/hooks/pre-commit"
  publish 2 && fail "publish_appcast should fail when the commit fails"
  expect_eq "feed after a failed commit" "$(published)" "item 1"
  rm "$pages/.git/hooks/pre-commit"

  # Someone else pushes between our fetch and our push: the first push is rejected, the second attempt
  # starts from their version and keeps it.
  git -C "$other" pull --quiet "$origin" "$PAGES_BRANCH"
  printf '#!/bin/sh\nrm "$0"\nunset GIT_DIR\ncd "%s" && echo "item other" >>%s && git commit --quiet -am other && git push --quiet "%s" %s\n' \
    "$other" "$APPCAST_NAME" "$origin" "$PAGES_BRANCH" >"$pages/.git/hooks/pre-push"
  chmod +x "$pages/.git/hooks/pre-push"
  publish 3 || fail "publish_appcast should retry after a rejected push"
  expect_eq "feed after a rejected push" "$(published | tr '\n' ',')" "item 1,item other,item 3,"
  exit "$FAILURES"
) || FAILURES=$((FAILURES + 1))

if (( FAILURES )); then
  echo "release_test: $FAILURES failure(s)" >&2
  exit 1
fi
echo "release_test: all passed"
