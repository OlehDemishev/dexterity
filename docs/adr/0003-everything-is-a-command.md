# 0003. Everything is a command

Status: Accepted, 2026-12-16

## Context

UI, CLI, URL scheme, HTTP and MCP would otherwise each need their own handlers, and features would be forgotten in some of them.

## Decision

Every operation is a case of the Codable `Command` enum with a typed `CommandResult`. Transports only translate their input into commands. Engine.execute(_:from:) is the single door.

## Consequences

A feature added once is available to the UI, scripts and Claude. XPC (0001) becomes one more transport.
