#!/bin/sh
# Run the same regressions without XCTest on Command Line Tools installations.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/suit-check.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT HUP TERM
xcrun swiftc -swift-version 5 -parse-as-library -D SUIT_CHECKS \
    -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$work/modules}" \
    Sources/SuitFlight/*.swift Tests/SuitFlightTests/*.swift Tools/FlightChecks.swift \
    -o "$work/flight-checks"
"$work/flight-checks"
python3 -B Tools/check_asset.py
