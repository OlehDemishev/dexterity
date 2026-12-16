# 0024. Betas ship automatically; stable needs a person

Status: Accepted, 2026-12-16

## Context

Automatic merges must not reach regular users unseen.

## Decision

Beta releases are built and published by agents (scripts/release.sh beta). Stable releases are published only by the owner (scripts/release.sh stable asks to type the version).

## Consequences

One human checkpoint per stable release.
