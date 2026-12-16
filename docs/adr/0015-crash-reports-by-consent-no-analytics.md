# 0015. Crash reports by consent, no analytics

Status: Accepted, 2026-12-16

## Context

An app that sees the keyboard must be private; without crash reports bugs stay invisible.

## Decision

On a crash a local report is kept. Next launch shows exactly what would be sent and asks. Sending opens a prefilled GitHub issue. No usage analytics, no server. Unmatched key presses are never stored or logged anywhere.

## Consequences

Users trust what they can read. We rely on issues and discussions for product insight.
