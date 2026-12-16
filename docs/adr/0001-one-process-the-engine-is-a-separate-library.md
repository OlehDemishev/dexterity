# 0001. One process; the engine is a separate library

Status: Accepted, 2026-12-16

## Context

A separate engine process behind XPC is more robust but doubles the work at the start (two binaries, XPC protocol, permissions granted to a background agent).

## Decision

One app process. All engine code lives in the DexterityEngine library with no SwiftUI. The UI reaches the engine only through commands (0003).

## Consequences

Moving the engine into its own process later means turning the command door into an XPC transport, not a rewrite. A UI crash still takes gestures down until then.
