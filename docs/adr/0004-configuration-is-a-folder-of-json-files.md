# 0004. Configuration is a folder of JSON files

Status: Accepted, 2026-12-16

## Context

One JSON file becomes thousands of lines and one mistake breaks everything; a database cannot be edited by hand, versioned in git or handed to an AI.

## Decision

~/Library/Application Support/Dexterity/ holds config.json, modules/<id>.json and rules/<profile>.json. Every file has schemaVersion and migrations (ConfigMigrations). The folder is watched and reloaded on outside edits; every write is preceded by a backup; a broken file is moved to backups/ and never overwritten.

## Consequences

Rules are treated like code: readable, diffable, revertible. All writes from the app go through commands.
