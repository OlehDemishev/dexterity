# 0053. Complex rules: key sequences, conditions, variables

Status: Accepted, 2026-12-22 (#108; approved by Oleh)

## Context

#108 asks for what Karabiner calls complex modifications: a combination becomes a sequence of keys, conditions by app, variables that
rules set and test. The Karabiner importer (ADR-0018, step 5) maps onto it. Most of it exists: any trigger, `onlyInApps`/`exceptApps`,
"Send shortcut", layers (ADR-0052) for what holds only while a key is down. Missing: several keys as one action, and a state that
stays after the keys are let go (a "mode": press ⌃⌥N, and H J K L move until ⌃⌥N again).

Four facts decide the design:
- The input thread decides about every key and only reads snapshots (ADR-0006).
- Actions run on one serial queue where a script or a delay can take seconds, so a variable set there would come too late for the
  next key.
- Files are lenient: Dexterity up to v0.1.0-beta.237 ignores keys it does not know. It would run a rule whose condition it does not
  understand **without** the condition, for example swallow every J.
- A mode the user forgot is a keyboard that behaves strangely with no visible reason.

## Decision

1. **Action "Press keys"** (`pressKeys(combos:)`): 1 to 32 key combinations, posted in order in one go through `KeySender`, nothing of
   Dexterity in between. It needs an approval like "Send shortcut" (ADR-0034). "Send shortcut" stays as it is.
2. **Variables** have a name (1 to 40 characters) and a text value (up to 40), both made of letters, digits, single spaces inside, `- _ . : / +`, marks directly on a letter (at most 2) and apostrophes between two letters, in Unicode form C, never of quotation marks, invisible or look-alike punctuation (they are shown inside quotation marks in the approval list); a word that mixes Latin, Cyrillic or Greek letters is marked there. A variable nobody has set is `off`. Two actions:
   `setVariable(name:value:)` and `toggleVariable(name:)` (`off` ↔ `on`). The editor offers On, Off, Toggle and a value of one's own.
   They run no code and press no key: no approval.
3. **They change at the moment the rule runs**, on the thread that decided it, before the rule's other actions are queued, wherever
   they stand in the list. The next key already sees the new value, whatever the action queue is doing.
4. **Conditions belong to the rule**: a list, all of which must hold; each says a variable is, or is not, a value. They work for every
   trigger, gestures and clicks too. They are read from one snapshot together with the app in front, in the same lookup that decides
   whether a rule exists for the trigger (`RuleIndex.match`, `canFire`, `KeyTriggerSession`, `clickDown`): a rule whose conditions do
   not hold does not exist for that event, takes no key and makes no key wait. A slide checks them once, at its start.
5. **Precedence** for one trigger: rules for the app in front before rules for every app (as today), among those a rule with
   conditions before one without, then the order of the file. The editor's "same trigger" warning stays silent only when the
   conditions can never hold together.
6. **An older version must not run a conditional rule.** It is written with the conditions inside the trigger
   (`"trigger": {"conditional": {"trigger": …, "conditions": […]}}`), a trigger older versions cannot read: they skip the rule and keep
   it unchanged (ADR-0030). A condition this version cannot read makes the rule unreadable too, never unconditional. So does the word `condition`, `conditions` or `conditional` (any case) as a key anywhere else in the rule, at any depth: it would be ignored. Rules without
   conditions are written exactly as before, so there is no new schema version.
7. **Approval covers the conditions**: they enter the fingerprint only when there are any, so no existing approval changes. The
   approval list shows them in words.
8. **Variables live in memory only**: all are `off` after a start and after Pause. A reload keeps them, except those no rule mentions
   any more. While any is not `off`, the menu lists them with "Turn All Off", so a mode is always visible and always has a way out
   with the mouse. Names and values never go into logs, problem reports or recordings.
9. **Left out**: conditions by keyboard (an event tap does not know which keyboard sent a key; the driver of ADR-0008 would), by input
   source (#110), arithmetic, "or" between conditions (use two rules), a time limit on a variable, setting a variable from the URL
   scheme or the CLI. The importer reports what falls outside.

## Consequences

- One value (app in front, variables) replaces the bare bundle id where rules are looked up; the lookup stays free of allocation when
  no rule has conditions.
- `runRule` by name ignores conditions exactly where it ignores the app filter today.
- A rule on a plain letter with a condition is the point of a mode, so the "you cannot type this key" warning says "while …" there.
- New tests: a file with a conditional rule read by the decoder of beta.237 is unreadable and saved back unchanged; the next key after
  `setVariable` with the action queue blocked; Pause; every trigger kind with conditions that do not hold (nothing waits, nothing is
  swallowed); fingerprints of all existing rules unchanged.
- A gesture whose rules do not apply (their conditions, their apps, an excluded app) takes no touch from another one (#132): which rules apply is read as a touch begins, and again if the app in front or a variable changes while the touch is still undecided; the touch is read by the recognizers of those rules alone (GestureArbiter rule 16, which says what keeps the touch's real beginning and what starts over).
