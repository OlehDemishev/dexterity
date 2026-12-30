#!/bin/bash
# Builds, signs, notarizes and publishes a release, then adds it to the Sparkle appcast. Runs ONLY on the
# Mac Mini, never in GitHub Actions: the Sparkle key and the notary password live in its Keychain, and the app
# is signed through the Apple account in its Xcode, with a Developer ID key that Apple keeps (ADR-0028).
#
#   ./scripts/release.sh beta              agents may run this (ADR-0024)
#   ./scripts/release.sh stable            a human only: asks you to type the version to confirm
#   ./scripts/release.sh beta --dry-run    every check, archive, export (signs through the Apple account) and
#                                          signature check; stops before
#                                          notarization, update signing and publishing (stable --dry-run
#                                          does not ask for the version: it publishes nothing)
#
# What it does, in order (ADR-0014, ADR-0032):
#   1. Refuses to start without SPARKLE_PUBLIC_ED_KEY in project.yml, before building anything. Then takes the
#      release lock (.git/dexterity-release.lock of the main checkout, shared by all worktrees): a second run,
#      dry runs included, stops at once and says which process holds it and since when (#44). The lock goes
#      away when the script ends, fails or is interrupted; one left by a dead process is taken over.
#   2. Checks: tools, `gh` login, the notary profile, a clean checkout of a commit that is on main, the tag
#      is new, gh-pages exists and holds the feed (unless no release tag exists yet), the Keychain holds
#      the private key that matches the public key, the new build number is above everything in the appcast.
#   3. ./scripts/check.sh, archive, export with Developer ID, verify the app, Sparkle.framework, Autoupdate
#      and Updater.app (and the XPC services, when present) are signed with Developer ID of this team,
#      a secure timestamp and the hardened runtime. The app must embed a provisioning profile of the team that
#      grants the keychain group of rule approvals (ADR-0034) and is not expired, and be signed with that
#      group; a profile that expires within 60 days is a warning (installed copies stop launching then).
#   4. Notarize and staple, zip.
#   5. gh-pages is fetched again; the published feed must be a regular file that verifies with our key.
#      Then generate_appcast signs the zip and the appcast with the EdDSA key from the Keychain and adds one item (beta items get <sparkle:channel>beta</sparkle:channel>). The result
#      is checked before anything goes public.
#   6. The tag is checked again, then the GitHub release with the zip; waits until the zip is downloadable.
#   7. Only then: gh-pages is fetched again, the appcast regenerated and checked, and pushed in one commit
#      (atomic; retried if someone else pushed meanwhile). Any failure before this leaves the published
#      appcast exactly as it was, and the script prints the one command that finishes the job.
#
# One-time setup on the Mac Mini (the owner; never on CI, never by an agent without approval):
#   export DEXTERITY_TEAM_ID=XXXXXXXXXX                       # your Apple team id
#   Xcode → Settings → Apple Accounts: signed in to that team as its Account Holder. The archive needs an
#   Apple Development certificate in the Keychain (as `make run` does). Developer ID needs none: the export
#   uses the team's cloud-managed certificate, and Xcode creates it when there is none.
#   Provisioning profiles (ADR-0034): Xcode makes them through the Apple account (-allowProvisioningUpdates):
#   "Mac Team Provisioning Profile: *" for the archive and "Mac Team Direct Provisioning Profile:
#   app.dexterity" (Developer ID, 18 years) for the export. Nothing to do by hand.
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

# MARKETING_VERSION must be x.y.z: it becomes the tag and the version users see.
valid_version() {
  [[ "${1:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

usage() {
  echo "usage: $0 beta|stable [--dry-run]" >&2
}

# Sets CHANNEL and DRY_RUN. Exactly one channel; anything else is a usage error (status 2).
parse_args() {
  CHANNEL=""
  DRY_RUN=0
  local arg
  for arg in "$@"; do
    case "$arg" in
      beta|stable)
        [[ -z "$CHANNEL" ]] || return 2
        CHANNEL="$arg"
        ;;
      --dry-run) DRY_RUN=1 ;;
      *) return 2 ;;
    esac
  done
  [[ -n "$CHANNEL" ]] || return 2
}

