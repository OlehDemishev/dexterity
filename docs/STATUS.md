# Status

<!-- summary:start -->
**Stage:** Step 1 — Foundation: engine under test, first features in review
**Updated:** 2026-12-17

**Now:**
- #8 Launch at login (PR #14): reviewed, waiting for engine tests on top of #3

**Next:**
- #5 Trigger recording (unblocks #6 Rule editor)
- #7 System gesture conflicts, #9 Sparkle, #10 Crash reports
- #2 First run on real hardware, then #4 Touch fixtures

**Needs Oleh:**
- #2: say when to launch the app for the trackpad and keyboard checks (signed build works)
- SSH host `air` for the MacBook Air (community PRs)
<!-- summary:end -->

## 2026-12-17 — Engine tests (branch `issue/3-engine-tests`)

Done: new `DexterityEngineTests` target (53 tests) with fake modules, handlers and permissions; the engine takes
them through `EngineDependencies`. Bugs fixed: http could run code through a saved rule (ADR-0016, now
`Transport.mayRun`); pruning backups of one profile could delete those of another (`work` / `work-old`);
touch recording reported success with no touch module. `DEXTERITY_TEAM_ID` added to the owner's shell, signed
Debug build verified.
Checked: `./scripts/check.sh`, 78 tests, 5 runs in a row; Gemini cross-review + orchestrator review; CI on PR #15.
Left: real modules, permission polling and wake from sleep are only covered by hand (issue #2); two writes of one
file within a millisecond keep only one backup.

## 2026-12-16 — Make it build (branch `fix/make-it-build`)

Done: initialized the local git repository (`main` with the skeleton commit, `.gitignore`); added
`.github/workflows/ci.yml` (macos-15 runner, `./scripts/check.sh`, read-only token, no secrets).
The skeleton needed no compile fixes.
Checked: clean `./scripts/check.sh` (Kit `.build` and generated project removed first): Kit build, 24 XCTest
tests green, `xcodegen generate`, unsigned app build — all green locally (Xcode 27.2, Swift 6.4.2). No compiler
warnings. CI not run yet: no GitHub repository.
Also: created the public repo OlehDemishev/dexterity (Oleh's OK), labels, 7 milestones, step-1 issues #1–#11,
pinned "Status" issue #12, PR #13. Oleh decided: the agent merges after review + green CI (ADR-0023).
CI on GitHub (`macos-15`): green in 1m58s.
Cross-review: the old `gemini` CLI is refused for this account; Gemini (Antigravity CLI `agy -p`) reviewed the PR:
no blockers; applied its fixes (PR-only `cancel-in-progress`, no Homebrew auto-update, `actions/checkout` pinned
to a SHA). ORCHESTRATOR.md now runs Gemini via `agy` and puts worktrees in `.claude/worktrees`.
Left: app not launched yet (issue #2).
