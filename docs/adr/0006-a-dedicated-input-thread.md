# 0006. A dedicated input thread

Status: Accepted, 2026-12-16

## Context

An event tap must answer at once; if its thread is busy macOS disables it and typing lags. The main thread is shared with SwiftUI.

## Decision

Event taps and touch processing run on InputThread with its own run loop. The rule index is an immutable RuleIndex swapped atomically (Atomic). Actions run on a serial actions queue; AppKit work hops to the main thread.

## Consequences

UI hiccups never reach typing. Code on the input thread must not block and must only read snapshots. Strict Swift 6 concurrency can be enabled for UI and modules later; the hot path stays explicit.