# The stable channel is released by a person, after reading Fable's release report (ADR-0024, ADR-0025).
confirm_stable() {
  local version="$1" answer
  if [[ ! -t 0 ]]; then
    echo "Stable releases need a person at the keyboard." >&2
    return 1
  fi
  if ! read -r -p "Type the version ($version) to publish it to the STABLE channel: " answer; then
    echo >&2
    echo "Aborted: no answer." >&2
    return 1
  fi
  [[ "$answer" == "$version" ]] || { echo "Aborted." >&2; return 1; }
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

# Checks `codesign -dvv` output: Developer ID of our team, a secure timestamp and (for executables) the
# hardened runtime, all required for notarization.
#   text label needs_runtime(yes|no) team_id
check_signature_text() {
  local text="$1" label="$2" needs_runtime="$3" team="$4"
  if ! grep -q '^Authority=Developer ID Application:' <<<"$text"; then
    echo "error: $label is not signed with Developer ID Application" >&2
    return 1
  fi
  if [[ -z "$team" ]] || ! grep -qx "TeamIdentifier=$team" <<<"$text"; then
    echo "error: $label is not signed by team ${team:-<none>}" >&2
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

# The app and every piece of Sparkle in it must be signed for notarization. The app, the framework,
# Autoupdate and Updater.app are required; the XPC services are optional for an app that is not
# sandboxed and are checked when present.
#   app team_id
verify_app_signatures() {
  local app="$1" team="$2" fw out item
  codesign --verify --deep --strict "$app" || { echo "error: codesign --verify failed for $app" >&2; return 1; }
  fw="$app/Contents/Frameworks/Sparkle.framework"
  local helper="$app/Contents/MacOS/DexterityFanHelper"
  for item in "$app" "$helper" "$fw" "$fw/Versions/Current/Autoupdate" "$fw/Versions/Current/Updater.app"; do
    [[ -e "$item" ]] || { echo "error: $item is missing" >&2; return 1; }
  done
  for item in "$app" "$helper" "$fw" "$fw/Versions/Current/Autoupdate" "$fw/Versions/Current/Updater.app" \
              "$fw/Versions/Current/XPCServices/Downloader.xpc" "$fw/Versions/Current/XPCServices/Installer.xpc"; do
    [[ -e "$item" ]] || continue
    out="$(codesign -dvv "$item" 2>&1)" || { echo "error: cannot read the signature of $item" >&2; return 1; }
    if [[ "$item" == "$fw" ]]; then
      check_signature_text "$out" "$item" no "$team" || return 1
    else
      check_signature_text "$out" "$item" yes "$team" || return 1
    fi
  done
}

# --- The provisioning profile (ADR-0034) -----------------------------------------------------------
# Rule approvals live in the team's keychain group, an entitlement that only a provisioning profile grants.
# macOS checks the embedded profile at every launch: once it expires, the app no longer starts
# (https://developer.apple.com/support/developer-id/). Developer ID profiles last 18 years.
# The archive is signed with a development profile ("Mac Team Provisioning Profile: *", only the Macs in
# ProvisionedDevices); the export must replace it with the Developer ID one ("Mac Team Direct Provisioning
# Profile: app.dexterity", ProvisionsAllDevices true), or the app starts only on the Macs of the team.
APP_ID_SUFFIX="app.dexterity"
KEYCHAIN_GROUP_SUFFIX="app.dexterity"
PROFILE_WARN_DAYS=60

# Prints the plist inside a provisioning profile (a CMS-signed file).
#   profile
profile_plist() {
  security cms -D -i "$1" 2>/dev/null || { echo "error: cannot read the provisioning profile $1" >&2; return 1; }
}

# A value of a plist at a PlistBuddy key path (e.g. ":Entitlements:keychain-access-groups"). PlistBuddy
# behaves the same on every macOS; plutil's JSON output does not. Fails if the key does not exist.
#   plist keypath
plist_value() {
  /usr/libexec/PlistBuddy -c "Print $2" "$1" 2>/dev/null
}

# Does a plist hold exactly this string at this key path, as the value or as an item of the array there?
# Pure bash on PlistBuddy's listing: no `grep -q` behind a pipe, which `pipefail` can fail with SIGPIPE.
#   plist keypath value
plist_array_has() {
  local listing line
  listing="$(plist_value "$1" "$2")" || return 1
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ "$line" == "$3" ]] && return 0
  done <<<"$listing"
  return 1
}

