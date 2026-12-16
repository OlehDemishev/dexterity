# 0005. Parallel gesture recognizers with arbitration

Status: Accepted, 2026-12-16

## Context

Tap, hold and swipe start the same way. Classifying on lift makes swipes laggy and continuous gestures impossible.

## Decision

Each gesture kind is a GestureRecognizer with a state machine (possible → recognized / failed). The GestureArbiter runs them in parallel; the first to recognize wins the session; ties go to the lower priority. Only recognizers for triggers that have enabled rules exist.

## Consequences

No rule for a gesture means no waiting for it. Continuous gestures and drawn shapes ($1/$P) are added as more recognizers.
