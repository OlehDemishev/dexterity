# 0033. Unreadable rules are for the user's eyes

Status: Accepted, 2026-12-17

## Context

ADR-0030 keeps a rule that cannot be read and promises that the status names it only by position,
name and coding path, never by values from the file (ADR-0015). The Rules window (#26) now shows such a
rule's JSON and can delete it. That JSON was never checked by the app: it may hold shell commands,
AppleScript, key combos or any text the user typed or pasted. ADR-0016 lets MCP read freely and HTTP do
anything up to `modify`.

## Decision

`listUnreadableRules` (read, returns the JSON) and `deleteUnreadableRule` (modify) are denied on `http`
and `url`, and need the user's confirmation on `mcp`, although other reads are free there. `ui` and
`cli` are allowed. The rule lives in `Transport.decision(for:)` (`Command.isUnreadableRuleAccess`) and is
unit-tested. The status keeps listing the summaries (position, name, coding path) on every transport,
as before.

A delete names the rule by its position in the file plus a SHA-256 of its JSON (`UnreadableRuleID`),
because such a rule may have no id, a broken one, or a twin. If no rule matches, or the file changed on
disk since the engine last read or wrote it, nothing is deleted and the command fails with a message;
the engine then reads the file again.

## Consequences

A narrow exception to ADR-0016's "mcp may read freely" and "http may modify", like ADR-0031. An AI
agent can still help fix an unreadable rule, with the user's yes, or by reading the file itself where
it has access. New commands that return or change unreadable rules must join `isUnreadableRuleAccess`.