# Checks a decoded profile: our team, Developer ID for all devices (not a development profile), an app
# id that covers ours, a keychain group that covers ours, and not expired. Warns when it expires within
# PROFILE_WARN_DAYS. Prints the expiry date.
#   profile_plist_file team now_epoch_seconds
check_profile_plist() {
  local plist="$1" team="$2" now="$3" group expires expires_at days
  group="$team.$KEYCHAIN_GROUP_SUFFIX"
  [[ -n "$team" ]] || { echo "error: no team id" >&2; return 1; }
  [[ -f "$plist" ]] || { echo "error: no profile plist $plist" >&2; return 1; }
  plist_array_has "$plist" :TeamIdentifier "$team" \
    || { echo "error: the provisioning profile is not of team $team" >&2; return 1; }
  if [[ "$(plist_value "$plist" :ProvisionsAllDevices || true)" != "true" ]] \
     || plist_value "$plist" :ProvisionedDevices >/dev/null; then
    echo "error: the provisioning profile is not a Developer ID profile for all Macs (a development profile?)" >&2
    return 1
  fi
  if ! plist_array_has "$plist" :Entitlements:com.apple.application-identifier "$team.$APP_ID_SUFFIX" \
     && ! plist_array_has "$plist" :Entitlements:com.apple.application-identifier "$team.*"; then
    echo "error: the provisioning profile is for another app, not $team.$APP_ID_SUFFIX" >&2
    return 1
  fi
  if ! plist_array_has "$plist" :Entitlements:keychain-access-groups "$group" \
     && ! plist_array_has "$plist" :Entitlements:keychain-access-groups "$team.*"; then
    echo "error: the provisioning profile does not grant the keychain group $group" >&2
    return 1
  fi
  # The <date> text itself (always UTC, ISO 8601), the same on every macOS. `security cms` prints XML.
  expires="$(xmllint --xpath "string(/plist/dict/key[.='ExpirationDate']/following-sibling::*[1][self::date])" "$plist" 2>/dev/null)" || true
  [[ -n "$expires" ]] || { echo "error: the provisioning profile has no expiry date" >&2; return 1; }
  expires_at="$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$expires" +%s 2>/dev/null)" \
    || { echo "error: cannot read the profile's expiry date '$expires'" >&2; return 1; }
  if (( expires_at <= now )); then
    echo "error: the provisioning profile expired on $expires; the app would not launch" >&2
    return 1
  fi
  days=$(( (expires_at - now) / 86400 ))
  if (( days < PROFILE_WARN_DAYS )); then
    echo "warning: the provisioning profile expires on $expires, in $days days. After that date installed copies" \
      "no longer launch: release a build with a new profile before then (Xcode makes one on export)." >&2
  fi
  echo "$expires"
}

# The exported app must embed a Developer ID profile that grants our keychain group and is not expired,
# and be signed with that group (ADR-0034). Its temp files live outside the app and are removed on every path.
#   app team [now_epoch_seconds]
verify_app_profile() {
  local app="${1%/}" team="$2" now="${3:-$(date +%s)}" profile tmp status=0
  profile="$app/Contents/embedded.provisionprofile"
  [[ -f "$profile" ]] || { echo "error: $app embeds no provisioning profile" >&2; return 1; }
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/dexterity-profile.XXXXXX")" || { echo "error: cannot make a temp folder" >&2; return 1; }
  if ! profile_plist "$profile" >"$tmp/profile.plist"; then
    status=1
  elif ! check_profile_plist "$tmp/profile.plist" "$team" "$now" >/dev/null; then
    status=1
  elif ! codesign -d --entitlements - --xml "$app" >"$tmp/entitlements.plist" 2>/dev/null; then
    echo "error: cannot read the entitlements of $app" >&2
    status=1
  elif ! plist_array_has "$tmp/entitlements.plist" :keychain-access-groups "$team.$KEYCHAIN_GROUP_SUFFIX"; then
    echo "error: $app is not signed with the keychain group $team.$KEYCHAIN_GROUP_SUFFIX" >&2
    status=1
  fi
  rm -rf "$tmp"
  return "$status"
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
  while IFS= read -r version; do
    [[ -n "$version" ]] || continue
    if [[ ! "$version" =~ ^[0-9]+$ ]]; then
      echo "error: the appcast has a non-numeric version '$version'" >&2
      return 1
    fi
    if (( 10#$version >= 10#$build )); then
      echo "error: the appcast already has version $version; build $build would never be offered" >&2
      return 1
    fi
  done < <(appcast_versions "$appcast")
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

# Where GitHub serves a release asset.
release_download_url() {
  echo "https://github.com/$REPO/releases/download/$1/$2"
}

# Sets KEY_ARGS for Sparkle's tools from a key source: keychain:<account> (releases) or
# file:<path> (scripts/tests/appcast_smoke_test.sh, with a throwaway key; never touches the Keychain).
set_key_args() {
  case "$1" in
    keychain:?*) KEY_ARGS=(--account "${1#keychain:}") ;;
    file:?*) KEY_ARGS=(--ed-key-file "${1#file:}") ;;
    *) echo "error: unknown key source '$1'" >&2; return 1 ;;
  esac
}

