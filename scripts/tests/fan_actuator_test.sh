#!/usr/bin/env bash
# The only code that writes to a fan (ADR-0065), against a fake SMC: the checks bind its one write call to the fake, so nothing
# reaches a fan even on a Mac that has one. Copied from MacFanOverride with the checks.
set -euo pipefail
cd "$(dirname "$0")/../.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xcrun clang -IKit/Sources/CSMC/include -IKit/Sources/CFanActuator/include Helper/FanActuatorChecks.c \
    -framework IOKit -framework CoreFoundation -o "$out/checks"
"$out/checks"
echo "fan_actuator_test: all passed"
