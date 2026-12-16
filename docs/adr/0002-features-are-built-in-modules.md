# 0002. Features are built-in modules

Status: Accepted, 2026-12-16

## Context

Dynamic plugins clash with code signing and library validation in an app that sees the keyboard. A monolith cannot switch features off for real.

## Decision

Every feature is a module implementing DexterityModule (id, title, required permissions, start/stop, rulesDidChange, actionHandlers). Modules are compiled in and registered in Engine. A disabled module is not started and holds no hooks.

## Consequences

New features arrive as modules via pull requests. Outside extension is through scripts and MCP, never code loaded into the process.