# Builds the next appcast in an empty staging folder from the current one, checks it, and verifies the
# feed signature. Nothing is published.
#   sparkle_bin current_appcast(may not exist) stage zip tag channel build key_source
prepare_appcast() {
  local bin="$1" current="$2" stage="$3" zip="$4" tag="$5" channel="$6" build="$7" key="$8"
  local zip_name url
  zip_name="$(basename "$zip")"
  url="$(release_download_url "$tag" "$zip_name")"
  set_key_args "$key" || return 1
  rm -rf "$stage" && mkdir -p "$stage" || return 1
  # A folder or a link where the feed belongs would otherwise count as "no feed yet" and start a new one.
  if [[ -L "$current" || ( -e "$current" && ! -f "$current" ) ]]; then
    echo "error: $current is not a regular file" >&2
    return 1
  fi
  if [[ -f "$current" ]]; then
    # The published feed must carry our own signature. generate_appcast signs the whole new feed, items it
    # keeps included, so an item someone changed on gh-pages (a beta moved to stable, another file) would
    # otherwise come out signed with our key.
    "$bin/sign_update" "${KEY_ARGS[@]}" --verify "$current" >&2 \
      || { echo "error: the published appcast does not verify with our key: it was changed outside release.sh" >&2; return 1; }
    # Without the current feed the new one would lose every older item.
    cp "$current" "$stage/$APPCAST_NAME" || return 1
  fi
  check_build_is_newest "$stage/$APPCAST_NAME" "$build" || return 1
  cp "$zip" "$stage/$zip_name" || return 1
  local channel_args=()
  [[ "$channel" == "$BETA_CHANNEL" ]] && channel_args=(--channel "$BETA_CHANNEL")
  # --maximum-versions 0 keeps every item (the default would prune per channel); no deltas.
  # (bash 3.2 on macOS: an empty array needs this form under `set -u`)
  "$bin/generate_appcast" "${KEY_ARGS[@]}" \
    --download-url-prefix "$(dirname "$url")/" \
    --link "https://github.com/$REPO" \
    --maximum-versions 0 --maximum-deltas 0 \
    ${channel_args[@]+"${channel_args[@]}"} \
    -o "$stage/$APPCAST_NAME" "$stage" >&2 || { echo "error: generate_appcast failed" >&2; return 1; }
  check_appcast_item "$stage/$APPCAST_NAME" "$build" "$channel" "$url" "$(stat -f%z "$zip")" || return 1
  "$bin/sign_update" "${KEY_ARGS[@]}" --verify "$stage/$APPCAST_NAME" >&2 \
    || { echo "error: the appcast signature does not verify" >&2; return 1; }
}

# The release tags on origin other than $1, one per line. Fails if origin cannot be asked.
released_tags_other_than() {
  local refs
  refs="$(git ls-remote --tags --refs origin 'refs/tags/v*')" || return 1
  awk '{ sub("^refs/tags/", "", $2); print $2 }' <<<"$refs" | grep -vxF "$1" || true
}

# The published feed may be missing only before the very first release: decided from the tags on origin,
# not from a flag. A feed deleted from gh-pages later would otherwise be replaced by a new one holding only
# this release, and every older item would be gone.
#   appcast tag-of-this-release
check_feed_present() {
  local appcast="$1" tag="$2" others
  [[ -e "$appcast" || -L "$appcast" ]] && return 0
  others="$(released_tags_other_than "$tag")" || { echo "error: cannot list the release tags on origin" >&2; return 1; }
  if [[ -n "$others" ]]; then
    echo "error: $APPCAST_NAME is missing on $PAGES_BRANCH, but releases exist (${others//$'\n'/ }). Restore it from the $PAGES_BRANCH history; a new feed would drop them." >&2
    return 1
  fi
}

# Makes the gh-pages clone match GitHub again.
refresh_pages() {
  local pages="$1"
  git -C "$pages" fetch --quiet --depth 1 origin "$PAGES_BRANCH" && git -C "$pages" reset --quiet --hard FETCH_HEAD
}

