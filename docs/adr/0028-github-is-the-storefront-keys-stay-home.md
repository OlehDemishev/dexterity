# 0028. GitHub is the storefront; keys stay home

Status: Accepted, 2026-12-16

## Context

Distribution needs a public place; secrets in CI can leak through pull requests.

## Decision

GitHub hosts code, issues, pull requests, releases and appcasts. CI runs on free GitHub-hosted runners (build + tests) and holds no secrets. Signing, notarization and Sparkle keys exist only on the Mac Mini. No self-hosted runners on this public repository.

## Consequences

A malicious pull request has nothing to steal in CI.
