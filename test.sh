#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .cache .build
compiler=(swiftc -target arm64-apple-macosx14.0 -module-cache-path .cache)
formats=(Sources/Music.swift Sources/Notation.swift Sources/Rhythm.swift Sources/ScorePerformance.swift Sources/ScoreRoute.swift Sources/ScoreTempo.swift Sources/MIDIFile.swift Sources/ScoreCodec.swift Sources/ScoreWriter.swift Sources/MusicLayout.swift)
core=("${formats[@]}" Sources/Studio.swift Sources/Playback.swift Sources/Solfeggio.swift Sources/Performance.swift Sources/FreeFollow.swift Sources/ScoreReading.swift Sources/Insight.swift Sources/MIDI.swift Sources/{PianoDetector,Microphone,Listening}.swift Sources/Local.swift Sources/Recognition.swift Sources/{SheetIndex,PDFNotation,PrintedScore,VectorDecoder,VectorRhythm,VectorSigns,HollowHeads,RasterCurves,ScanEvidence,ScoreAudit}.swift Sources/Library.swift Sources/ImportModel.swift Sources/SymbolIndex.swift Sources/MarkEditing.swift)
core+=(Sources/Mutopia.swift Sources/StudyBooks.swift)
core+=(Sources/{Tonality,Harmony,HarmonyCourse,HarmonyPlayer}.swift Sources/Course*.swift)
"${compiler[@]}" "${formats[@]}" tests/RhythmTests.swift tests/CodecTests.swift -o .build/CodecTests
.build/CodecTests
"${compiler[@]}" "${formats[@]}" Sources/Solfeggio.swift tests/VocalTests.swift -o .build/VocalTests
.build/VocalTests
"${compiler[@]}" "${core[@]}" tests/HarmonyTests.swift tests/ExercisePage.swift tests/ImportSessionTests.swift tests/MutopiaTests.swift tests/ListeningTests.swift tests/PlaybackTests.swift tests/DailyPracticeTests.swift tests/ScoreReadingTests.swift tests/ArticulationTests.swift tests/RouteTests.swift tests/TempoTests.swift tests/ReferenceScoreTests.swift tests/BookTests.swift tests/PreviewTests.swift -o .build/PreviewTests
.build/PreviewTests "$@"
"${compiler[@]}" "${formats[@]}" Sources/Tonality.swift tests/TonalityTests.swift -o .build/TonalityTests
.build/TonalityTests
if [[ " $* " == *" --midi "* ]];then
    "${compiler[@]}" "${core[@]}" tests/MIDITests.swift -o .build/MIDITests
    .build/MIDITests
fi
