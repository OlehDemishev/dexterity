# 0007. Touch recording and replay

Status: Accepted, 2026-12-16

## Context

Gesture thresholds cannot be guessed; every tweak can break another gesture; real fingers land unevenly and jitter.

## Decision

The app records touch sessions to JSON Lines (.dexterity-touches.jsonl) with an expected trigger in the header. Recordings live in Kit/Tests/DexterityCoreTests/Fixtures/touches and every test run replays them all.

## Consequences

Thresholds are tuned without touching a trackpad. Users can attach recordings to bug reports.