# Fetches gh-pages, regenerates and checks the appcast, and pushes it in one commit. If the push is
# rejected because gh-pages moved, it starts over (up to 3 times). Safe to run again after a failure, with
# the release lock (recovery_command prints it):
#   (cd <repo> && bash -c 'source scripts/release.sh && take_release_lock appcast-recovery && publish_appcast ...')
#   sparkle_bin pages stage zip tag channel build key_source
publish_appcast() {
  local bin="$1" pages="$2" stage="$3" zip="$4" tag="$5" channel="$6" build="$7" key="$8" attempt
  for attempt in 1 2 3; do
    refresh_pages "$pages" || { echo "error: cannot fetch $PAGES_BRANCH" >&2; return 1; }
    check_feed_present "$pages/$APPCAST_NAME" "$tag" || return 1
    prepare_appcast "$bin" "$pages/$APPCAST_NAME" "$stage" "$zip" "$tag" "$channel" "$build" "$key" || return 1
    # `set -e` is off in here (callers use `||`): without this check a failed commit would push nothing
    # and still look like a published appcast.
    cp "$stage/$APPCAST_NAME" "$pages/$APPCAST_NAME" \
      && touch "$pages/.nojekyll" \
      && git -C "$pages" add "$APPCAST_NAME" .nojekyll \
      && git -C "$pages" commit --quiet -m "Appcast: $tag ($channel)" \
      || { echo "error: cannot commit the appcast in $pages" >&2; return 1; }
    if git -C "$pages" push --quiet origin "HEAD:$PAGES_BRANCH"; then
      return 0
    fi
    echo "warning: pushing the appcast failed (attempt $attempt); fetching $PAGES_BRANCH again" >&2
    sleep 5
  done
  return 1
}

# Waits until a URL serves its first byte after redirects (GitHub release assets take a moment).
wait_for_url() {
  local url="$1" tries="${2:-30}" i=0
  while (( i < tries )); do
    curl -fsSL --max-time 30 -r 0-0 -o /dev/null "$url" 2>/dev/null && return 0
    i=$((i + 1))
    sleep 5
  done
  return 1
}

# Whether a tag exists on origin: prints new, exists or unknown (origin could not be asked).
#   tag [repository folder]
tag_state() {
  local refs
  refs="$(git -C "${2:-.}" ls-remote --tags --refs origin "refs/tags/$1" 2>/dev/null)" || { echo unknown; return 0; }
  if [[ -z "$refs" ]]; then echo new; else echo exists; fi
}

# Prints the command that publishes the appcast of a release whose zip is already on GitHub. It takes the
# release lock too: a release started meanwhile in this checkout would delete the zip and the stage under it.
#   checkout_folder publish_appcast-arguments...
recovery_command() {
  local dir="$1"
  shift
  printf 'cd %q && bash -c %q' "$dir" \
    "source scripts/release.sh && take_release_lock appcast-recovery && publish_appcast $(printf '%q ' "$@")"
}

# --- One release at a time (#44) ------------------------------------------------------------------
# Two runs at once deleted each other's build/release. The lock is a folder: mkdir is atomic, so of two
# processes exactly one creates it (macOS has no flock(1)). It lives in the repository's common git folder
# (.git of the main checkout, also for worktrees): untracked files there do not make the checkout dirty, and
# worktrees share the tags, the build numbers and the appcast, so two of them must not release at once either.
# Its owner file says who holds it. It is written before the folder is made and linked in with ln, which
# never replaces an existing file: a taker that was paused cannot overwrite a newer owner.
RELEASE_LOCK_NAME="dexterity-release.lock"
# Taking or taking over a lock takes milliseconds. A lock folder without an owner file, or a takeover claim,
# older than this was left by a process that died in between.
RELEASE_LOCK_ABANDONED_SECONDS=60
# Seconds between attempts while a lock is being taken or taken over (5 attempts).
RELEASE_LOCK_RETRY_SECONDS=1
RELEASE_LOCK=""
RELEASE_LOCK_TOKEN=""
RELEASE_LOCK_CLAIM=""
RELEASE_LOCK_TRAPS=0
RELEASE_LOCK_SIGNAL=""
RELEASE_LOCK_NEW=""

release_lock_path() {
  local common
  common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" \
    || { echo "error: $PWD is not a git checkout" >&2; return 1; }
  echo "$common/$RELEASE_LOCK_NAME"
}

# When a process started, as ps prints it; empty if there is no such process. With the PID it tells a
# process apart from a later one that got the same PID. Locale and time zone are pinned: two shells with
# different LANG or TZ must print the same text for the same process.
process_start() {
  LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' || true
}

# A field of an owner file's text.
#   owner-text field
owner_field() {
  sed -n "s/^$2=//p" <<<"$1" | head -1 || true
}

