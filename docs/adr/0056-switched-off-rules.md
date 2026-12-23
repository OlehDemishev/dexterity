# 0056. A rule that is switched off cannot be run from outside the app

Status: Accepted, 2026-12-23 (#39, D4 of the security audit; approved by Oleh)

## Context

`runRule` ignores a rule's on/off switch: a rule that is off still runs from a link (if it is allowed to run from links), and would from
MCP, HTTP and the command line. The audit left the decision open (D4). A user may switch a rule off exactly to stop it, and expects that
to hold everywhere. On the other hand a rule can be useful only as a target for links, with no wish for its trigger to fire.

## Decision

1. **Off means off.** On `url`, `mcp`, `http` and `cli` a rule that is switched off is refused, with a message that says so and names
   nothing but the rule.
2. **In the app itself** (`ui`) it stays allowed. Nothing in the app runs a rule by name today; a later "try this rule" button would need
   it, to try a rule before it is switched on. The approval of ADR-0034 is needed as ever.
   Several rules can share a name: outside the app the first one that is on is meant, in the app the first one.
3. The refusal comes after "no such rule" and before every other check, in the one place that runs a rule by name (`Engine.execute`).

## Consequences

- Someone who uses a switched-off rule only through links has to switch it on. If its trigger is not wanted, it can be given one that is
  never pressed. A rule without any trigger would be the clean answer; that is a feature of its own.
- Tests: every transport with a rule that is off, on, and off but waiting for approval. D4 is then closed in `docs/SECURITY-AUDIT.md`.
