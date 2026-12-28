import AVFAudio
import Foundation

@main struct TestHarness {
    static var count = 0
    static func check(_ condition: Bool, _ hint: String) {
        count += 1
        if !condition {
            print("FAIL \(hint)")
            exit(1)
        }
    }
    @MainActor static func main() async throws {
        harmonyExamples()
        await harmonyPlayback()
        for beats in [2, 3, 4] {
            for type in Pattern.allCases {
                let grid = Grid(beats: beats, pattern: type)
                for bpm in [48, 72, 96, 132, 160] {
                    let sec = 60.0 / Double(bpm)
                    var f = Follower(grid: grid)
                    for i in 0..<max(20, grid.slots.count * 4) {
                        let h = f.add(60, (grid.at(i) - grid.at(0)) * sec)
                        check(h.beat == grid.at(i), "\(type) \(i) slot")
                        if i < 3 {
                            check(h.error == nil, "initialization ungraded")
                        } else {
                            check(h.error == 0, "precise \(type) \(bpm)")
                            check(f.bpm == bpm, "tempo \(bpm)")
                        }
                    }
                }
            }
        }
        let compound = Grid(beats: 2, pattern: .triplet, compound: true)
        var six = Follower(grid: compound)
        for i in 0..<24 {
            let h = six.add(60, Double(i) * 0.25)
            check(abs(h.beat - Double(i) / 3) < 0.00001 && (h.error ?? 0) == 0, "6/8 grouping")
        }
        check(
            six.bpm == 80 && compound.signature == "6/8" && compound.quarterUnits == 1.5, "6/8 uses dotted quarters")
        let customSix = Grid(beats: 2, pattern: .custom, custom: [0, 2, 4, 6, 8, 10], compound: true)
        check(zip(compound.slots, customSix.slots).allSatisfy { abs($0 - $1) < 0.00001 }, "compound custom positions")
        var a = Follower()
        for i in 0..<6 { _ = a.add(60, Double(i) * 0.75) }
        let chord = a.add(64, 3.78)
        check(chord.group == 5, "chord clustered")
        let early = a.add(60, 4.39)
        check(early.error == -110 && early.kind == -1, "early onset \(early.error ?? 0)")
        let late = a.add(62, 5.35)
        check(late.kind == 1, "late onset")
        let restart = a.add(64, 10.75)
        check(restart.error == nil && a.bpm == nil, "new phrase")
        var follow = Follower()
        var at = 0.0
        for i in 0..<30 {
            _ = follow.add(60, at)
            at += i < 8 ? 0.75 : 0.63
        }
        check(abs((follow.bpm ?? 0) - 95) < 4, "adjusting to performer \(String(describing:follow.bpm))")
        let flow = Studio()
        flow.audio.disabled = true
        flow.navigate(.score)
        flow.continuous = true
        flow.changeHands(.right)
        flow.armPractice()
        let beginning = flow.now
        func press(_ pitch: Int, _ seconds: Double) {
            flow.keyDown(pitch, at: beginning + seconds, velocity: 92, channel: 1)
            flow.keyUp(pitch, at: beginning + seconds + 0.25)
        }
        press(60, 0)
        press(62, 0.7)
        press(64, 1.4)
        press(67, 2.8)
        check(
            flow.cursor == 5 && flow.omissions.count == 1 && flow.omissions.first?.pitch == 65,
            "skip one at known tempo")
        check(flow.hits.last?.beat == 4 && flow.hits.last?.error == 0, "skipped beat has no timing penalty")
        press(66, 3.5)
        check(
            flow.cursor == 6 && flow.hits.last?.expected == 65 && flow.hits.last?.pitchMiss == true,
            "continuous substitution")
        press(64, 4.2)
        press(62, 4.9)
        check(flow.cursor == 8 && flow.hits.last?.error == 0, "recovery")
        flow.finish()
        let practice = flow.saved[0]
        check(practice.omissions?.first?.beat == 3 && practice.hits.count == 7, "omissions stored separately")
        flow.reset()
        flow.restore(practice)
        check(flow.omissions.count == 1 && flow.practiceBar == 1, "restore continuous take")
        flow.changeHands(.both)
        flow.armPractice()
        press(60, 10)
        press(62, 10.72)
        check(flow.cursor == 2 && flow.omissions.count == 1 && flow.omissions.first?.pitch == 48, "partial chord")
        press(52, 11.44)
        press(64, 11.48)
        check(flow.cursor == 3 && flow.matchedPairs.last?.milliseconds == -40, "legato pair")
        press(65, 12.16)
        press(67, 12.88)
        flow.finish()
        check(flow.omissions.count == 2 && flow.omissions.last?.pitch == 55, "omissions stop at performed portion")
        flow.reset()
        flow.armPractice()
        for (index, step) in flow.steps.enumerated() {
            for (j, n) in step.keys.enumerated() {
                press(n.pitch, 20 + step.beat * 0.65 + Double(j) * 0.008)
            }
            check(flow.cursor == index + 1 && flow.pending.isEmpty, "full continuous sequence \(index)")
        }
        check(
            flow.omissions.isEmpty && flow.summary.percent == 100 && flow.matchedPairs.count == 32,
            "complete two-hand take")
        flow.finish()
        flow.reset()
        flow.changeHands(.right)
        flow.armPractice()
        press(60, 120)
        press(62, 120.72)
        press(64, 121.44)
        press(65, 135)
        check(flow.cursor == 4 && flow.omissions.isEmpty && flow.bpm == nil, "long pause does not advance score")
        flow.halt()
        var repeated = [Hit]()
        for i in 0..<16 {
            var error: Int = 0
            if i % 4 == 1 { error = -81 - i }
            if i == 3 { error = 200 }
            repeated.append(Hit(pitch: 64, time: Double(i), beat: Double(i), error: error, group: i))
        }
        let issue = Insight.timing(Summary(repeated), Grid())
        check(
            issue?.beat == 13 && issue?.message.contains("第 2 拍") == true,
            "recurring issue takes precedence over single outlier")
        check(Insight.timing(Summary(Array(repeated.prefix(5))), Grid()) == nil, "not enough evidence for pattern")
        let lateLeft = [78, 94, 105, 22, 84].enumerated()
            .map { HandPair(beat: Double($0.offset), milliseconds: $0.element) }
        let handIssue = Insight.hands(lateLeft, Grid())
        check(handIssue?.message.contains("左手") == true && handIssue?.beat == 2, "repeated hand issue")
        let model = Studio()
        model.audio.disabled = true
        check(model.example && model.hits.count == 8, "example")
        let exampleIDs = model.hits.map(\.id)
        model.keyDown(60)
        model.keyUp(60)
        check(
            !model.live && model.clock == nil && model.hits.map(\.id) == exampleIDs && model.saved.isEmpty,
            "free playing leaves the rhythm example untouched")
        model.armPractice()
        model.keyDown(60)
        model.keyUp(60)
        check(model.live && model.hits.count == 1 && model.bpm == nil, "replaced demo with real input")
        model.finish()
        check(model.saved.count == 1 && model.panel == nil && !model.practiceArmed, "optional rhythm review")
        model.navigate(.score)
        model.armPractice()
        model.keyDown(62)
        model.keyUp(62)
        check(model.cursor == 0 && model.hits.first?.pitchMiss == true, "wrong pitch")
        model.keyDown(60)
        model.keyUp(60)
        check(model.cursor == 0 && model.needed.count == 1 && model.target?.pitch == 48, "wait for left")
        model.keyDown(48)
        model.keyUp(48)
        check(model.cursor == 1 && model.target?.pitch == 62, "advance two hands")
        check(model.matchedPairs.count == 1, "one pair")
        model.finish()
        model.changeHands(.right)
        model.finish()
        model.loopBar = 2
        model.reset()
        check(model.targetStart == 4 && model.targetEnd == 8 && model.target?.pitch == 67, "bar")
        model.replay(demo: true)
        check(model.events.count == 4 && model.mode == .demo && model.events.first?.time == 0, "demo")
        model.stopReplay()
        check(model.mode == .ready && model.lit.isEmpty, "stop")
        for l in Lesson.library {
            check(l.bass.reduce(0.0) { $0 + $1.length } == l.length, "equal hands duration")
            for hand in Hand.allCases {
                check(
                    l.steps(hand).flatMap(\.keys).allSatisfy { hand.includes($0.hand) && !keyName($0.pitch).isEmpty },
                    "hand range")
            }
        }
        model.changeHands(.left)
        check(model.targetStart == 2 && model.targetEnd == 4, "left-only bar")
        model.replay(demo: true)
        check(model.events.count == 2 && model.events.allSatisfy { $0.hand == .left }, "left demo")
        model.stopReplay()
        model.playOther = true
        model.replay(demo: true)
        check(model.events.count == 6, "both hands cue")
        check(
            model.events.filter { model.guideIDs.contains($0.id) }.map(\.hand) == [.left, .left],
            "left melody without singing accompaniment")
        model.stopReplay()
        model.restore(model.saved.last!)
        check(model.mode == .review && model.hits.count == 1 && model.page == .pulse, "history")
        model.halt()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("KeyflowTest-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let a1 = Studio()
        a1.audio.disabled = true
        a1.startSession(dataAt: url, hardware: false)
        a1.page = .pulse
        a1.reset()
        a1.correction = 12
        a1.transpose = 3
        a1.volume = 0.33
        a1.armPractice()
        let base = a1.now
        func deliver(_ kind: KeyMessage.Kind, _ n: Int, _ v: Int, _ d: Double) {
            a1.inputEvent(KeyMessage(kind: kind, number: n, value: v, channel: 6, time: base + d))
        }
        deliver(.down, 48, 62, 0)
        deliver(.pedal, 64, 127, 0.04)
        deliver(.up, 48, 64, 0.2)
        deliver(.down, 50, 104, 0.72)
        deliver(.pedal, 64, 0, 0.75)
        deliver(.up, 50, 64, 0.96)
        a1.finish()
        a1.shutdown()
        let a2 = Studio()
        a2.audio.disabled = true
        a2.startSession(dataAt: url, hardware: false)
        check(a2.saved.count == 1 && a2.saved[0].pedals.count == 2, "pedal persistence")
        check(
            a2.saved[0].hits[1].pitch == 62 && a2.saved[0].hits[1].velocity == 104
                && a2.saved[0].hits[1].channel == 6, "calibrated MIDI")
        check(abs(a2.saved[0].hits[1].duration - 0.24) < 0.00001, "hardware timestamps")
        check(a2.volume == 0.33 && a2.transpose == 3 && a2.correction == 12, "presets")
        let path = URL(fileURLWithPath: "tests/Fixtures/duet.musicxml")
        let imported = try ScoreCodec.readFile(path)
        let intake = a2.intake
        a2.panel = .importing
        intake.source = path
        intake.startEdit(imported)
        check(intake.selected?.pitch == 48 && intake.draft.parts.count == 91, "edit first")
        intake.modify(pitch: 49)
        check(intake.selected?.pitch == 49, "pitch")
        intake.modify(length: 1.5)
        check(intake.selected?.length == 1.5, "edit duration")
        intake.modify(hand: .right)
        check(intake.selected?.hand == .right, "edit hand")
        intake.modify(beat: 0.5)
        check(intake.selected?.beat == 0.5, "edit beat")
        intake.insert()
        check(intake.draftCount == 92, "insert")
        intake.remove()
        check(intake.draftCount == 91, "remove")
        for _ in 0..<6 { intake.undo() }
        check(intake.draft.parts == imported.parts, "undo up to initial score")
        intake.jump(12)
        check(intake.review.nowBar == 12, "bar review")
        intake.recordingPitch = true
        a2.inputEvent(KeyMessage(kind: .down, number: 42, value: 90, channel: 1, time: a2.now))
        check(intake.selected?.pitch == 54, "keyboard edit uses calibration")
        intake.undo()
        intake.draft.title = "演奏课 · 示例"
        intake.save(a2)
        check(a2.lesson.title == "演奏课 · 示例" && a2.panel == nil && a2.hands == .both, "save & open")
        check(a2.parts.count == 91 && a2.steps.count == 59, "import note groups")
        check(FileManager.default.fileExists(atPath: a2.sourceURL(a2.lesson)!.path), "stored local source")
        a2.selectRange(4, 5)
        a2.replay(demo: true)
        check(a2.events.allSatisfy { $0.beat >= 12 && $0.beat < 20 }, "import demo bounds")
        a2.stopReplay()
        a2.shutdown()
        let a3 = Studio()
        a3.audio.disabled = true
        a3.startSession(dataAt: url, hardware: false)
        check(a3.lesson.id == imported.id && a3.parts == imported.parts, "imported score restoration")
        a3.panel = .importing
        a3.intake.edit(a3.lesson, a3)
        a3.intake.modify(pitch: 50)
        a3.intake.save(a3)
        check(a3.imported.count == 1 && a3.parts.first?.pitch == 50, "in-place correction")
        let missing = Attempt(
            grid: Grid(), lesson: 5, hits: practice.hits, speed: 86, duration: 5, scoreID: UUID().uuidString,
            savedTitle: "Removed")
        a3.restore(missing)
        check(
            a3.page == .pulse && a3.missingScore == "Removed" && a3.hits.count == 7,
            "missing source does not retarget another score")
        a3.shutdown()
        if let i = CommandLine.arguments.firstIndex(of: "--reference"), i + 1 < CommandLine.arguments.count {
            try await checkReferenceScore(CommandLine.arguments[i + 1])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--navigation"), i + 1 < CommandLine.arguments.count {
            try await checkNavigationScore(CommandLine.arguments[i + 1])
        }
        checkPlayback()
        try await checkDailyPractice(url.appendingPathComponent("DailyPractice"))
        try checkBooks(url.appendingPathComponent("BooksPractice"))
        try checkArticulation()
        try checkTempo(url.appendingPathComponent("Tempo"))
        try checkRoutes(url.appendingPathComponent("Orders"))
        try checkListening(url.appendingPathComponent("Listening"))
        try await checkScanSession(url.appendingPathComponent("PrivateTests"))
        try await checkMutopia(url.appendingPathComponent("Mutopia"))
        let dls = URL(
            fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
        if CommandLine.arguments.contains("--sound") {
            let engineTest = PianoSound()
            let voicePeak = try engineTest.testOffline()
            print("Syllable playback peak \(voicePeak)")
            check(voicePeak > 0.001 && voicePeak < 1, "actual audio graph renders syllables")
            // Render to a memory buffer, without changing the machine's output or playing anything.
            for p: UInt8 in [0, 4, 11, 48, 53] {
                let engine = AVAudioEngine()
                let unit = AVAudioUnitSampler()
                let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
                engine.attach(unit)
                engine.connect(unit, to: engine.mainMixerNode, format: format)
                try unit.loadSoundBankInstrument(at: dls, program: p, bankMSB: 0x79, bankLSB: 0)
                try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
                try engine.start()
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
                unit.startNote(60, withVelocity: 92, onChannel: 0)
                var peak: Float = 0
                for _ in 0..<20 {
                    _ = try engine.renderOffline(1024, to: buffer)
                    for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(buffer.floatChannelData![0][i])) }
                }
                unit.stopNote(60, onChannel: 0)
                engine.stop()
                engine.disableManualRenderingMode()
                print("Audio program \(p): peak \(peak)")
                check(peak > 0.00001, "audio \(p)")
            }
        }
        print("PASS \(count) checks")
    }
}
