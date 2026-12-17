# 0028. GitHub is the storefront; keys stay home

Status: Accepted, 2026-12-16; amended 2026-12-17 (app signing key at Apple)

## Context

Distribution needs a public place; secrets in CI can leak through pull requests.

## Decision

GitHub hosts code, issues, pull requests, releases and appcasts. CI runs on free GitHub-hosted runners (build + tests) and holds no secrets. Signing, notarization and Sparkle keys exist only on the Mac Mini. No self-hosted runners on this public repository.

## Consequences

A malicious pull request has nothing to steal in CI.

## Amendment, 2026-12-17 (approved by Oleh)

The app is signed with the team's cloud-managed Developer ID certificate: Apple keeps its private key, and
`release.sh` signs through the Apple account in Xcode on the Mac Mini (`-allowProvisioningUpdates`). Nothing to back
up or move if the Mac breaks; a release needs a network connection and a signed-in Xcode, and whoever controls that
Apple account can sign, and so can any program on the Mac Mini that uses the signed-in Xcode. The Sparkle private key and the notary password stay only in the Mac Mini's Keychain, releases
still run only there, and CI still holds no secrets and no Apple account.
