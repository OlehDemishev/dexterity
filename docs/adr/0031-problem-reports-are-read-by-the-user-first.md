# 0031. Problem reports are read by the user first

Status: Accepted, 2026-12-17

## Context

ADR-0016 lets MCP read freely and HTTP do anything up to `modify`. A problem report (#10) is a read,
but over MCP it would leave the Mac for an AI service, and over HTTP any local process could read it
or hide a crash before the user saw it. ADR-0015 promises that nothing is sent before the user has seen it.

## Decision

`getProblemReport` (read) and `markCrashReportShown` (modify) are denied on `http` and `url`, and need
the user's confirmation on `mcp`, although other reads are free there. `ui` and `cli` are allowed.
The rule lives in `Transport.decision(for:)` (`Command.isProblemReport`) and is unit-tested.

What a confirmed `getProblemReport` returns, and so what may leave the Mac over MCP, is exactly:
the report's fields (Dexterity version and build, macOS version, Mac model and architecture, the
modules that are on; for a crash the exception, termination and the stacks' image and symbol names),
the crash's time (`CrashDetails.date`, which `markCrashReportShown` takes back), and the newest touch
recording's file name, never its folder. The confirmation text lists this. Every string has passed
`ReportScrubber`; a test encodes the whole result as JSON and finds no private data in it.

`markCrashReportShown(crashDate:)` accepts any date but never moves the mark past "now", so a wrong
or hostile date cannot hide future crashes.

## Consequences

A narrow exception to ADR-0016's "mcp may read freely". New commands that return report data must join
`isProblemReport`, and anything added to the result must be listed here and in the confirmation text.
