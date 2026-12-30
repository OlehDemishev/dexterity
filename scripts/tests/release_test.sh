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
  touch "$fw/Versions/B/Autoupdate" "$app/Contents/MacOS/DexterityFanHelper"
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
FAKE_UNSIGNED="DexterityFanHelper"
expect_fail "the fan helper is checked too" verify_app_signatures "$TMP/ok/Dexterity.app" $T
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

# --- tag_state ------------------------------------------------------------------------------------
(
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
  export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
  git init --quiet --bare "$TMP/tags-origin.git"
  git init --quiet "$TMP/tags"
  git -C "$TMP/tags" commit --quiet --allow-empty -m one
  git -C "$TMP/tags" remote add origin "$TMP/tags-origin.git"
  expect_eq "a tag nobody made is new" "$(tag_state v1.0.0 "$TMP/tags")" new
  git -C "$TMP/tags" tag v1.0.0
  expect_eq "a local tag is not on origin yet" "$(tag_state v1.0.0 "$TMP/tags")" new
  git -C "$TMP/tags" push --quiet origin v1.0.0
  expect_eq "a pushed tag exists" "$(tag_state v1.0.0 "$TMP/tags")" exists
  expect_eq "another tag that only starts the same is new" "$(tag_state v1.0.0-beta.1 "$TMP/tags")" new
  git -C "$TMP/tags" remote set-url origin "$TMP/missing.git"
  expect_eq "an origin that cannot be asked is not 'new'" "$(tag_state v2.0.0 "$TMP/tags")" unknown
  exit "$FAILURES"
) || FAILURES=$((FAILURES + 1))

# --- the release lock (#44) -----------------------------------------------------------------------
# Everything in temporary folders: the lock of the real repository is never touched.
RELEASE_SH="$ROOT/scripts/release.sh"
export RELEASE_SH
# hold_lock LOCK [what]: a separate process takes the lock and keeps it (exec sleep keeps its PID and start
# time) until killed; prints its PID once the lock is taken, fails if it never is. Killed, it leaves a lock of
# a dead process. Extra environment for the holder: HOLDER_ENV="LANG=... TZ=...".
hold_lock() {
  # shellcheck disable=SC2086
  env ${HOLDER_ENV:-} bash -c 'source "$RELEASE_SH"; acquire_release_lock "$1" "$2" || exit 1; exec sleep 120' \
    _ "$1" "${2:-beta}" >/dev/null 2>&1 &
  local pid=$! i
  for i in $(seq 1 400); do
    if [[ "$(release_lock_field "$1" pid)" == "$pid" ]]; then echo "$pid"; return 0; fi
    sleep 0.05
  done
  kill "$pid" 2>/dev/null || true
  echo "hold_lock: no lock after 20 s" >&2
  return 1
}
# Kills a process and waits until it is really gone (it may not be a child of this shell). Up to 20 s.
stop() {
  local i
  kill "$1" 2>/dev/null || true
  for i in $(seq 1 400); do
    ps -p "$1" >/dev/null 2>&1 || return 0
    sleep 0.05
  done
  fail "process $1 did not stop"
}
# write_owner LOCK PID START: a lock as another process would have left it.
write_owner() {
  mkdir -p "$1"
  printf 'token=other\npid=%s\nstart=%s\nsince=2026-12-17 10:00:00 +0100\ndir=/elsewhere\ncommand=release.sh beta\n' \
    "$2" "$3" >"$1/owner"
}
sleep 0 &
DEAD_PID=$!
wait "$DEAD_PID"

