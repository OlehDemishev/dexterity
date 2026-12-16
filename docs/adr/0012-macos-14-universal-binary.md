# 0012. macOS 14+, universal binary

Status: Accepted, 2026-12-16

## Context

macOS 14 brings MenuBarExtra/SettingsLink and process taps (14.2). Intel is a shrinking audience.

## Decision

Deployment target macOS 14.0. Universal binary (ARCHS_STANDARD). Apple Silicon is tested; Intel is best effort, fixed from community reports.

## Consequences

No workarounds for older APIs.
