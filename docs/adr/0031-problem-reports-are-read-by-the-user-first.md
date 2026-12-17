# 0031. Problem reports are read by the user first

Status: Proposed, 2026-12-17

## Context

ADR-0016 lets MCP read freely and HTTP do anything up to `modify`. A problem report (#10) is a read,
but over MCP it would leave the Mac for an AI service, and over HTTP any local process could read it
or hide a crash before the user saw it. ADR-0015 promises that nothing is sent before the user has seen it.

## Decision

`getProblemReport` (read) and `markCrashReportShown` (modify) are denied on `http` and `url`, and need
the user's confirmation on `mcp`, although other reads are free there. `ui` and `cli` are allowed.
The rule lives in `Transport.decision(for:)` (`Command.isProblemReport`) and is unit-tested.

## Consequences

A narrow exception to ADR-0016's "mcp may read freely". New commands that return report data must join
`isProblemReport`.