LOCKS="$TMP/locks"
mkdir -p "$LOCKS"
(
  L="$LOCKS/basic.lock"
  acquire_release_lock "$L" "beta --dry-run" || fail "a free lock should be taken"
  expect_eq "the owner is this process" "$(release_lock_field "$L" pid)" "$$"
  expect_eq "the owner's start time" "$(release_lock_field "$L" start)" "$(process_start $$)"
  expect_eq "the owner says what runs" "$(release_lock_field "$L" command)" "release.sh beta --dry-run"
  [[ -n "$(release_lock_field "$L" since)" ]] || fail "the owner says since when"
  [[ ! -e "$L.owner.$$" ]] || fail "no prepared owner file is left"
  release_release_lock
  [[ ! -e "$L" ]] || fail "release_release_lock should remove the lock"
  release_release_lock || fail "releasing twice is harmless"

  # Someone else's lock is never removed, even when this process thinks it holds it.
  acquire_release_lock "$L" beta || fail "the lock should be free again"
  sed -i '' 's/^token=.*/token=someone-else/' "$L/owner"
  release_release_lock
  [[ -f "$L/owner" ]] || fail "a lock with another owner's token must stay"
  rm -rf "$L"
  exit "$FAILURES"
) || FAILURES=$((FAILURES + 1))

# A live owner: refused at once, and told who holds the lock and since when; the lock stays as it was.
L="$LOCKS/live.lock"
holder="$(hold_lock "$L" "stable --dry-run")" || fail "hold_lock (live)"
before="$(cat "$L/owner" 2>/dev/null || true)"
out="$(acquire_release_lock "$L" beta 2>&1)" && fail "a lock held by a live process must be refused"
[[ "$out" == *"another release is running: pid $holder since 20"* && "$out" == *"release.sh stable --dry-run"* ]] \
  || fail "the refusal should name the owner, got: $out"
expect_eq "a refused lock is unchanged" "$(cat "$L/owner" 2>/dev/null || true)" "$before"
# The owner dies (crash, kill -9): the next release takes the lock over.
stop "$holder"
( acquire_release_lock "$L" beta 2>/dev/null && [[ "$(release_lock_field "$L" pid)" == "$$" ]] ) \
  || fail "the lock of a dead process should be taken over"
rm -rf "$L"

# Holder and challenger in different locales and time zones (a Terminal and an agent shell): still live.
L="$LOCKS/tz.lock"
holder="$(HOLDER_ENV="LANG=ru_RU.UTF-8 LC_ALL=ru_RU.UTF-8 TZ=Asia/Tokyo" hold_lock "$L")" || fail "hold_lock (tz)"
out="$( (export LANG=de_DE.UTF-8 LC_ALL=de_DE.UTF-8 TZ=America/New_York; acquire_release_lock "$L" beta) 2>&1)" \
  && fail "another LANG or TZ must not make a live lock look stale"
[[ "$out" == *"another release is running: pid $holder"* ]] || fail "tz: the refusal should name the owner, got: $out"
expect_eq "tz: the owner is still the holder" "$(release_lock_field "$L" pid)" "$holder"
stop "$holder"
rm -rf "$L"

