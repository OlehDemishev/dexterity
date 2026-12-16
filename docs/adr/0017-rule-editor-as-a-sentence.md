# 0017. Rule editor as a sentence

Status: Accepted, 2026-12-16

## Context

BetterTouchTool's four-column UI overwhelms new users.

## Decision

Each rule reads "When <trigger> in <apps> do <actions>"; each part is a button with search; triggers can be recorded; conflicts with system gestures are shown; "Show JSON" for power users. Natural-language rule creation happens outside the app, via MCP.

## Consequences

No API keys or servers in the app.
