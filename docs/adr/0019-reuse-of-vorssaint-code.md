# 0019. Reuse of Vorssaint code

Status: Superseded by [0068](0068-open-source-first.md)

## Context

Some Vorssaint parts (per-app audio via process taps, SMC sensors and fans, Dock previews) are expensive to reinvent.

## Decision

Our own core, engine, module protocol and UI. Only those hard parts are adapted from Vorssaint into our module protocol, keeping their copyright header and a link to the source, and credited in the README.

## Consequences

One code style throughout; upstream fixes are ported by hand.
