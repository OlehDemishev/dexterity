#!/usr/bin/env python3
"""The Kit's translations, compiled from its string catalog (#41, ADR-0013).

  scripts/strings.py           write Kit/Sources/DexterityCore/Resources/<lang>.lproj from the catalog
  scripts/strings.py --check   fail if those files are not what the catalog says (check.sh runs this)

People edit only Kit/Sources/DexterityCore/Resources/Localizable.xcstrings. SwiftPM compiles a string
catalog only in some toolchains (Xcode 16.4 and 26.3 just copy it), so the Kit excludes the catalog and
ships these generated .lproj folders instead: Localizable.strings (plain texts) and Localizable.stringsdict
(plural forms), XML property lists. This script uses only Python's standard library, so its output is the
same with every Xcode; the check compares the parsed contents, not bytes.
"""
import json
import os
import plistlib
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RESOURCES = os.path.join(ROOT, "Kit/Sources/DexterityCore/Resources")
CATALOG = os.path.join(RESOURCES, "Localizable.xcstrings")
COMMAND = "make strings"


def value_type(text):
    """The printf length and conversion of the one placeholder in a plural form, e.g. "lld"."""
    found = {m.group(1) for m in re.finditer(r"%(?:\d+\$)?((?:ll|l|h|hh|q|z)?[dDiuUxXoOfFeEgG@])", text)}
    if len(found) != 1:
        raise SystemExit("A plural form needs exactly one kind of placeholder: %r" % text)
    return found.pop()


def compile_catalog(catalog):
    """{language: (strings, stringsdict)} as Python dicts."""
    source = catalog["sourceLanguage"]
    result = {}
    for key, entry in catalog["strings"].items():
        localizations = dict(entry.get("localizations", {}))
        localizations.setdefault(source, {"stringUnit": {"state": "translated", "value": key}})
        for language, localization in localizations.items():
            strings, plurals = result.setdefault(language, ({}, {}))
            if "stringUnit" in localization:
                if language != source:  # English: the key is the text, a lookup falls back to it.
                    strings[key] = localization["stringUnit"]["value"]
                continue
            forms = localization["variations"]["plural"]
            values = {category: form["stringUnit"]["value"] for category, form in forms.items()}
            plurals[key] = {
                "NSStringLocalizedFormatKey": "%#@value@",
                "value": dict(
                    NSStringFormatSpecTypeKey="NSStringPluralRuleType",
                    NSStringFormatValueTypeKey=value_type(values["other"]),
                    **values,
                ),
            }
    return result


def files(compiled):
    """{relative path: bytes} of every generated file."""
    out = {}
    for language, (strings, plurals) in sorted(compiled.items()):
        folder = "%s.lproj" % language
        if strings:
            out[os.path.join(folder, "Localizable.strings")] = plistlib.dumps(strings, sort_keys=True)
        if plurals:
            out[os.path.join(folder, "Localizable.stringsdict")] = plistlib.dumps(plurals, sort_keys=True)
    return out


def existing():
    """{relative path: parsed plist} of the .lproj files on disk."""
    found = {}
    for name in sorted(os.listdir(RESOURCES)):
        folder = os.path.join(RESOURCES, name)
        if not name.endswith(".lproj") or not os.path.isdir(folder):
            continue
        for file in sorted(os.listdir(folder)):
            path = os.path.join(folder, file)
            with open(path, "rb") as f:
                try:
                    found[os.path.join(name, file)] = plistlib.load(f)
                except Exception:  # not a property list: certainly not what this script writes
                    found[os.path.join(name, file)] = None
    return found


def main():
    with open(CATALOG, encoding="utf-8") as f:
        wanted = files(compile_catalog(json.load(f)))
    if sys.argv[1:] == ["--check"]:
        have = existing()
        problems = []
        for path in sorted(set(wanted) | set(have)):
            if path not in have:
                problems.append("missing: %s" % path)
            elif path not in wanted:
                problems.append("not from the catalog: %s" % path)
            elif have[path] != plistlib.loads(wanted[path]):
                problems.append("differs from the catalog: %s" % path)
        if problems:
            print("The Kit's compiled translations do not match Localizable.xcstrings:")
            for problem in problems:
                print("  " + problem)
            print("Run `%s` (scripts/strings.py) and commit the .lproj folders." % COMMAND)
            return 1
        print("Kit translations: %d files match the catalog." % len(wanted))
        return 0
    if sys.argv[1:]:
        print(__doc__)
        return 2
    for path in existing():
        if path not in wanted:
            os.remove(os.path.join(RESOURCES, path))
    for path, data in wanted.items():
        target = os.path.join(RESOURCES, path)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "wb") as f:
            f.write(data)
    print("Wrote %d files in %s" % (len(wanted), os.path.relpath(RESOURCES, ROOT)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
