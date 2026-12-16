# 0025. Agent roles

Status: Accepted, 2026-12-16

## Context

Two different models catch different mistakes.

## Decision

Claude Fable orchestrates: plans, splits into issues, assigns, reviews and decides merges. Claude Opus writes code. Gemini cross-reviews every Opus pull request before Fable's final review, and does reading-heavy work (BTT format, Vorssaint code, docs). Hard tasks (arbitration, input thread, BTT import) are solved independently by both and Fable picks. Before each stable release both review the full diff independently and Fable merges the findings into the release report. If Fable declines work on input interception, Opus does it and Fable reviews.

## Consequences

See docs/agents/ORCHESTRATOR.md.
