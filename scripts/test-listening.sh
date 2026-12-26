#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .cache .build
swiftc -O -whole-module-optimization -target arm64-apple-macosx14.0 -module-cache-path .cache Sources/{PianoDetector,Microphone}.swift tests/DetectorTests.swift -o .build/DetectorTests
.build/DetectorTests "$@"
