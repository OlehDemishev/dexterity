# 0020. XcodeGen plus Swift packages

Status: Accepted, 2026-12-16

## Context

Pure SwiftPM cannot handle Sparkle's XPC services, a privileged helper, string catalogs and signing; project.pbxproj is unreadable and conflicts.

## Decision

project.yml describes the app; Dexterity.xcodeproj is generated and not committed. Libraries live in Kit/ as a Swift package so `swift test` stays fast.

## Consequences

Run `xcodegen generate` after pulling.
