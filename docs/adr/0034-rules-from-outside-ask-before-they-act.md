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
  keychain, which is read on main at start and on every reload (ADR-0006). Waiting rules are also left out
  of the rule index, so a waiting keyboard rule's key press goes on to the app as if the rule did not exist.
- Saving in the editor (`upsertRule` from `ui`) approves a new rule, or a change to a rule that was allowed
  to run. It never approves a rule that waits, also not when it is switched on or off, renamed, duplicated
  or changed in the editor: such a rule stays in the waiting list, where all of it is shown. Saving from any
  other transport saves, and the rule waits. If the file cannot be saved, nothing is approved.
- `approveRules` takes the fingerprints the window showed. A rule that changed since then has another
  fingerprint and keeps waiting; the window says so.
- The rules Dexterity writes on the first start never wait: their fingerprints come from the code, not
  from a file. Another program could only "use" this by writing exactly those rules.
- Deleting a rule, or changing it in the editor, withdraws the old approval unless another rule still has
  the same fingerprint. A rule that disappears through an outside edit keeps its approval: a restored backup
  then runs as before, and an approval alone runs nothing.
- The status and the problem report hold only the number of waiting rules, never what they are (ADR-0015).

## Consequences

- The app gets the `keychain-access-groups` entitlement, and with it a provisioning profile in local builds and releases. `release.sh` has to check the profile and its expiry date. The first step of the work is to prove this on a signed and notarized build; if it does not work, this ADR comes back to the owner.
- Local builds and releases share one team and so one list of approvals.
- People who edit rule files by hand confirm once after each change to such a rule.
- Not covered: a program that has Accessibility itself can click the button, but it does not need Dexterity then. Simple key remaps in `modules/keyboard.json` still load without asking: they run nothing.
