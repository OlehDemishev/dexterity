# 0025. Agent roles

Status: Accepted, 2026-12-16; models changed by the owner on 2026-12-18

## Context

Two different models catch different mistakes.

## Decision

The orchestrator plans, splits into issues, assigns, reviews and decides merges. The implementer writes code. Gemini cross-reviews every pull request of the implementer before the orchestrator's final review, and does reading-heavy work (BTT format, Vorssaint code, docs). Hard tasks (arbitration, input thread, BTT import) are solved independently by the implementer and Gemini, and the orchestrator picks. Before each stable release both review the full diff independently and the orchestrator merges the findings into the release report. If the orchestrator declines work on input interception, the implementer does it and the orchestrator reviews.

Models, from 2026-12-18 (the owner's decision): the orchestrator is **Claude Opus at high effort**, the implementer is **Claude Sonnet**. Until then: Claude Fable orchestrated and Claude Opus implemented. A task already given to a model is finished by that model. Gemini is unchanged.

## Consequences

See docs/agents/ORCHESTRATOR.md. The implementer is a smaller model than before and the orchestrator no longer the largest: the cross-review by Gemini, the tests seen failing first and the loop brake (ADR-0027) carry more of the weight, and no step of the loop is dropped to make up for it.