# A dead owner's PID now belongs to another process (this shell, which started at another time).
write_owner "$LOCKS/reused.lock" "$$" "Mon Jan  1 00:00:00 2001"
( acquire_release_lock "$LOCKS/reused.lock" beta 2>/dev/null ) || fail "a lock whose PID was reused should be taken over"
# The same PID with its real start time is the owner itself: live.
write_owner "$LOCKS/same.lock" "$$" "$(process_start $$)"
before="$(cat "$LOCKS/same.lock/owner")"
out="$( (acquire_release_lock "$LOCKS/same.lock" beta) 2>&1)" && fail "a lock of a live PID with its start time is live"
[[ "$out" == *"another release is running: pid $$ since 2026-12-17"* ]] || fail "same: the refusal should name the owner, got: $out"
expect_eq "same: the lock is unchanged" "$(cat "$LOCKS/same.lock/owner")" "$before"
write_owner "$LOCKS/dead.lock" "$DEAD_PID" "Mon Jan  1 00:00:00 2001"
( acquire_release_lock "$LOCKS/dead.lock" beta 2>/dev/null ) || fail "a lock of a PID that does not exist is stale"
mkdir -p "$LOCKS/garbage.lock" && echo nonsense >"$LOCKS/garbage.lock/owner"
( acquire_release_lock "$LOCKS/garbage.lock" beta 2>/dev/null ) || fail "an owner file that is not ours is stale"
# A folder without an owner file is being taken right now; after a minute its taker is gone.
RELEASE_LOCK_RETRY_SECONDS=0.1
mkdir -p "$LOCKS/new.lock"
out="$( (acquire_release_lock "$LOCKS/new.lock" beta) 2>&1)" && fail "a lock that is being taken must be refused"
[[ "$out" == *"rm -rf"* ]] || fail "a lock that never gets an owner: say how to remove it, got: $out"
touch -t 202001010000 "$LOCKS/new.lock"
( acquire_release_lock "$LOCKS/new.lock" beta 2>/dev/null ) || fail "an old lock without an owner should be taken over"
# Someone is taking over a stale lock right now (a fresh claim): wait, do not race.
B="$LOCKS/broken.lock"
write_owner "$B" "$DEAD_PID" x
mkdir "$B.break"
out="$( (acquire_release_lock "$B" beta) 2>&1)" && fail "a takeover in progress must not be raced"
[[ "$out" == *"rm -rf"* && -d "$B.break" && -f "$B/owner" ]] || fail "a takeover in progress: left alone, got: $out"
# The one taking over died: its claim gets old, and a claim inside it decides who goes on.
touch -t 202001010000 "$B.break"
mkdir "$B.break/break"
( acquire_release_lock "$B" beta 2>/dev/null ) && fail "a fresh claim inside an old one must not be raced"
[[ -d "$B.break/break" && -f "$B/owner" ]] || fail "the fresh inner claim is left alone"
rmdir "$B.break/break"
touch -t 202001010000 "$B.break"
( acquire_release_lock "$B" beta 2>/dev/null && [[ "$(release_lock_field "$B" pid)" == "$$" ]] ) \
  || fail "a lock whose takeover died should be taken over"
[[ ! -e "$B.break" ]] || fail "the abandoned claims are removed"
RELEASE_LOCK_RETRY_SECONDS=1

# Racing: eight processes start together for a free lock, then for one stale lock. Whoever holds the lock
# checks that nobody else is inside at the same time: mkdir is atomic, and only one of them may remove the
# stale lock (a second removal would delete the lock the first had just taken, and both would be inside).
# A loser that retries may get the lock after the winner is done: that is fine, overlapping is not.
#   race lock results -> prints "<times inside> <overlaps>"
race() {
  local lock="$1" results="$2" i pids=()
  rm -rf "$results" "$TMP/go" "$TMP/inside"
  touch "$results"
  for i in 1 2 3 4 5 6 7 8; do
    bash -c 'source "$RELEASE_SH"
      while [[ ! -e "$3" ]]; do :; done
      if acquire_release_lock "$1" beta 2>/dev/null; then
        if mkdir "$4" 2>/dev/null; then echo inside >>"$2"; sleep 1; rmdir "$4"; else echo overlap >>"$2"; fi
        release_release_lock
      fi' _ "$lock" "$results" "$TMP/go" "$TMP/inside" &
    pids+=($!)
  done
  sleep 0.5
  touch "$TMP/go"
  for i in "${pids[@]}"; do wait "$i" || true; done
  echo "$(grep -c inside "$results") $(grep -c overlap "$results")"
}
out="$(race "$LOCKS/race.lock" "$TMP/race1")"
[[ "$out" == [1-8]" 0" ]] || fail "a free lock: someone inside, nobody at the same time; got '$out'"
[[ ! -e "$LOCKS/race.lock" ]] || fail "the winner releases the lock"
for round in 1 2 3; do
  write_owner "$LOCKS/race.lock" "$DEAD_PID" "Mon Jan  1 00:00:00 2001"
  out="$(race "$LOCKS/race.lock" "$TMP/race-stale$round")"
  [[ "$out" == [1-8]" 0" ]] || fail "a stale lock, round $round: someone inside, nobody at the same time; got '$out'"
  [[ ! -e "$LOCKS/race.lock" && ! -e "$LOCKS/race.lock.break" ]] || fail "round $round: lock and takeover claim are gone"