#   lock field
release_lock_field() {
  owner_field "$(cat "$1/owner" 2>/dev/null || true)" "$2"
}

# Is the path older than RELEASE_LOCK_ABANDONED_SECONDS? A path that is gone is not.
abandoned() {
  local mtime
  mtime="$(stat -f %m "$1" 2>/dev/null)" || return 1
  (( $(date +%s) - mtime > RELEASE_LOCK_ABANDONED_SECONDS ))
}

# Is the lock left over? Yes if its owner is gone, if its PID now belongs to a process that started at
# another time (reused), or if it has had no owner file for a minute. A lock that is gone is not stale.
release_lock_is_stale() {
  local lock="$1" pid start now
  if [[ ! -f "$lock/owner" ]]; then
    abandoned "$lock"
    return
  fi
  pid="$(release_lock_field "$lock" pid)"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 0
  start="$(release_lock_field "$lock" start)"
  now="$(process_start "$pid")"
  [[ -z "$now" ]] && return 0
  [[ -n "$start" && "$now" != "$start" ]]
}

# Removes a stale lock. Two processes may find the same stale lock: whoever creates the claim folder
# "<lock>.break" checks again that the lock is still the one it saw and still stale, then removes it; the
# other one tries again later. Without this, the second could delete the lock the first had just taken.
# A claim left by a process that died is passed over by claiming "<claim>/break" inside it, so again only
# one process wins. The winner holds the newest claim (a newer one needs it to be a minute old), and every
# older one is abandoned, so it removes them all when done.
#   lock owner-text-as-seen
break_stale_release_lock() {
  local lock="$1" seen="$2" claim="$1.break"
  until mkdir "$claim" 2>/dev/null; do
    abandoned "$claim" || return 1
    claim="$claim/break"
  done
  RELEASE_LOCK_CLAIM="$lock.break"
  if [[ "$(cat "$lock/owner" 2>/dev/null || true)" == "$seen" ]] && release_lock_is_stale "$lock"; then
    echo "warning: removing a release lock left by a process that is gone (pid $(owner_field "$seen" pid))" >&2
    rm -rf "$lock"
  fi
  rm -rf "$lock.break"
  RELEASE_LOCK_CLAIM=""
}

# While the lock changes hands, Ctrl-C, SIGTERM and SIGHUP wait (only under take_release_lock's traps):
# a signal between mkdir and recording the lock would otherwise leave a lock nobody frees.
defer_signals() {
  (( RELEASE_LOCK_TRAPS )) || return 0
  trap 'RELEASE_LOCK_SIGNAL=129' HUP
  trap 'RELEASE_LOCK_SIGNAL=130' INT
  trap 'RELEASE_LOCK_SIGNAL=143' TERM
}
resume_signals() {
  (( RELEASE_LOCK_TRAPS )) || return 0
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  if [[ -n "$RELEASE_LOCK_SIGNAL" ]]; then exit "$RELEASE_LOCK_SIGNAL"; fi
}

# Takes the lock or says who holds it. Never waits for a live owner.
#   lock what-is-running
acquire_release_lock() {
  local lock="$1" what="${2:-}" attempt seen token new="$1.owner.$$"
  token="$$.$RANDOM$RANDOM.$(date +%s)"
  { echo "token=$token"
    echo "pid=$$"
    echo "start=$(process_start $$)"
    echo "since=$(date '+%Y-%m-%d %H:%M:%S %z')"
    echo "dir=$PWD"
    echo "command=release.sh $what"
  } >"$new" || { echo "error: cannot write $new" >&2; return 1; }
  for attempt in 1 2 3 4 5; do
    defer_signals
    if mkdir "$lock" 2>/dev/null; then
      if ln "$new" "$lock/owner" 2>/dev/null; then
        RELEASE_LOCK="$lock"
        RELEASE_LOCK_TOKEN="$token"
        rm -f "$new"
        resume_signals
        return 0
      fi
      rmdir "$lock" 2>/dev/null || true  # never a folder someone else filled meanwhile
      rm -f "$new"
      resume_signals
      echo "error: cannot take the release lock $lock" >&2
      return 1
    fi
    seen="$(cat "$lock/owner" 2>/dev/null || true)"
    if release_lock_is_stale "$lock"; then
      break_stale_release_lock "$lock" "$seen" || { resume_signals; sleep "$RELEASE_LOCK_RETRY_SECONDS"; }
      resume_signals
      continue
    fi
    resume_signals
    [[ -d "$lock" ]] || continue
    if [[ -z "$seen" ]]; then
      sleep "$RELEASE_LOCK_RETRY_SECONDS"  # being taken right now; its owner file follows at once
      continue
    fi
    rm -f "$new"
    echo "error: another release is running: pid $(owner_field "$seen" pid) since $(owner_field "$seen" since)," \
      "$(owner_field "$seen" command) in $(owner_field "$seen" dir). Wait for it to finish (lock: $lock)." >&2
    return 1
  done
  rm -f "$new"
  echo "error: cannot take the release lock $lock. If no release.sh is running, remove it: rm -rf '$lock' '$lock.break'" >&2
  return 1
}

