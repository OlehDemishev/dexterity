# 0023. Automatic merge after review

Status: Accepted, 2026-12-16

## Context

The owner wants agent speed.

## Decision

A pull request is merged automatically when CI is green and Fable's review approves it.

## Consequences

Mistakes can reach main without a human look; 0024 keeps a human before stable users.
