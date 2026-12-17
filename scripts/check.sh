#!/bin/bash
# The same checks CI runs (ADR-0023). Agents run this before opening or merging a pull request.
#   ./scripts/check.sh          build + test the Kit, generate the project, build the app unsigned
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Kit: build and test"
(cd Kit && swift build && swift test)

echo "==> Touch recording splitter: tests (Python standard library)"
python3 scripts/tests/split_touches_test.py

echo "==> Release script: syntax and tests (no keys, no network)"
bash -n scripts/release.sh
scripts/tests/release_test.sh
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
xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -configuration Debug \
  -destination 'platform=macOS' -clonedSourcePackagesDirPath build/SourcePackages CODE_SIGNING_ALLOWED=NO build -quiet

echo "==> Appcast smoke test (Sparkle's real tools, throwaway key, no network)"
scripts/tests/appcast_smoke_test.sh build/SourcePackages

echo "==> All checks passed"
