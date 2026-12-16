# 0029. Sign everything with the team's certificates

Status: Accepted, 2026-12-16

## Context

Unsigned betas scare users away and lose TCC grants on every update.

## Decision

The owner has an Apple Developer membership. Local builds sign with Apple Development of the same team; releases are exported with Developer ID and notarized from the first beta.

## Consequences

Permissions survive rebuilds and updates.