# Frees the lock if this process holds it; a lock someone else holds is left alone.
release_release_lock() {
  if [[ -n "$RELEASE_LOCK_CLAIM" ]]; then
    rm -rf "$RELEASE_LOCK_CLAIM"
    RELEASE_LOCK_CLAIM=""
  fi
  if [[ -n "$RELEASE_LOCK" && "$(release_lock_field "$RELEASE_LOCK" token)" == "$RELEASE_LOCK_TOKEN" ]]; then
    rm -rf "$RELEASE_LOCK"
  fi
  RELEASE_LOCK=""
  RELEASE_LOCK_TOKEN=""
}

# The EXIT trap: frees the lock and keeps the exit status (under `set -e` a failing command in a trap
# would replace it). A second Ctrl-C must not cut the cleanup short.
release_lock_on_exit() {
  local status=$?
  trap '' HUP INT TERM
  release_release_lock || true
  rm -f "${RELEASE_LOCK_NEW:-}" 2>/dev/null || true
  exit "$status"
}

# Takes this repository's release lock for the rest of the shell. It goes away on exit, on failure, and on
# Ctrl-C, SIGTERM or a closed terminal.
#   what-is-running
take_release_lock() {
  local lock
  lock="$(release_lock_path)" || return 1
  RELEASE_LOCK_TRAPS=1
  RELEASE_LOCK_NEW="$lock.owner.$$"
  trap release_lock_on_exit EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  acquire_release_lock "$lock" "$*"
}

