#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .cache .build
swiftc -target arm64-apple-macosx14.0 -module-cache-path .cache Sources/{Music,Notation,Rhythm,ScorePerformance,ScoreRoute,ScoreTempo,MusicLayout,MIDIFile,ScoreCodec,ScoreWriter,Recognition,SheetIndex,PDFNotation,PrintedScore,VectorDecoder,VectorRhythm,VectorSigns,HollowHeads,RasterCurves,ScanEvidence,ScoreAudit}.swift tests/ExercisePage.swift tests/RasterTests.swift tests/PrintedTests.swift -o .build/PrintedTests
.build/PrintedTests