done

# take_release_lock: the lock of the repository's common git folder, freed on exit, failure, Ctrl-C and
# SIGTERM, with the exit status kept.
(
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
  export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
  R="$(cd "$TMP" && pwd -P)/lockrepo"
  mkdir -p "$R/scripts"
  cp "$ROOT/scripts/release.sh" "$R/scripts/release.sh"
  printf 'settings:\n  base:\n    MARKETING_VERSION: "0.1.0"\n    SPARKLE_PUBLIC_ED_KEY: "%s"\n' "$FAKE_KEY" >"$R/project.yml"
  printf 'build/\n' >"$R/.gitignore"
  git init --quiet "$R"
  git -C "$R" add -A
  git -C "$R" commit --quiet -m one
  git -C "$R" worktree add --quiet "$TMP/lockwt" 2>/dev/null
  RL="$R/.git/dexterity-release.lock"
  expect_eq "the lock lives in the common git folder" "$(cd "$TMP/lockwt" && release_lock_path)" "$RL"
  expect_eq "the same from the main checkout" "$(cd "$R" && release_lock_path)" "$RL"
  expect_fail "no lock outside a git checkout" bash -c 'cd / && source "$RELEASE_SH" && release_lock_path'

  # in_repo DIR SCRIPT: runs SCRIPT after sourcing release.sh in DIR; prints its output, returns its status.
  in_repo() { (cd "$1" && bash -c "source scripts/release.sh; $2") 2>&1; }
  status=0; out="$(in_repo "$R" 'take_release_lock beta; [[ -f "$RELEASE_LOCK/owner" ]] || exit 9; exit 3')" || status=$?
  expect_eq "exit status kept" "$status" 3
  [[ ! -e "$RL" ]] || fail "the lock goes away on exit"
  status=0; out="$(in_repo "$R" 'take_release_lock beta; [[ -f "$RELEASE_LOCK/owner" ]] || exit 9; (exit 7); echo not reached')" || status=$?
  expect_eq "a failing command (set -e) keeps its status" "$status/$out" "7/"
  [[ ! -e "$RL" ]] || fail "the lock goes away when a command fails"
  status=0; out="$(in_repo "$R" 'take_release_lock beta; die "the build failed"')" || status=$?
  expect_eq "die keeps status and message" "$status/$out" "1/error: the build failed"
  [[ ! -e "$RL" ]] || fail "the lock goes away on die"

  # SIGTERM while the script waits for a command.
  (cd "$R" && exec bash -c 'source scripts/release.sh; take_release_lock beta; sleep 30 & echo $! >"$1"; wait' _ "$TMP/sleep.pid") &
  term=$!
  for i in $(seq 1 400); do [[ -f "$RL/owner" && -s "$TMP/sleep.pid" ]] && break; sleep 0.05; done
  [[ -f "$RL/owner" ]] || fail "the SIGTERM test should hold the lock"
  kill -TERM "$term"
  status=0; wait "$term" || status=$?
  kill "$(cat "$TMP/sleep.pid")" 2>/dev/null || true
  expect_eq "SIGTERM exit status" "$status" 143
  [[ ! -e "$RL" ]] || fail "the lock goes away on SIGTERM"

  # Ctrl-C at a terminal (expect gives the script one): SIGINT reaches the script and the command it waits for
  # (the command itself says LOCKED, so it runs when Ctrl-C comes).
  out="$(cd "$R" && expect -c '
    set timeout 20
    spawn -noecho bash -c {source scripts/release.sh; take_release_lock beta; sh -c "echo LOCKED; exec sleep 30"}
    expect {
      "LOCKED" { send "\003" }
      timeout { puts "NO LOCK"; exit 1 }
      eof { puts "NO LOCK"; exit 1 }
    }
    expect eof
    puts "STATUS [lindex [wait] 3]"' 2>&1 || true)"
  [[ "$out" == *"STATUS 130"* ]] || fail "Ctrl-C should end the script with 130, got: $out"
  [[ ! -e "$RL" ]] || fail "the lock goes away on Ctrl-C"

  # A second release.sh, in the same checkout or in another worktree, dry run included, stops before it
  # touches build/release and names the holder. Fake gh and xcrun fail at once should it ever get further.
  mkdir -p "$TMP/fakebin" "$R/build/release" "$TMP/lockwt/build/release"
  for t in gh xcrun xcodebuild xcodegen; do printf '#!/bin/sh\nexit 1\n' >"$TMP/fakebin/$t"; chmod +x "$TMP/fakebin/$t"; done
  touch "$R/build/release/keep" "$TMP/lockwt/build/release/keep"
  holder="$(cd "$R" && hold_lock "$RL" "beta")" || fail "hold_lock (repo)"
  expect_eq "a held lock does not make the checkout dirty" "$(git -C "$R" status --porcelain)" ""
  expect_eq "nor a worktree" "$(git -C "$TMP/lockwt" status --porcelain)" ""
  for dir in "$R" "$TMP/lockwt"; do
    for args in "beta --dry-run" "beta" "stable --dry-run" "stable"; do
      status=0
      # shellcheck disable=SC2086
      out="$(PATH="$TMP/fakebin:$PATH" DEXTERITY_TEAM_ID=TEST bash "$dir/scripts/release.sh" $args </dev/null 2>&1)" || status=$?
      expect_eq "second release.sh $args in ${dir##*/}: status" "$status" 1
      [[ "$out" == *"another release is running: pid $holder since "* && "$out" != *"==> Preflight"* ]] \
        || fail "second release.sh $args in ${dir##*/} should name the holder, got: $out"
      [[ -f "$dir/build/release/keep" ]] || fail "second release.sh $args in ${dir##*/} touched build/release"
    done
  done
  [[ "$(release_lock_field "$RL" pid)" == "$holder" ]] || fail "the refused runs left the holder's lock alone"

  # The recovery command for the appcast waits its turn too, and works once the lock is free.
  recover="$(recovery_command "$R" bin "$TMP/no-pages" "$TMP/stage" zip v0.1.0-beta.1 beta 1 key)"
  [[ "$recover" == "cd "*" && bash -c "*"take_release_lock"*"publish_appcast"* ]] || fail "recovery command: $recover"
  status=0; out="$(PATH="$TMP/fakebin:$PATH" bash -c "$recover" 2>&1)" || status=$?
  [[ "$status" != 0 && "$out" == *"another release is running: pid $holder"* ]] \
    || fail "the recovery command must not run while a release holds the lock, got: $out"
  stop "$holder"
  status=0; out="$(PATH="$TMP/fakebin:$PATH" bash -c "$recover" 2>&1)" || status=$?
  [[ "$status" != 0 && "$out" == *"cannot fetch $PAGES_BRANCH"* ]] \
    || fail "the recovery command should get to publish_appcast, got: $out"
  [[ ! -e "$RL" ]] || fail "the recovery command frees the lock"
  git -C "$R" worktree remove --force "$TMP/lockwt"
  exit "$FAILURES"
) || FAILURES=$((FAILURES + 1))

