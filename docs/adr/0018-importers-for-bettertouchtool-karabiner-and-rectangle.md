# 0018. Importers for BetterTouchTool, Karabiner and Rectangle

Status: Accepted, 2026-12-16

## Context

Years of settings keep people from switching.

## Decision

An import module reads BTT presets, Karabiner simple/complex modifications and Rectangle shortcuts. It reports what could not be imported; unsupported rules are kept disabled. Tested against real files.

## Consequences

The import report doubles as a list of missing features.
