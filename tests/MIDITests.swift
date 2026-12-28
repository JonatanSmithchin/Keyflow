import AVFAudio
import CoreMIDI
import Foundation

@main struct MIDIProbe {
    @MainActor static func main() {
        let scanner = MIDIInput(automatic: false)
        var events = [KeyMessage]()
        let model = Studio()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KeyflowMIDI-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        model.audio.disabled = true
        model.startSession(dataAt: folder, hardware: false)
        model.navigate(.score)
        model.reset()
        scanner.receive = { batch in
            events.append(contentsOf: batch)
            for e in batch { model.inputEvent(e) }
        }
        scanner.start()
        print(
            "CoreMIDI currently sees \(scanner.sources.count) sources including \(scanner.sources.filter(\.isCasio).count) Casio inputs"
        )
        print("Default audio output available: \(OutputDevice.current().name != "Mac 系统输出")")
        let stamp = mach_absolute_time()
        let owner = scanner.client
        var src = MIDIEndpointRef()
        precondition(owner != 0)
        precondition(MIDISourceCreateWithProtocol(owner, "Keyflow internal test" as CFString, ._1_0, &src) == 0)
        defer {
            if src != 0 { MIDIEndpointDispose(src) }
            scanner.stop()
        }
        _ = MIDIObjectSetIntegerProperty(src, kMIDIPropertyPrivate, 1)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        let source = MIDIEndpoint(src)
        // A setup notification can rescan sources between two sends. Private
        // endpoints can disappear from public enumeration even for the owner.
        // Keep this test connected only to the endpoint it created.
        scanner.preferred = source.id
        scanner.onState = { [weak scanner] available, active, error in
            if active == nil, error == nil, !available.contains(where: { $0.ref == source.ref }) {
                scanner?.attach(source)
            }
        }
        scanner.scan()
        guard scanner.live?.ref == src else {
            print(
                "Private endpoint invisible. ref \(src), id \(MIDIEndpoint(src).id), count \(scanner.sources.count)")
            exit(2)
        }
        let bench = Studio()
        bench.audio.disabled = true
        bench.open(.device)
        bench.inputChanged([source], live: source, error: nil)
        precondition(bench.connected != nil && bench.signal.received == 0 && bench.lastInput == nil)
        precondition(bench.monitorStatus == "监听开启")
        precondition(!source.isCasio)
        precondition(MIDIEndpoint.matchesCasio(["CT–S 300"]) && MIDIEndpoint.matchesCasio(["CASIO USB-MIDI"]))
        precondition(!MIDIEndpoint.matchesCasio(["USB MIDI Controller", "IAC Driver"]))
        let internalOutput = OutputDevice(name: "Output", wireless: false, id: 74, source: 0x6973_706B, terminal: 769)
        let phones = OutputDevice(name: "Output", wireless: false, id: 74, source: 0x6864_706E, terminal: 770)
        let otherPhones = OutputDevice(name: "Output", wireless: false, id: 75, source: 0x6864_706E, terminal: 770)
        precondition(internalOutput.isSpeaker && !internalOutput.isHeadphones)
        precondition(phones.isHeadphones && !phones.isSpeaker)
        bench.output = internalOutput
        bench.updateOutput(phones)
        precondition(bench.routePaused && bench.monitorStatus == "等待确认")
        precondition(!bench.confirmOutput(internalOutput) && bench.routePaused)
        precondition(bench.confirmOutput(internalOutput) && !bench.routePaused)
        bench.updateOutput(phones)
        precondition(bench.confirmOutput(phones))
        bench.updateOutput(otherPhones)
        precondition(bench.routePaused && !bench.confirmOutput(phones))
        bench.monitoring = false
        precondition(bench.monitorStatus == "监听关闭")
        precondition(!bench.confirmOutput(OutputDevice(name: "Unknown", wireless: false)))
        bench.monitoring = true
        func deliver(_ kind: KeyMessage.Kind, _ key: Int, _ value: Int, _ ch: Int = 1) {
            bench.inputEvent(KeyMessage(kind: kind, number: key, value: value, channel: ch, time: bench.now))
        }
        bench.setInputChannel(2)
        deliver(.down, 60, 84)
        precondition(bench.filteredChannel == 1 && bench.testKeys.isEmpty && bench.signal.received == 0)
        bench.setInputChannel(0)
        precondition(bench.filteredChannel == nil)
        deliver(.down, 60, 84)
        deliver(.down, 64, 66)
        deliver(.pedal, 64, 127)
        precondition(bench.testKeys == [60, 64] && bench.pedalDown && bench.signal.pedalPressed)
        deliver(.up, 60, 0)
        deliver(.up, 64, 0)
        deliver(.pedal, 64, 0)
        precondition(bench.signal.received == 2 && bench.signal.released == 2 && bench.signal.pedalReleased)
        precondition(!bench.live && bench.saved.isEmpty && bench.testKeys.isEmpty)
        bench.calibrating = true
        deliver(.down, 48, 100)
        precondition(bench.correction == 12 && !bench.calibrating && bench.testKeys == [60])
        deliver(.up, 48, 0)
        bench.calibrating = true
        deliver(.down, 103, 30)
        precondition(!bench.calibrating && bench.calibrationProblem != nil && bench.correction == 12)
        bench.inputChanged([], live: nil, error: nil)
        precondition(bench.testKeys.isEmpty && bench.lastInput == nil && bench.calibrationProblem == nil)
        bench.inputChanged([source], live: source, error: nil)
        precondition(bench.signal.received == 0 && !bench.signal.pedalPressed)
        bench.panel = nil
        deliver(.down, 48, 96)
        deliver(.pedal, 64, 127)
        precondition(bench.freeKeys == [60] && bench.pedalDown && !bench.live)
        bench.inputChanged([], live: nil, error: nil)
        precondition(bench.freeKeys.isEmpty && !bench.pedalDown && bench.saved.isEmpty)
        bench.shutdown()
        print(
            "PASS input diagnostics, calibration, replug reset, channel conflict, silent test, headphone swap and race"
        )
        var list = MIDIEventList()
        var ptr = MIDIEventListInit(&list, ._1_0)
        let pairs = [MIDI1UPNoteOn(0, 5, 48, 72), MIDI1UPNoteOn(0, 5, 60, 94), MIDI1UPControlChange(0, 5, 64, 127)]
        ptr = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, ptr, stamp, pairs.count, pairs)
        let off = [
            MIDI1UPNoteOff(0, 5, 48, 64), MIDI1UPNoteOn(0, 5, 60, 0), MIDI1UPControlChange(0, 5, 64, 0),
            MIDI1UPControlChange(0, 5, 123, 0),
        ]
        ptr = MIDIEventListAdd(
            &list, MemoryLayout<MIDIEventList>.size, ptr, stamp + AVAudioTime.hostTime(forSeconds: 0.120), off.count,
            off)
        let unpacked = KeyMessage.messages(&list)
        precondition(unpacked.count == 7)
        model.armPractice()
        precondition(MIDIReceivedEventList(src, &list) == noErr)
        let until = Date(timeIntervalSinceNow: 1.5)
        while events.count < 7 && Date() < until { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.025)) }
        print("Delivered \(events.count) channel voice events")
        precondition(events.count == 7)
        precondition(events[0].number == 48 && events[0].value == 72 && events[0].channel == 6)
        precondition(events[1].number == 60 && events[1].value == 94)
        precondition(events[2].kind == .pedal && events[2].value == 127)
        precondition(events[3].kind == .up && events[4].kind == .up)
        precondition(events[5].value == 0 && events[6].kind == .allOff)
        precondition(abs(events[3].time - events[0].time - 0.120) < 0.0001)
        precondition(model.live && model.cursor == 1 && model.held.isEmpty)
        precondition(model.matchedPairs.count == 1 && model.matchedPairs.first?.milliseconds == 0)
        model.finish(report: false)
        precondition(model.saved.count == 1 && model.saved[0].pedals.count == 2)
        let recorded = model.saved[0]
        precondition(recorded.hits[0].hand == .left && recorded.hits[1].hand == .right)
        precondition(abs(recorded.hits[1].duration - 0.120) < 0.0001 && recorded.hits[0].velocity == 72)
        let midi = MIDIFile.performance(recorded)
        precondition(midi.range(of: Data([0x95, 48, 72])) != nil && midi.range(of: Data([0x95, 60, 94])) != nil)
        precondition(midi.range(of: Data([0xb5, 64, 127])) != nil && midi.range(of: Data([0xb5, 64, 0])) != nil)

        // Leave the lesson between the attack and the release from the same private endpoint.
        func send(_ packet: [UInt32], line: UInt = #line) {
            precondition(
                scanner.live?.ref == src, "port disconnected before line \(line), \(scanner.sources.count) visible")
            let expected = events.count + packet.count
            var batch = MIDIEventList()
            let head = MIDIEventListInit(&batch, ._1_0)
            _ = MIDIEventListAdd(
                &batch, MemoryLayout<MIDIEventList>.size, head, mach_absolute_time(), packet.count, packet)
            precondition(KeyMessage.messages(&batch).count == packet.count)
            precondition(MIDIReceivedEventList(src, &batch) == noErr)
            let limit = Date(timeIntervalSinceNow: 1.5)
            while events.count < expected && Date() < limit {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.025))
            }
            precondition(
                events.count == expected,
                "line \(line) received \(events.count) of \(expected), connected \(scanner.live?.ref == src)")
        }
        send(pairs)
        precondition(model.freeKeys == [48, 60] && model.pedalDown && !model.live && !model.practiceArmed)
        send(off)
        precondition(model.freeKeys.isEmpty && !model.pedalDown && model.panel == nil)
        precondition(model.saved.map(\.id) == [recorded.id] && model.hits.map(\.id) == recorded.hits.map(\.id))
        print("PASS unarmed private MIDI chord and pedal leave the recorded take untouched")
        model.studyHarmony()
        model.harmonyPlayer.play(HarmonyExercise(key: HarmonyExercise.cMajor).pair(for: 1), on: model)
        precondition(model.harmonyPlayer.index == 1)
        send(pairs)
        precondition(model.testKeys == [48, 60] && !model.pedalDown && model.harmonyPlayer.index == nil)
        model.leaveHarmony()
        send(off)
        precondition(!model.live && model.testKeys.isEmpty && !model.pedalDown && model.held.isEmpty)
        precondition(model.saved.map(\.id) == [recorded.id] && model.hits.map(\.id) == recorded.hits.map(\.id))
        print("PASS private MIDI chord audition, late releases and pedal leave the take untouched")
        model.booksDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("docs/Books")
        model.browseBooks()
        let firstKeys = [MIDI1UPNoteOn(0, 5, 60, 80), MIDI1UPNoteOn(0, 5, 72, 90)]
        let releases = [MIDI1UPNoteOff(0, 5, 60, 0), MIDI1UPNoteOff(0, 5, 72, 0)]
        send(firstKeys)
        send(releases)
        precondition(model.browsingBooks && !model.live && model.freeKeys.isEmpty)
        model.practiceExercise(1)
        send(firstKeys)
        send(releases)
        precondition(model.freeStepIndex == 0 && model.freePlay && model.saved.count == 1)
        model.armPractice()
        send(firstKeys)
        send(releases)
        precondition(model.live && model.cursor == 1 && model.held.isEmpty)
        precondition(model.matchedPairs.count == 1 && model.matchedPairs.first?.milliseconds == 0)
        model.finish()
        precondition(model.saved.count == 2 && model.saved.first?.scoreID == Czerny599.id(1))
        print("PASS private CoreMIDI events from Books through free play to two-hand Czerny practice")
        model.shutdown()
        let reopened = Studio()
        reopened.audio.disabled = true
        reopened.booksDirectory = model.booksDirectory
        reopened.startSession(dataAt: folder, hardware: false)
        precondition(reopened.saved.count == 2 && reopened.saved.allSatisfy { $0.hits.count == 2 })
        reopened.restore(reopened.saved.first { $0.scoreID == Czerny599.id(1) }!)
        precondition(reopened.currentExercise == 1 && reopened.originalURL != nil && reopened.matchedPairs.count == 1)
        reopened.restore(reopened.saved.first { $0.id == recorded.id }!)
        precondition(reopened.cursor == 1 && reopened.matchedPairs.count == 1)
        reopened.shutdown()
        print("PASS private source → actual two-hand tracker → local storage → MIDI export → reopen")
        scanner.onState = nil
        MIDIEndpointDispose(src)
        src = 0
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.45))
        let auto = scanner.live == nil
        scanner.scan()
        precondition(scanner.live == nil)
        print("Private source signalled removal: \(auto)")
        print(
            "PASS virtual private source, 2 UMP packets, velocity, channel, sustain, note-off variants, CC123, hot disconnect, timestamps"
        )
    }
}
