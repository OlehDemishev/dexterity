#!/bin/bash
# The same checks CI runs (ADR-0023). Agents run this before opening or merging a pull request.
#   ./scripts/check.sh          build + test the Kit, generate the project, build the app unsigned
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Kit: build and test"
(cd Kit && swift build && swift test)

echo "==> Generate Xcode project"
if ! command -v xcodegen >/dev/null; then
  echo "xcodegen not found: brew install xcodegen" >&2
  exit 1
fi
xcodegen generate --quiet

echo "==> App: build (unsigned)"
xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -configuration Debug \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build -quiet

echo "==> All checks passed"
