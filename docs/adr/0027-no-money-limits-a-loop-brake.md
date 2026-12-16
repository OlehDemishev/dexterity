# 0027. No money limits, a loop brake

Status: Accepted, 2026-12-16

## Context

Agents use subscriptions locally, so the limit is plan usage, not an API bill.

## Decision

No spending cap. Each issue gets at most 3 implementation attempts; after that it is labelled needs-human and waits.

## Consequences

Runaway loops cannot burn the plan's usage.