# --- The provisioning profile (ADR-0034) ------------------------------------------------------------
# Profiles are signed with a throwaway self-signed key made here (openssl), never a real one; the app is
# signed ad hoc. No keychain, no network.
PT="$TMP/profiles"
mkdir -p "$PT"
NOW="$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' 2030-01-01T00:00:00Z +%s)"
# make_profile_plist name team group expiry [app-id] [devices: all|dev|both|false]
# Keys as in a real Developer ID profile: ProvisionsAllDevices true and no ProvisionedDevices; a development
# profile has ProvisionedDevices and no ProvisionsAllDevices.
make_profile_plist() {
  local devices
  case "${6:-all}" in
    all) devices='<key>ProvisionsAllDevices</key><true/>' ;;
    dev) devices='<key>ProvisionedDevices</key><array><string>00000000-0000000000000000</string></array>' ;;
    both) devices='<key>ProvisionsAllDevices</key><true/><key>ProvisionedDevices</key><array><string>00000000-0000000000000000</string></array>' ;;
    false) devices='<key>ProvisionsAllDevices</key><false/>' ;;
  esac
  cat >"$PT/$1.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Name</key><string>Test profile</string>
  <key>TeamIdentifier</key><array><string>$2</string></array>
  <key>Entitlements</key><dict>
    <key>com.apple.application-identifier</key><string>${5:-$2.app.dexterity}</string>
    <key>keychain-access-groups</key><array><string>$3</string></array>
  </dict>
  <key>ExpirationDate</key><date>$4</date>
  $devices
