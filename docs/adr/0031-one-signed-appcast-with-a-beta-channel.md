# 0031. One signed appcast with a beta channel

Status: Proposed, 2026-12-17

## Context

ADR-0014 asks for stable and beta channels with appcasts on GitHub Pages. A beta must never reach a stable user; a beta tester should also get a newer stable release; switching from beta to stable must not install an older version. Until the first stable release only betas exist. Whoever can change the web page must not be able to move a beta into the stable channel or point users to another file.

## Decision

Refines ADR-0014. One appcast (`appcast.xml` on the `gh-pages` branch) holds both channels. Stable items have no channel, beta items carry `<sparkle:channel>beta</sparkle:channel>`; the app allows the `beta` channel only when the user is on Beta. Version comparison uses `CFBundleVersion` = commit count, so every new item must be above all published ones; `scripts/release.sh` checks this and checks the new item's channel, URL, size and signature before anything is published. The release asset is uploaded first, the appcast is pushed afterwards in one commit.

The appcast is signed too (`SURequireSignedFeed`, `SURequireFeedBundleIdentifier`, `SUVerifyUpdateBeforeExtraction`); no installer packages, no system profile, no JavaScript in release notes. The EdDSA public key has one home, `SPARKLE_PUBLIC_ED_KEY` in project.yml; while it is empty the updater does not start and release.sh refuses to run. Debug builds never check for updates.

The default channel is the one the installed build was released on (`DexterityBuildChannel` in Info.plist, set by release.sh) and is remembered on first launch, so beta testers stay on Beta after updating to a stable build. The choice is a UI-only preference in UserDefaults, next to Sparkle's own settings; it is not a Command, so no transport (url, http, mcp) can change channels or start an update. Automatic checks follow Sparkle's consent question on the second launch and can be changed in Settings. A background check does not steal focus: the menu shows "Update available" (gentle reminders).

## Consequences

One file to publish and one signature to verify; channels cannot drift apart. Sparkle does not downgrade, so a tester who switches to Stable keeps the beta until a newer stable release. Releases must be made from commits whose commit count only grows (main). Losing the private key means users have to download the next version by hand: with `SUVerifyUpdateBeforeExtraction` a key change only works through a Developer ID-signed disk image.
