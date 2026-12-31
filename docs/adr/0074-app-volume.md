# 0074. A volume and an output for each app

Status: Accepted, 2026-12-31 (CLAUDE.md rule 11)

## Context

Step 6 of the roadmap. macOS 14.2 added process taps: a program can take another app's sound and play it again, which needs
the permission to record system audio. Vorssaint's mixer does this inside a large file of its own app.

## Decision

A module **App volume**, off by default, in System → Sound.

- For each app: a volume from 0 to 100 % and an output device. Nothing louder than the app plays (that needs a limiter).
- A private tap that mutes only while it is read, in a private aggregate device with the output. Both die with the process,
  so a crash or Quit gives every app its sound back.
- A sound is taken only for an app with a setting, only while it plays (let go 10 s after it falls silent). The permission is
  asked by macOS at the first such tap, never before. No sample is kept, stored or sent; no app name is logged.
- Written after Apple's sample and AudioCap (BSD-2-Clause); Vorssaint's code was not taken.

## Consequences

macOS 14.0 and 14.1 say they cannot. Without the permission a tap delivers silence, so the page says how to allow it. An app
that starts playing again after more than 10 s may sound at full volume for a moment. Nothing was tried with real audio.
