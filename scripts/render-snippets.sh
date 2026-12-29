#!/bin/bash
# Draws the section Snippets, the import sheet, the Shortcuts window, every place that warns (#146), the views of keyboard layouts, the Keyboard section, the permission window, the cleaning lock, the mouse layers, the rule editor with a macro, Keep Awake, Mac load and Quick actions into PNGs, off screen, in the given languages (default: en de ru), for a
# look at cut-off text. After the app and AppCheck were built (scripts/check.sh does).
#
#   scripts/render-snippets.sh OUTPUT_DIR [language...]
set -euo pipefail
# The folder first: a relative one is meant from where the script was called.
out=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$(dirname "$0")/.."
shift
languages=("$@")
[ ${#languages[@]} -gt 0 ] || languages=(en de ru)
products=build/DerivedData/Build/Products/Debug
# A command-line tool reads its translations from the folder it stands in: a copy of it next to the built app's.
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp "$products/AppCheck" "$stage/"
cp -R "$products/Dexterity.app/Contents/Resources/"*.lproj "$stage/"
cp -R "$products/"*.bundle "$stage/"
for language in "${languages[@]}"; do
  DYLD_FRAMEWORK_PATH="$products:$products/PackageFrameworks" "$stage/AppCheck" --render "$out" -AppleLanguages "($language)" 2>/dev/null
done