</dict></plist>
PLIST
}
make_profile_plist wildcard TEAM123456 'TEAM123456.*' 2044-12-12T05:45:35Z
make_profile_plist explicit TEAM123456 TEAM123456.app.dexterity 2044-12-12T05:45:35Z
make_profile_plist otherteam OTHER65432 'OTHER65432.*' 2044-12-12T05:45:35Z
make_profile_plist mixed OTHER65432 'TEAM123456.*' 2044-12-12T05:45:35Z
make_profile_plist othergroup TEAM123456 TEAM123456.app.other 2044-12-12T05:45:35Z
make_profile_plist expired TEAM123456 'TEAM123456.*' 2029-12-31T23:59:59Z
make_profile_plist soon TEAM123456 'TEAM123456.*' 2030-02-15T00:00:00Z
make_profile_plist edge TEAM123456 'TEAM123456.*' 2030-03-02T00:00:00Z
make_profile_plist development TEAM123456 'TEAM123456.*' 2044-12-12T05:45:35Z 'TEAM123456.*' dev
make_profile_plist devandall TEAM123456 'TEAM123456.*' 2044-12-12T05:45:35Z '' both
make_profile_plist notall TEAM123456 'TEAM123456.*' 2044-12-12T05:45:35Z '' false
make_profile_plist otherapp TEAM123456 'TEAM123456.*' 2044-12-12T05:45:35Z TEAM123456.app.other
make_profile_plist otherteamapp TEAM123456 'TEAM123456.*' 2044-12-12T05:45:35Z OTHER65432.app.dexterity
make_profile_plist wildcardapp TEAM123456 'TEAM123456.*' 2044-12-12T05:45:35Z 'TEAM123456.*'
sed '/ExpirationDate/d' "$PT/wildcard.plist" >"$PT/nodate.plist"

