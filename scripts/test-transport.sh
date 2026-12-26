#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .cache .build
sources=()
for f in Sources/*.swift; do
    if [ "$f" != Sources/Main.swift ]; then sources+=("$f"); fi
done
swiftc -target arm64-apple-macosx14.0 -module-cache-path .cache -j 4 -whole-module-optimization \
    "${sources[@]}" tests/TransportUITests.swift -o .build/TransportUITests
.build/TransportUITests
