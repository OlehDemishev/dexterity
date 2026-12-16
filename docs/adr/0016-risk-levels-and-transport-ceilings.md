# 0016. Risk levels and transport ceilings

Status: Accepted, 2026-12-16

## Context

Dexterity can run shell and AppleScript. A web page opening a dexterity:// link or a local process calling HTTP must not be able to use that.

## Decision

Each Command has a RiskLevel (read, run, modify, execute). Each Transport has a policy: ui/cli allow all; url may only run rules marked allowExternalRun; http (off by default, localhost + token) never runs code; mcp may read freely and must get the user's confirmation for anything else.

## Consequences

Policy lives in DexterityCore and is unit-tested. New commands must declare their risk.