expect_ok "profile: team wildcard group" check_profile_plist "$PT/wildcard.plist" TEAM123456 "$NOW"
expect_ok "profile: explicit group" check_profile_plist "$PT/explicit.plist" TEAM123456 "$NOW"
expect_eq "profile: prints the expiry" "$(check_profile_plist "$PT/wildcard.plist" TEAM123456 "$NOW" 2>/dev/null)" "2044-12-12T05:45:35Z"
expect_fail "profile: another team" check_profile_plist "$PT/otherteam.plist" TEAM123456 "$NOW"
expect_fail "profile: our group, but issued to another team" check_profile_plist "$PT/mixed.plist" TEAM123456 "$NOW"
expect_fail "profile: our profile, another team asked" check_profile_plist "$PT/wildcard.plist" OTHER65432 "$NOW"
expect_fail "profile: another group" check_profile_plist "$PT/othergroup.plist" TEAM123456 "$NOW"
expect_fail "profile: development, for some Macs only" check_profile_plist "$PT/development.plist" TEAM123456 "$NOW"
expect_fail "profile: all devices and a device list" check_profile_plist "$PT/devandall.plist" TEAM123456 "$NOW"
expect_fail "profile: ProvisionsAllDevices false" check_profile_plist "$PT/notall.plist" TEAM123456 "$NOW"
expect_fail "profile: another app id" check_profile_plist "$PT/otherapp.plist" TEAM123456 "$NOW"
expect_fail "profile: our app id of another team" check_profile_plist "$PT/otherteamapp.plist" TEAM123456 "$NOW"
expect_ok "profile: wildcard app id of the team" check_profile_plist "$PT/wildcardapp.plist" TEAM123456 "$NOW"
expect_fail "profile: expired" check_profile_plist "$PT/expired.plist" TEAM123456 "$NOW"
expect_fail "profile: no expiry date" check_profile_plist "$PT/nodate.plist" TEAM123456 "$NOW"
expect_fail "profile: no team" check_profile_plist "$PT/wildcard.plist" "" "$NOW"
expect_fail "profile: no file" check_profile_plist "$PT/missing.plist" TEAM123456 "$NOW"
out="$(check_profile_plist "$PT/soon.plist" TEAM123456 "$NOW" 2>&1 >/dev/null)" || fail "a profile that expires soon still passes"
[[ "$out" == *"warning: the provisioning profile expires on 2030-02-15T00:00:00Z, in 45 days"* ]] || fail "expiry warning, got: $out"
out="$(check_profile_plist "$PT/edge.plist" TEAM123456 "$NOW" 2>&1 >/dev/null)" || fail "a profile 60 days away passes"
[[ -z "$out" ]] || fail "no warning at 60 days, got: $out"
out="$(check_profile_plist "$PT/wildcard.plist" TEAM123456 "$NOW" 2>&1 >/dev/null)" || fail "a far-away profile passes"
[[ -z "$out" ]] || fail "no warning for a profile far away, got: $out"

# plist_array_has on a long array, its first item matching: with `grep -q` behind a pipe under pipefail this
# could fail (SIGPIPE) on a valid plist.
{
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>groups</key><array>'
  printf '<string>TEAM123456.app.dexterity</string>'
  for i in $(seq 1 5000); do printf '<string>TEAM123456.filler.%s</string>' "$i"; done
  printf '</array><key>single</key><string>  spaced value  </string></dict></plist>'
} >"$PT/long.plist"
for i in 1 2 3 4 5; do expect_ok "plist_array_has: first of a long array ($i)" plist_array_has "$PT/long.plist" :groups TEAM123456.app.dexterity; done
expect_ok "plist_array_has: last of a long array" plist_array_has "$PT/long.plist" :groups TEAM123456.filler.5000
expect_fail "plist_array_has: a prefix is not a match" plist_array_has "$PT/long.plist" :groups TEAM123456.app
expect_fail "plist_array_has: a pattern is not a match" plist_array_has "$PT/long.plist" :groups 'TEAM123456.app.dexterit?'
expect_ok "plist_array_has: a single value" plist_array_has "$PT/long.plist" :single "spaced value"
expect_fail "plist_array_has: missing key" plist_array_has "$PT/long.plist" :nope x

# A fake app: /usr/bin/true, signed ad hoc with or without the keychain group, and a CMS-signed profile.
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$PT/key.pem" -out "$PT/cert.pem" -days 1 \
  -subj "/CN=release_test throwaway" >/dev/null 2>&1 || fail "openssl cannot make a throwaway certificate"
