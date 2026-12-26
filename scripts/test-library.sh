#!/bin/bash
set -eu
project="$(cd "$(dirname "$0")/.." && pwd)"
original="$PWD"
cd "$project"
mkdir -p .cache .build
swiftc -target arm64-apple-macosx14.0 -module-cache-path .cache Sources/{Music,Notation,Rhythm,ScorePerformance,ScoreRoute,ScoreTempo,MIDIFile,ScoreCodec,ScoreWriter,Recognition,SheetIndex,PDFNotation,PrintedScore,VectorDecoder,VectorRhythm,VectorSigns,HollowHeads,RasterCurves,ScanEvidence,ScoreAudit}.swift tests/LibraryChecks.swift -o .build/LibraryChecks
cd "$original"
if [[ " $* " == *" --app "* ]]; then
    "$project/.build/LibraryChecks" "$@"
else
    "$project/.build/LibraryChecks" --app "$project/.build/键间.app" "$@"
fi
