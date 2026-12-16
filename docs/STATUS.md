# Status

<!-- summary:start -->
**Stage:** Step 1 — Foundation: builds, CI green, step-1 issues on GitHub
**Updated:** 2026-12-16

**Now:**
- Issue #1 done (PR #13); next pick from the `ready` step-1 issues

**Next:**
- #3 Engine tests, #5 Trigger recording (unblocks #6), #8 Launch at login, #9 Sparkle, #10 Crash reports, #7 Conflicts
- #2 First run on real hardware — needs Oleh at the trackpad

**Needs Oleh:**
- `export DEXTERITY_TEAM_ID=…` in `~/.zshrc` (needed for `make run`, issue #2)
- SSH host `air` for the MacBook Air (community PRs)
<!-- summary:end -->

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