# make_fake_app name profile-plist(or "") entitlements-group(or "")
make_fake_app() {
  local app="$PT/$1/Dexterity.app" ents="$PT/$1.entitlements"
  mkdir -p "$app/Contents/MacOS"
  cp /usr/bin/true "$app/Contents/MacOS/Dexterity"
  printf '%s' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.dexterity.test</string><key>CFBundleExecutable</key><string>Dexterity</string></dict></plist>' >"$app/Contents/Info.plist"
  if [[ -n "$2" ]]; then
    openssl smime -sign -nodetach -binary -in "$2" -signer "$PT/cert.pem" -inkey "$PT/key.pem" -outform DER \
      -out "$app/Contents/embedded.provisionprofile" >/dev/null 2>&1 || fail "openssl cannot sign a test profile"
  fi
  if [[ -n "$3" ]]; then
    printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>keychain-access-groups</key><array><string>%s</string></array></dict></plist>' "$3" >"$ents"
  else
    printf '%s' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict></dict></plist>' >"$ents"
  fi
  codesign --force -s - --entitlements "$ents" "$app" >/dev/null 2>&1 || fail "cannot sign the fake app $1 ad hoc"
}
make_fake_app good "$PT/wildcard.plist" TEAM123456.app.dexterity
make_fake_app noprofile "" TEAM123456.app.dexterity
make_fake_app nogroup "$PT/wildcard.plist" ""
make_fake_app wronggroup "$PT/wildcard.plist" TEAM123456.app.other
make_fake_app expiredapp "$PT/expired.plist" TEAM123456.app.dexterity
make_fake_app devapp "$PT/development.plist" TEAM123456.app.dexterity
make_fake_app corrupt "" TEAM123456.app.dexterity
printf 'not a profile' >"$PT/corrupt/Dexterity.app/Contents/embedded.provisionprofile"
expect_eq "profile_plist decodes a CMS file" \
  "$(profile_plist "$PT/good/Dexterity.app/Contents/embedded.provisionprofile" | plutil -extract Name raw -o - -)" "Test profile"
expect_fail "profile_plist: not CMS" profile_plist "$PT/wildcard.plist"
expect_ok "app: profile and group" verify_app_profile "$PT/good/Dexterity.app" TEAM123456 "$NOW"
expect_fail "app: no profile" verify_app_profile "$PT/noprofile/Dexterity.app" TEAM123456 "$NOW"
expect_fail "app: not signed with the group" verify_app_profile "$PT/nogroup/Dexterity.app" TEAM123456 "$NOW"
expect_fail "app: signed with another group" verify_app_profile "$PT/wronggroup/Dexterity.app" TEAM123456 "$NOW"
expect_fail "app: expired profile" verify_app_profile "$PT/expiredapp/Dexterity.app" TEAM123456 "$NOW"
expect_fail "app: another team" verify_app_profile "$PT/good/Dexterity.app" OTHER65432 "$NOW"
expect_fail "app: development profile" verify_app_profile "$PT/devapp/Dexterity.app" TEAM123456 "$NOW"
expect_fail "app: corrupt profile" verify_app_profile "$PT/corrupt/Dexterity.app" TEAM123456 "$NOW"
expect_ok "app: path with a trailing slash" verify_app_profile "$PT/good/Dexterity.app/" TEAM123456 "$NOW"
# Temp files go to TMPDIR, outside the app, and are gone on every path, failures included.
mkdir -p "$PT/tmpdir"
for app in good noprofile nogroup wronggroup expiredapp devapp corrupt; do
  ( export TMPDIR="$PT/tmpdir"; verify_app_profile "$PT/$app/Dexterity.app/" TEAM123456 "$NOW" ) >/dev/null 2>&1 || true
done
[[ -z "$(ls -A "$PT/tmpdir")" ]] || fail "verify_app_profile left temp files: $(ls -A "$PT/tmpdir")"
[[ -z "$(find "$PT" -name '*.plist' -path '*Dexterity.app*' -not -path '*/Contents/Info.plist')" ]] \
  || fail "verify_app_profile wrote into or next to an app: $(find "$PT" -name '*.plist' -path '*Dexterity.app*' -not -path '*/Contents/Info.plist')"
# shellcheck disable=SC2016
grep -qF 'verify_app_profile "$APP" "$DEXTERITY_TEAM_ID" || exit 1' "$ROOT/scripts/release.sh" || fail "main must check the profile"

if (( FAILURES )); then
  echo "release_test: $FAILURES failure(s)" >&2
  exit 1
fi
echo "release_test: all passed"
