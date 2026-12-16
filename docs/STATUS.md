# Status

<!-- summary:start -->
**Stage:** Step 1 — Foundation: skeleton builds, GitHub repository not created yet
**Updated:** 2026-12-16

**Now:**
- `fix/make-it-build` (issue 1 of step 1): build verified green, CI workflow added; waiting for the GitHub repo

**Next:**
- Create the public GitHub repo and push `main` + `fix/make-it-build`, open the PR for issue 1
- Create labels, milestones and the step-1 issues from `docs/plan/step-1.md`
- Issue 2: first run on real hardware (`make run`, needs `DEXTERITY_TEAM_ID`)
- Issues 3, 5, 7, 8, 9, 10 in parallel via Opus

**Needs Oleh:**
- OK to create the public repo `dexterity` on GitHub (SETUP-ru step 4)
- Decide merge policy: ADR-0023 / global CLAUDE.md (agent merges) vs ~/Projects/CLAUDE.md (Oleh merges)
- `DEXTERITY_TEAM_ID` in `~/.zshrc`; SSH host `air` for the MacBook Air
<!-- summary:end -->

## 2026-12-16 — Make it build (branch `fix/make-it-build`)

Done: initialized the local git repository (`main` with the skeleton commit, `.gitignore`); added
`.github/workflows/ci.yml` (macos-15 runner, `./scripts/check.sh`, read-only token, no secrets).
The skeleton needed no compile fixes.
Checked: clean `./scripts/check.sh` (Kit `.build` and generated project removed first): Kit build, 24 XCTest
tests green, `xcodegen generate`, unsigned app build — all green locally (Xcode 27.2, Swift 6.4.2). No compiler
warnings. CI not run yet: no GitHub repository.
Left: CI on GitHub (Xcode on `macos-15` is older than the local one); app not launched yet (issue 2).
