# 0023. Automatic merge after review

Status: Accepted, 2026-12-16

## Context

The owner wants agent speed.

## Decision

A pull request is merged automatically when CI is green and Fable's review approves it.

**Exception (2026-12-22, allowed by Oleh):** when GitHub gives CI no runner for a long time (a run that never starts, "not acquired by
Runner"), a pull request may be merged on the full local check instead: `./scripts/check.sh` green on the Mac mini, on the exact
content that main will have, after the review. It is written in the pull request and in STATUS. A CI run that started and failed is
never passed over this way, and CI must have passed on main before the next beta: its Xcode is older and has found what the Mac
mini did not (on the same day: `AppCheck` could not find a framework there).

## Consequences

Mistakes can reach main without a human look; 0024 keeps a human before stable users.
