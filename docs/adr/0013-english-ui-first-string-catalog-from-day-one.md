# 0013. English UI first, string catalog from day one

Status: Accepted, 2026-12-16

## Context

Translations are cheap only if strings were never hard-coded.

## Decision

English is the source language. Localizable.xcstrings exists from the first commit. 5–6 major languages follow after 1.0, contributed through the catalog.

## Consequences

No code changes are needed to add a language.
