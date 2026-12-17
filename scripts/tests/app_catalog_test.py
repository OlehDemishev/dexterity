#!/usr/bin/env python3
"""The app's string catalog against its code (#41). Run by check.sh after the app build.

  scripts/tests/app_catalog_test.py <derived data folder>

1. The keys the Swift compiler extracted from App/Sources (the .stringsdata files of the build, written
   because of SWIFT_EMIT_LOC_STRINGS) must be exactly the keys of App/Resources/Localizable.xcstrings:
   a new text not in the catalog fails, and so does a catalog key no code uses any more.
   Completeness and placeholders of the translations are checked by LocalizationTests in the Kit.
2. A rough look for English that would never reach the catalog: a view text given as a ternary of string
   literals or glued with `+` is a plain `String`, shown as it is. Lines with `verbatim:` (deliberately not
   translated) or `String(localized:` are skipped.

Limits: the look is line by line, so a view text split over several lines (`Text(flag` newline
`? "A" : "B")`) is not seen; texts built in other ways (a `String` variable from elsewhere passed to `Text`) are not found;
the screenshots of each window in each language are the last check.
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CATALOG = os.path.join(ROOT, "App/Resources/Localizable.xcstrings")
SOURCES = os.path.realpath(os.path.join(ROOT, "App/Sources"))
# Only the app target of the Debug build that check.sh makes: a Release build or another target left in the
# same derived data must not add or hide keys.
STRINGSDATA = os.path.join("Build", "Intermediates.noindex", "Dexterity.build", "Debug", "Dexterity.build")

VIEW_CALL = r"(?:\bText|\bButton|\bLabel|\bToggle|\bSection|\bLabeledContent|\bPicker|\bTextField|\.help|" \
            r"\.accessibilityLabel|\.accessibilityHint|\.accessibilityValue|\.navigationTitle|\.navigationSubtitle|" \
            r"confirmationDialog)\("
TERNARY_OF_LITERALS = re.compile(VIEW_CALL + r'[^\n]*\?\s*"[^"]*"\s*:\s*"')
GLUED = re.compile(VIEW_CALL + r'[^\n]*("\s*\+|\+\s*")')


def extracted_keys(derived_data):
    keys = {}
    files = glob.glob(os.path.join(derived_data, STRINGSDATA, "**", "*.stringsdata"), recursive=True)
    for path in files:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        source = os.path.realpath(data.get("source", "")) if data.get("source") else ""
        # Stale files of sources that were deleted or moved since an earlier build. realpath: /tmp and
        # /private/tmp, or a symlinked checkout, are the same folder.
        if not source.startswith(SOURCES + os.sep) or not os.path.exists(source):
            continue
        for table, items in data.get("tables", {}).items():
            for item in items:
                keys.setdefault((table, item["key"]), set()).add(
                    "%s:%s" % (os.path.basename(source), item["location"]["startingLine"]))
    return keys, len(files)


def lint():
    problems = []
    for path in sorted(glob.glob(os.path.join(SOURCES, "**", "*.swift"), recursive=True)):
        with open(path, encoding="utf-8") as f:
            for number, line in enumerate(f, 1):
                code = line.strip()
                if code.startswith("//") or "verbatim:" in line or "String(localized:" in line:
                    continue
                if TERNARY_OF_LITERALS.search(line) or GLUED.search(line):
                    problems.append("%s:%d: %s" % (os.path.relpath(path, ROOT), number, code))
    return problems


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    keys, files = extracted_keys(sys.argv[1])
    if files == 0 or not keys:
        print("No .stringsdata found under %s: build the app first (SWIFT_EMIT_LOC_STRINGS)." % sys.argv[1])
        return 1
    with open(CATALOG, encoding="utf-8") as f:
        catalog = set(json.load(f)["strings"])
    failed = False
    for table, key in sorted(k for k in keys if k[0] != "Localizable"):
        print("Text in table %s, not Localizable: %s (%s)"
              % (table, json.dumps(key, ensure_ascii=False), ", ".join(sorted(keys[(table, key)]))))
        failed = True
    code = {key for table, key in keys if table == "Localizable"}
    for key in sorted(code - catalog):
        where = ", ".join(sorted(keys[("Localizable", key)]))
        print("Not in App/Resources/Localizable.xcstrings: %s (%s)" % (json.dumps(key, ensure_ascii=False), where))
        failed = True
    for key in sorted(catalog - code):
        print("In App/Resources/Localizable.xcstrings but used nowhere: %s" % json.dumps(key, ensure_ascii=False))
        failed = True
    for problem in lint():
        print("A view text that is a plain String (ternary of literals or +), so it is never translated: %s" % problem)
        failed = True
    if failed:
        print("Add the text and its translations to the catalog (see README → Translations), or use "
              "Text(verbatim:) for text that is deliberately not translated.")
        return 1
    print("App catalog: %d keys, the same as the code." % len(catalog))
    return 0


if __name__ == "__main__":
    sys.exit(main())
