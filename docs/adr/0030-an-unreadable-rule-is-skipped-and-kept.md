# 0030. An unreadable rule is skipped and kept

Status: Accepted, 2026-12-17

## Context

ADR-0004 moves a broken file to backups/ and loads the defaults. For a rules file that was too coarse: one unknown trigger, action or tap zone (a typo, or a rule from a newer version) reset the whole file, the user's rules stopped working and defaults such as "4-finger tap quits the app" came back (#21).

## Decision

Extends ADR-0004 for rules files. Rules are read one by one. A rule that cannot be read — including one with a single unknown action, zone or a malformed app filter — is skipped as a whole: it is never run, by any trigger or transport, and never read as a broader rule. Its JSON is kept as it was and written back at its place when the file is saved. The status lists each skipped rule by position, name and coding path, never by values from the file (ADR-0015). A file that is not JSON or has no usable structure (not an object, `rules` not a list) is still broken in the ADR-0004 sense: backup plus defaults.

## Consequences

A newer or hand-edited rules file degrades rule by rule instead of as a whole, and nothing is lost when an older version saves it. A rule holding a number too large for any type, such as 1e400 (or a number or string that is not valid JSON), has no value to write back, so its text is cut out of the file as read and put back as it was (#137); only if that text cannot be told apart for certain (a file that is not UTF-8, or with `rules` twice) does such a rule stay in the backup alone, and the window says so. The first migration of the rules file must keep such rules too: `JSONSerialization` refuses the whole file for one of them. The rule editor shows skipped rules but cannot edit them; fixing one means editing the file or updating the app. Unknown keys in an otherwise readable rule are still ignored, as lenient decoding always did. So a future key that narrows a rule must bump schemaVersion or be part of a trigger or action case, because older versions ignore unknown keys.
