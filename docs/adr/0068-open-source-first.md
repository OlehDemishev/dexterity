# 0068. Open source first

Status: Accepted, 2026-12-30 (CLAUDE.md rule 11). Supersedes [0019](0019-reuse-of-vorssaint-code.md).

## Context

ADR-0019 allowed adapted code only from Vorssaint. Ordered by Oleh by voice in the orchestrator session of `~/Projects`, 2026-12-30:
«Dexterity — это открытая утилита. Мы берём и соединяем все остальные открытые утилиты. Ты сидишь и пишешь код, отдельно пишешь.
Если они открыты, ты можешь его использовать.»

## Decision

- Existing open source code is taken first; Dexterity's own is written only where none fits. A pull request says in one line what was
  taken and what was written, and why.
- Only a licence that goes into GPL-3.0, read in the source's own repository. The commit is pinned, copyright headers are kept, the
  file's header names source, licence and commit; `THIRD-PARTY-NOTICES.md` and the README credit it. Its tests come along. None of
  its build or install scripts is run.
- Dexterity's core stays its own: foreign code comes as modules on its input engine, commands and settings. No second event tap,
  shortcut engine or settings store.

## Consequences

Taken files stay recognisable, so upstream fixes can be compared; two code styles may sit side by side.
