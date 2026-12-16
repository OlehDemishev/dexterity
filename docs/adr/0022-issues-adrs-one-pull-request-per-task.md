# 0022. Issues, ADRs, one pull request per task

Status: Accepted, 2026-12-16

## Context

Agents start every session without memory.

## Decision

Work is tracked as GitHub issues with acceptance criteria; CLAUDE.md holds architecture and rules; docs/adr holds decisions; every issue gets a branch and a pull request.

## Consequences

Context survives between sessions and contributors.
