# 0014. Updates: Sparkle with stable and beta channels, plus Homebrew cask

Status: Accepted, 2026-12-16

## Context

Betas every few weeks are useless if updating is a chore.

## Decision

Sparkle 2 with EdDSA-signed updates; appcasts on GitHub Pages; two channels (stable, beta). A Homebrew cask as an extra install path. The private EdDSA key lives only on the Mac Mini.

## Consequences

Release script must sign updates and publish appcasts (see scripts/release.sh TODO).