main() {
  cd "$(dirname "$0")/.."

  parse_args "$@" || { usage; exit 2; }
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
  valid_version "$VERSION" || die "MARKETING_VERSION '$VERSION' in project.yml is not x.y.z"
  BUILD="$(git rev-list --count HEAD)"
  COMMIT="$(git rev-parse HEAD)"
  TAG="v${VERSION}"
  [[ "$CHANNEL" == "beta" ]] && TAG="v${VERSION}-beta.${BUILD}"

  # One release at a time in this repository, worktrees included (#44): before anything is asked, fetched
  # or deleted. Held until the script ends.
  local what="$CHANNEL"
  if (( DRY_RUN )); then what="$CHANNEL --dry-run"; fi
  take_release_lock "$what" || exit 1

  # A dry run publishes nothing, so it does not ask.
  if [[ "$CHANNEL" == "stable" ]] && (( ! DRY_RUN )); then
    confirm_stable "$VERSION" || exit 1
  fi

  # 2. Everything that can fail cheaply fails before the build.
  echo "==> Preflight"
  local tool
  for tool in gh xcodegen xmllint curl ditto; do
    command -v "$tool" >/dev/null || die "$tool not found"
  done
  gh auth status >/dev/null 2>&1 || die "gh is not logged in: gh auth login"
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
    || die "notary profile '$NOTARY_PROFILE' does not work: see the one-time setup at the top of $0"
  git fetch --quiet origin
  check_release_source || exit 1
  case "$(tag_state "$TAG")" in
    new) ;;
    exists) die "tag $TAG already exists" ;;
    *) die "cannot ask origin whether tag $TAG exists" ;;
  esac
  git ls-remote --exit-code --heads origin "$PAGES_BRANCH" >/dev/null \
    || die "branch $PAGES_BRANCH does not exist: do the one-time GitHub Pages setup at the top of $0"

  local BUILD_DIR="build/release"
  local PACKAGES="$BUILD_DIR/SourcePackages"
  local PAGES_DIR="$BUILD_DIR/pages"
  local STAGE="$BUILD_DIR/appcast"
  local KEY_SOURCE="keychain:$SPARKLE_ACCOUNT"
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
  check_feed_present "$PAGES_DIR/$APPCAST_NAME" "$TAG" || exit 1
  check_build_is_newest "$PAGES_DIR/$APPCAST_NAME" "$BUILD" || exit 1

  # 3. Build.
  ./scripts/check.sh

  echo "==> Archive"
  xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -configuration Release \
    -archivePath "$BUILD_DIR/Dexterity.xcarchive" -clonedSourcePackagesDirPath "$PACKAGES" \
    CURRENT_PROJECT_VERSION="$BUILD" DEVELOPMENT_TEAM="$DEXTERITY_TEAM_ID" DEXTERITY_BUILD_CHANNEL="$CHANNEL" \
    -allowProvisioningUpdates archive -quiet

  echo "==> Export with Developer ID"
  # -allowProvisioningUpdates lets Xcode sign with the cloud-managed certificate: no local private key (ADR-0028).
  xcodebuild -exportArchive -archivePath "$BUILD_DIR/Dexterity.xcarchive" \
    -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$BUILD_DIR/export" \
    -allowProvisioningUpdates -quiet \
    || die "the Developer ID export failed: is Xcode signed in to team $DEXTERITY_TEAM_ID (Settings → Apple Accounts)?"

  local APP="$BUILD_DIR/export/Dexterity.app"
  local ZIP_NAME="Dexterity-${TAG}.zip"
  local ZIP="$BUILD_DIR/$ZIP_NAME"
  local DOWNLOAD_URL
  DOWNLOAD_URL="$(release_download_url "$TAG" "$ZIP_NAME")"

  echo "==> Verify signatures and Info.plist"
  verify_app_signatures "$APP" "$DEXTERITY_TEAM_ID" || exit 1
  verify_app_profile "$APP" "$DEXTERITY_TEAM_ID" || exit 1
  local plist="$APP/Contents/Info.plist"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$plist")" == "$PUBLIC_KEY" ]] || die "SUPublicEDKey in the app is wrong"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :DexterityBuildChannel' "$plist")" == "$CHANNEL" ]] || die "DexterityBuildChannel in the app is wrong"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")" == "$BUILD" ]] || die "CFBundleVersion in the app is wrong"

  if (( DRY_RUN )); then
    echo "==> Dry run: $TAG ($CHANNEL) built and checked in $APP. Stopped before notarization, update signing and publishing."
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

  # 5. Sign the update and build the appcast from a fresh gh-pages. Nothing is public yet.
  echo "==> Sign the update and prepare the appcast"
  refresh_pages "$PAGES_DIR" || die "cannot fetch $PAGES_BRANCH"
  prepare_appcast "$SPARKLE_BIN" "$PAGES_DIR/$APPCAST_NAME" "$STAGE" "$ZIP" "$TAG" "$CHANNEL" "$BUILD" "$KEY_SOURCE" \
    || die "the appcast could not be prepared; nothing was published"

  # 6. The release asset goes up first.
  echo "==> Publish on GitHub"
  local PRERELEASE=()
  [[ "$CHANNEL" == "beta" ]] && PRERELEASE=(--prerelease)
  # Checked again: the build took a while, and `gh release create` would attach this zip to a tag someone
  # else made meanwhile.
  case "$(tag_state "$TAG")" in
    new) ;;
    exists) die "tag $TAG was created while this release was running; nothing was published and the appcast is unchanged" ;;
    *) die "cannot ask origin whether tag $TAG exists; nothing was published and the appcast is unchanged" ;;
  esac
  gh release create "$TAG" "$ZIP" ${PRERELEASE[@]+"${PRERELEASE[@]}"} --target "$COMMIT" \
    --title "Dexterity $TAG" --generate-notes
  local recover
  recover="$(recovery_command "$PWD" "$SPARKLE_BIN" "$PAGES_DIR" "$STAGE" "$ZIP" "$TAG" "$CHANNEL" "$BUILD" "$KEY_SOURCE")"
  wait_for_url "$DOWNLOAD_URL" \
    || die "release $TAG exists but $DOWNLOAD_URL is not downloadable; the appcast was NOT changed. When the file downloads, run: $recover"

  # 7. Then the appcast, from a fresh gh-pages, in one commit.
  echo "==> Publish the appcast"
  publish_appcast "$SPARKLE_BIN" "$PAGES_DIR" "$STAGE" "$ZIP" "$TAG" "$CHANNEL" "$BUILD" "$KEY_SOURCE" \
    || die "release $TAG exists but the appcast was NOT published (the live appcast is unchanged). Fix the error above, then run: $recover"

  # TODO (ADR-0014): update the Homebrew cask for stable releases.

  echo "==> Released $TAG ($CHANNEL). GitHub Pages serves the new appcast at $FEED_URL within a few minutes."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
