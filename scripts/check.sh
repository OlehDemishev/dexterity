#!/bin/bash
# The same checks CI runs (ADR-0023). Agents run this before opening or merging a pull request.
#   ./scripts/check.sh          build + test the Kit, generate the project, build the app unsigned
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Kit: compiled translations match the string catalog (#41)"
python3 scripts/strings.py --check
python3 scripts/tests/strings_test.py

echo "==> Kit: build and test"
(cd Kit && swift build && swift test)

echo "==> Touch recording splitter: tests (Python standard library)"
python3 scripts/tests/split_touches_test.py

echo "==> Release script: syntax and tests (no keys, no network)"
bash -n scripts/release.sh
scripts/tests/release_test.sh
echo "==> Fan helper: the write path against a fake SMC (ADR-0065)"
scripts/tests/fan_actuator_test.sh
if command -v shellcheck >/dev/null; then
  shellcheck scripts/release.sh scripts/check.sh scripts/tests/release_test.sh scripts/tests/appcast_smoke_test.sh
fi

echo "==> Generate Xcode project"
if ! command -v xcodegen >/dev/null; then
  echo "xcodegen not found: brew install xcodegen" >&2
  exit 1
fi
xcodegen generate --quiet

echo "==> App: build (unsigned)"
# Packages go to build/SourcePackages so the appcast smoke test can use Sparkle's tools (no extra download).
# Derived data in build/DerivedData: the catalog check below reads the texts the compiler extracted.
xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData -clonedSourcePackagesDirPath build/SourcePackages \
  CODE_SIGNING_ALLOWED=NO build -quiet

echo "==> Panels: every kind of content of the HUD, the leader hint and the window switcher is measured (#130)"
# Builds the real panel views into a command-line tool and runs it: no window is shown, no key posted, no permission needed.
# It fails on an empty or implausible size (the bug of #130: a panel measured after its sizing options were cleared is 0 x 0).
xcodebuild -project Dexterity.xcodeproj -scheme PanelCheck -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData -clonedSourcePackagesDirPath build/SourcePackages \
  CODE_SIGNING_ALLOWED=NO build -quiet
PANEL_CHECK=build/DerivedData/Build/Products/Debug/PanelCheck
# The failing cases are printed, not only the last line.
APP_FOR_PANELS=build/DerivedData/Build/Products/Debug/Dexterity.app
for lang in en de; do
  if ! panel_out=$("$PANEL_CHECK" --language "$lang" --bundle "$APP_FOR_PANELS"); then
    echo "$panel_out" | grep -E "FAIL|PanelCheck:" >&2
    exit 1
  fi
  echo "$panel_out" | tail -1
done

echo "==> App models: the real rule editor on an engine of fakes (#134)"
# AppCheck drives the app's own RuleEditorModel and AppModel, with an engine of fakes in a temp folder: no window, no key, no permission,
# nothing of the real configuration, keychain or defaults. A command sent from inside itself shows up as a failure with a message.
xcodebuild -project Dexterity.xcodeproj -scheme AppCheck -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData -clonedSourcePackagesDirPath build/SourcePackages \
  CODE_SIGNING_ALLOWED=NO build -quiet
app_err=$(mktemp)
app_exit=0
app_out=$(build/DerivedData/Build/Products/Debug/AppCheck 2>"$app_err") || app_exit=$?
if [ "$app_exit" -ne 0 ]; then
  # A crash prints no summary: say so, with what it wrote to stderr.
  echo "AppCheck failed (exit $app_exit)" >&2
  echo "$app_out" | grep -E "FAIL|^     - |AppCheck:" >&2 || true
  tail -20 "$app_err" >&2
  rm -f "$app_err"
  exit 1
fi
rm -f "$app_err"
echo "$app_out" | tail -1

echo "==> Translations: the app's catalog against its code (#41)"
python3 scripts/tests/app_catalog_test.py build/DerivedData
APP=build/DerivedData/Build/Products/Debug/Dexterity.app
for lang in en de fr uk pl es ru; do
  for dir in "$APP/Contents/Resources/$lang.lproj" "$APP/Contents/Resources/Dexterity_DexterityCore.bundle/Contents/Resources/$lang.lproj"; do
    if [ ! -d "$dir" ]; then
      echo "Missing in the built app: $dir" >&2
      exit 1
    fi
  done
done

echo "==> Appcast smoke test (Sparkle's real tools, throwaway key, no network)"
scripts/tests/appcast_smoke_test.sh build/SourcePackages

echo "==> All checks passed"
