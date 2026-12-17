# 0034. Rules from outside ask before they act

Status: Accepted, 2026-12-17

## Context

The config folder is watched and outside edits load at once (ADR-0004). So any program that runs as the user can add a rule, and its commands or key presses then run with the permissions the user gave Dexterity: Accessibility and Apple Events, which that program may not have itself. The same holds for a rules file copied from someone else. The security audit found this (F1, #38). The owner accepted it for the betas and wants it closed before the first stable release.

## Decision

Amends ADR-0004. A rule needs an approval if one of its actions runs code (`Action.executesCode`: shell, AppleScript, links other than http, https and mailto) or presses keys (`sendShortcut`: a few key presses can open Terminal and type a command there). All other rules load and run as before.

**What is approved** is the fingerprint of what the rule does: SHA-256 of a canonical encoding of its trigger, app filter, actions and `allowExternalRun`. Renaming a rule or switching it on or off does not ask again; any other change does.

**Until it is approved** the rule does not run, from any trigger or transport. The Rules window lists it as waiting and shows in full what it would run. The menu says that rules are waiting.

**Who approves.** Saving a rule in the editor approves it. For a rule from outside, the user approves it in the Rules window. No command on `url`, `http`, `mcp` or `cli` can approve: a new command for it is denied there, with a policy test (ADR-0016). A rule added over MCP waits for the same approval in the app.

**Existing rules.** After the update, restoring a backup or moving to another Mac, all waiting rules are shown in one list with one button for all of them, not one question per rule.

**Where approvals are kept.** In the data protection keychain, in an access group of the team, so a program signed by someone else can neither read nor write them. A file could be forged by the very program this protects against. An ordinary login keychain item is not enough either: another program may delete it and leave its own in its place. If the keychain cannot be read, every such rule waits; nothing runs by default.

**When approvals cannot be kept** (a build without the keychain group, or a keychain that fails to read or
write), the user can still approve in the Rules window, but such an approval holds only until Dexterity
quits; the window says so while it is the case. After a restart the rule waits again. *Clarified
2026-12-17, approved by the owner.*

**How it works** (#38, step 2). These follow from the decision above:

- One check: every saved rule runs through the engine's `runIfApproved`, from a trigger and from `runRule` on
  every transport, `ui` included. It reads an `ApprovalGate` snapshot; the input thread never calls the
  keychain, which is read on main at start and on every reload, and never hashes a rule: the rule index,
  built on main, carries the fingerprints (ADR-0006). Waiting rules are also left out of the index, so a
  waiting keyboard rule's key press goes on to the app as if the rule did not exist.
- A waiting rule is read-only in the Rules window: it can be switched on or off, deleted, or reviewed in
  the list of waiting rules, where it is approved. It cannot be edited or duplicated, so no draft is ever
  made from a rule nobody approved.
- Saving from the Rules window (`upsertRule` from `ui`) says what the draft was made from (`basedOn`: the
  saved rule as the user saw it, or nothing for a rule started empty). The engine approves the save only
  if that is still in the file and allowed to run, and, for an edit, is still the rule with this id; and
  never content that waits in the file. So a rule changed or deleted outside while its draft was open, a
  copy of a waiting rule, or any rule saved from another transport is saved and waits. This is the second
  line behind the read-only window. A save, delete or switch whose file write fails changes nothing, in
  memory either, and says so. Order: write the file, then approve or withdraw, then rebuild the index and
  publish the status once, so a rule the user just saved is never shown as waiting and its trigger never
  goes off on the way.
- `approveRules` takes the fingerprints the window showed. A rule that changed since then has another
  fingerprint and keeps waiting; the window says how many.
- Every waiting entry is its own: its place in the file and its fingerprint. Rules that share an id in the
  file get their own ids when read (derived from the old id, the same on every read, written on the next
  save), so Approve, Delete and the mark in the list act on the one shown.
- The full text of what a waiting rule would run is shown with nothing hidden: lines wrap (no text hides
  to the right), the box grows to the height the laid-out text needs at its current width, up to a cap;
  a taller text scrolls with the scroller always shown, a line under the box says there is more below, and
  the size is shown. Line breaks are marked, each tab is a fixed-width mark (never a raw tab),
  invisible and direction characters, enclosing marks, a second combining mark on one letter and runs of
  eight or more spaces, four or more tabs or three or more empty lines are shown as `⟨…⟩`, and right-to-left text (its Unicode blocks as a whole, as Swift
  exposes no bidi class) is marked and isolated. Accented text of the supported languages, precomposed or
  decomposed, stays as it is.
- The rules Dexterity writes on the first start never wait: their fingerprints come from the code, not
  from a file. Another program could only "use" this by writing exactly those rules.
- Deleting a rule, or changing it in the editor, withdraws the old approval unless another rule still has
  the same fingerprint. A rule that disappears through an outside edit keeps its approval: a restored backup
  then runs as before, and an approval alone runs nothing.
- Approvals held for the session are written to the keychain as soon as it can be read and written again
  (on the next reload, approval or withdrawal: a store that could not be read is read again first, with
  no reload needed); a write that just failed is not tried again in the same step. The window's notice
  stays until every one is kept.
- The status and the problem report hold only the number of waiting rules, never what they are (ADR-0015).

## Consequences

- The app gets the `keychain-access-groups` entitlement, and with it a provisioning profile in local builds and releases. `release.sh` has to check the profile and its expiry date. The first step of the work is to prove this on a signed and notarized build; if it does not work, this ADR comes back to the owner.
- Local builds and releases share one team and so one list of approvals.
- People who edit rule files by hand confirm once after each change to such a rule.
- Not covered: a program that has Accessibility itself can click the button, but it does not need Dexterity then. Simple key remaps in `modules/keyboard.json` still load without asking: they run nothing.
