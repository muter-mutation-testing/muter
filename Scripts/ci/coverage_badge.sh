#!/bin/bash

# Runs the unit tests and prints the JSON of the coverage badge for shields.io. It needs macOS.

set -euo pipefail

swift test --filter 'muterTests' --enable-code-coverage >&2

binPath="$(swift build --show-bin-path)"

# SwiftPM makes one bundle for each test target, or one for the package with the older build engine.
xctest="$binPath/muterTests.xctest"
[ -d "$xctest" ] || xctest="$binPath/muterPackageTests.xctest"

# Leaves out .build and the test targets.
report="$(xcrun llvm-cov report "$xctest/Contents/MacOS/$(basename "$xctest" .xctest)" \
    -instr-profile="$binPath/codecov/default.profdata" \
    --ignore-filename-regex='.build|Tests')"

# The last line is the total. Column 10 is the line coverage, which Xcode also uses.
percentage="$(echo "$report" | tail -1 | awk '{ print $10 }')"

if ! [[ "$percentage" =~ ^[0-9.]+%$ ]]; then
    echo "No coverage in the llvm-cov report: '$percentage'" >&2
    exit 1
fi

swift "$(dirname "$0")/coverage_to_color.swift" "$percentage"
