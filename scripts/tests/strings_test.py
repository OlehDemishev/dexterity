#!/usr/bin/env python3
"""Tests of scripts/strings.py (#41): placeholders, refusals, stale files. Temporary folders only."""
import contextlib
import io
import json
import os
import plistlib
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
import strings  # noqa: E402


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


def plural(**forms):
    return {"variations": {"plural": {k: unit(v) for k, v in forms.items()}}}


class StringsTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.folder)
        self.old = strings.RESOURCES, strings.CATALOG
        strings.RESOURCES = self.folder
        strings.CATALOG = os.path.join(self.folder, "Localizable.xcstrings")
        self.addCleanup(lambda: setattr(strings, "RESOURCES", self.old[0]) or setattr(strings, "CATALOG", self.old[1]))

    def write(self, entries):
        with open(strings.CATALOG, "w", encoding="utf-8") as f:
            json.dump({"sourceLanguage": "en", "version": "1.0", "strings": entries}, f)

    def run_main(self, *args):
        old = sys.argv
        sys.argv = ["strings.py", *args]
        try:
            with contextlib.redirect_stdout(io.StringIO()):  # its messages are expected here
                return strings.main()
        finally:
            sys.argv = old

    def test_placeholders(self):
        self.assertEqual(strings.placeholders("%lld%% done"), [(None, "lld")])
        self.assertEqual(strings.placeholders("%1$@ %.2f %-5d"), [("1$", "@"), (None, "f"), (None, "d")])
        self.assertEqual(strings.placeholders("100%%"), [])

    def test_plural_with_percent_sign_and_precision(self):
        forms = {"one": "%.1f%% second", "other": "%.1f%% seconds"}
        self.assertEqual(strings.value_type("k", forms), "f")

    def test_refuses_two_placeholders_in_a_plural(self):
        with self.assertRaises(SystemExit):
            strings.value_type("k", {"one": "%1$lld of %2$lld", "other": "%1$lld of %2$lld"})
        with self.assertRaises(SystemExit):
            strings.value_type("k", {"other": "%2$lld rules"})
        with self.assertRaises(SystemExit):
            strings.value_type("k", {"one": "%d rule", "other": "%lld rules"})
        with self.assertRaises(SystemExit):
            strings.value_type("k", {"one": "one rule", "other": "rules"})
        self.assertEqual(strings.value_type("k", {"one": "one rule", "other": "%lld rules"}), "lld")

    def test_write_check_and_stale_files(self):
        self.write({"Hi": {"localizations": {"de": unit("Hallo"), "fr": unit("Salut")}},
                    "%lld files": {"localizations": {"de": plural(one="%lld Datei", other="%lld Dateien")}}})
        self.assertEqual(self.run_main(), 0)
        self.assertEqual(self.run_main("--check"), 0)
        with open(os.path.join(self.folder, "de.lproj", "Localizable.stringsdict"), "rb") as f:
            entry = plistlib.load(f)["%lld files"]
        self.assertEqual(entry["value"]["NSStringFormatValueTypeKey"], "lld")
        # Finder's .DS_Store is ignored.
        open(os.path.join(self.folder, "de.lproj", ".DS_Store"), "w").close()
        self.assertEqual(self.run_main("--check"), 0)
        # A language that is gone: --check fails, writing removes the whole folder.
        self.write({"Hi": {"localizations": {"de": unit("Hallo")}}})
        self.assertEqual(self.run_main("--check"), 1)
        self.assertEqual(self.run_main(), 0)
        self.assertFalse(os.path.exists(os.path.join(self.folder, "fr.lproj")))
        self.assertEqual(self.run_main("--check"), 0)
        # An empty folder left by hand is reported too.
        os.mkdir(os.path.join(self.folder, "pl.lproj"))
        self.assertEqual(self.run_main("--check"), 1)


if __name__ == "__main__":
    unittest.main()
