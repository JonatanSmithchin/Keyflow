import AppKit
import Combine
import Foundation

private struct Settings: Codable {
    var volume: Double
    var patch: Int
    var monitoring: Bool
    var grid: Grid
    var style: ScoreStyle
    var hands: Hand
    var expanded: Bool
    var fullKeys: Bool
    var measures: Int
    var labels: Bool
    var humming: Bool
    var guide: GuideStyle?
    var other: Bool
    var tempo: Int
    var practiceSpeeds: [String: Int]?
    var page: Page
    var lesson: String
    var loopBar: Int?
    var throughBar: Int?
    var preferred: Int32?
    var channel: Int
    var correction: Int
    var transpose: Int
    var continuous: Bool?
    var freeFollowEnabled: Bool?
    var originalRows: Int?
    // Keep the old on/off key so earlier installations reopen in reading mode.
    var threeRows: Bool?
    var readingRows: Int?
    var enlargeCurrentRow: Bool?
    var harmonyBookmark: String?
    var bookSelection: String?
    var bookNumber: Int?
    var bookLessons: [String: String]?
}
@MainActor extension Studio {
    func show(_ text: String, seconds: Double = 4.0) {
        banner = text
        warningToken = UUID()
        let token = warningToken
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.warningToken == token else { return }
            self.banner = nil
        }
    }
    func startSession(dataAt: URL? = nil, hardware: Bool = true) {
        opening = true
        let root =
            dataAt
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Keyflow", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for sub in ["Practice", "Scores", "Sources"] {
                try FileManager.default.createDirectory(
                    at: root.appendingPathComponent(sub), withIntermediateDirectories: true)
            }
            folder = root
            imported = readItems("Scores", as: Lesson.self).filter { $0.sane }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            saved = readItems("Practice", as: Attempt.self).filter { !$0.hits.isEmpty && $0.grid.beats > 0 }
                .sorted { $0.date > $1.date }
            if let data = try? Data(contentsOf: root.appendingPathComponent("settings.json")),
                let s = try? JSONDecoder().decode(Settings.self, from: data)
            {
                volume = cap(s.volume, 0, 1)
                patch = cap(s.patch, 0, 127)
                monitoring = s.monitoring
                grid = s.grid
                grid.beats = grid.isCompound ? 2 : cap(s.grid.beats, 2, 4)
                grid.writtenUnit = nil
                style = s.style
                largeScore = s.expanded
                fullKeys = s.fullKeys
                measuresPerRow = cap(s.measures, 2, 6)
                continuous = s.continuous ?? false
                freeFollowEnabled = s.freeFollowEnabled ?? true
                originalRows = s.originalRows.map { cap($0, 1, Self.readingChoices.upperBound) }
                if let rows = s.readingRows { selectReadingRows(rows) }
                enlargeCurrentRow = s.enlargeCurrentRow ?? false
                labels = s.labels
                guide = s.guide ?? (s.humming ? .hum : .off)
                playOther = s.other
                page = s.page == .history ? .score : s.page
                preferred = s.preferred
                channel = cap(s.channel, 0, 16)
                correction = cap(s.correction, -36, 36)
                transpose = cap(s.transpose, -12, 12)
                lessonIndex = library.firstIndex(where: { $0.id == s.lesson }) ?? 0
                if style == .original && originalURL == nil { style = .staff }
                focus = s.threeRows == true && page == .score && style.usesScoreRows
                bookSelection = s.bookSelection.flatMap(StudyBook.init(rawValue:)) ?? .czerny
                if let n = s.bookNumber, Czerny599.numbers.contains(n) { bookNumber = n }
                bookLessons = s.bookLessons ?? [:]
                if let bookmark = s.harmonyBookmark,
                    let unit = HarmonyUnit.allCases.first(where: { $0.id == bookmark })
                {
                    harmonyUnit = unit
                }
                hands = allowedHands.contains(s.hands) ? s.hands : allowedHands.first ?? .both
                practiceSpeeds = (s.practiceSpeeds ?? [:]).filter { (25...240).contains($0.value) }
                if lesson.id == s.lesson {
                    tempo = cap(s.tempo, 25, 240)
                    if tempo != lesson.tempo { practiceSpeeds[lesson.id] = tempo }
                    if hands == s.hands { restoreRange(s.loopBar, through: s.throughBar) }
                } else {
                    tempo = practiceSpeeds[lesson.id] ?? lesson.tempo
                }
            } else {
                page = .score
            }
        } catch { storageError = "无法打开本机练习目录。仍可试弹，但暂时无法保存。" }
        reset()
        opening = false
        if hardware { prepareInput() }
        saveMonitor = objectWillChange.debounce(for: .seconds(0.8), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.persist() }
    }
    func readItems<T: Decodable>(_ sub: String, as: T.Type) -> [T] {
        guard let dir = folder?.appendingPathComponent(sub),
            let urls = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        else { return [] }
        return urls.filter { $0.pathExtension == "json" }
            .compactMap { url in
                guard let raw = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                return try? JSONDecoder().decode(T.self, from: raw)
            }
    }
    private func writeJSON<T: Encodable>(_ value: T, at sub: String) {
        guard let url = folder?.appendingPathComponent(sub) else { return }
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            let data = try enc.encode(value)
            if let old = try? Data(contentsOf: url), old == data { return }
            try data.write(to: url, options: .atomic)
        } catch {
            let text = "本机保存未完成，请检查磁盘空间与应用权限。"
            if storageError != text { storageError = text }
        }
    }
    func persist() {
        guard !opening, folder != nil else { return }
        let prefs = Settings(
            volume: volume, patch: patch, monitoring: monitoring, grid: grid, style: style, hands: hands,
            expanded: largeScore, fullKeys: fullKeys, measures: measuresPerRow, labels: labels,
            humming: guide != .off, guide: guide, other: playOther, tempo: tempo, practiceSpeeds: practiceSpeeds,
            page: page, lesson: lesson.id, loopBar: loopBar, throughBar: throughBar,
            preferred: preferred, channel: channel, correction: correction, transpose: transpose,
            continuous: continuous, freeFollowEnabled: freeFollowEnabled, originalRows: originalRows,
            threeRows: readingScore, readingRows: readingRows, enlargeCurrentRow: enlargeCurrentRow,
            harmonyBookmark: harmonyUnit.id, bookSelection: bookSelection.rawValue, bookNumber: bookNumber,
            bookLessons: bookLessons)
        writeJSON(prefs, at: "settings.json")
    }
    func saveAttempt(_ a: Attempt) {
        writeJSON(a, at: "Practice/\(a.id.uuidString).json")
    }
    func removeAttempt(_ a: Attempt) {
        if let url = folder?.appendingPathComponent("Practice/\(a.id.uuidString).json"),
            FileManager.default.fileExists(atPath: url.path)
        {
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch {
                storageError = "未能移到废纸篓，记录仍然保留。"
                return
            }
        }
        saved.removeAll { $0.id == a.id }
    }
    func shutdown() {
        guard !closing else { return }
        closing = true
        if harmonyActive { clearHarmonyInput() }
        closeMicrophone()
        intake.endSession()
        if live { finish(report: false) }
        outputWatcher.stop()
        routeTimer?.invalidate()
        saveMonitor?.cancel()
        input.stop()
        halt()
        persist()
    }
    func prepareInput() {
        output = OutputDevice.current()
        input.preferred = preferred
        input.onState = { [weak self] sources, live, error in
            self?.inputChanged(sources, live: live, error: error)
        }
        input.receive = { [weak self] batch in
            guard let self, !self.closing else { return }
            for event in batch { self.inputEvent(event) }
        }
        input.start()
        outputWatcher.start { [weak self] in self?.outputChanged() }
        routeTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.closing else { return }
                self.outputChanged()
                // USB hubs sometimes wake after the initial CoreMIDI notification.
                if self.panel == .device {
                    self.input.start()
                    self.refreshUSB()
                }
            }
        }
    }
    func refreshUSB() {
        guard panel == .device else { return }
        let detected = connected == nil ? PianoUSB.detected() : nil
        if usbVisible != detected { usbVisible = detected }
    }
    func inputChanged(_ sources: [MIDIEndpoint], live next: MIDIEndpoint?, error: String?) {
        let old = connected
        if old != next {
            if harmonyActive { clearHarmonyInput() }
            if next != nil && mic.enabled { endListening() }
            if next != nil && panel == .microphone { panel = .device }
            if old != nil {
                let wasPlaying = live
                if panel == .importing { intake.recordingPitch = false }
                if wasPlaying { finish(report: false) }
                cancelPractice()
                clearFreeKeys()
                audio.silence()
                playedOnMIDI = []
                if next == nil {
                    show(wasPlaying && storageError == nil ? "琴已断开。刚才弹奏的部分已保存。" : "琴已断开，重新接好后会自动寻找。")
                }
            }
            signal = PianoSignal()
            testKeys = []
            pedalDown = false
            calibrationProblem = nil
            calibrating = false
            connected = next
            refreshUSB()
            if let next {
                if monitoring && !routePaused { prepareSound() }
                show("已接入 \(next.name)。只听 Mac 时，请把琴身音量旋钮调到最低。")
            }
        }
        if midiSources != sources { midiSources = sources }
        if midiProblem != error { midiProblem = error }
    }
    func setInputChannel(_ newValue: Int) {
        guard newValue != channel else { return }
        clearFreeKeys()
        audio.silence()
        testKeys = []
        pedalDown = false
        signal = PianoSignal()
        channel = newValue
    }
    func prepareSound() {
        audio.setup()
        audioProblem = audio.lastError
        if pedalDown && monitoring && !routePaused { audio.pedal(true) }
    }
    func outputChanged() { updateOutput(OutputDevice.current()) }
    func updateOutput(_ new: OutputDevice) {
        guard output != new else { return }
        output = new
        routePaused = true
        clearFreeKeys()
        if harmonyActive { clearHarmonyInput() }
        audio.suspend()
        if playing { stopReplay() }
        if panel == .importing { intake.stop(self) }
    }
    @discardableResult func useOutput() -> Bool {
        // Never accept a different route from the one shown on the button.
        confirmOutput(OutputDevice.current())
    }
    @discardableResult func confirmOutput(_ current: OutputDevice) -> Bool {
        guard current == output, current.id != 0 else {
            updateOutput(current)
            routePaused = true
            if current.id == 0 { audioProblem = "暂时没有可用的声音输出。" }
            return false
        }
        routePaused = false
        prepareSound()
        return audioProblem == nil
    }
    func setPedal(_ down: Bool, at time: Double) {
        guard down != pedalDown else { return }
        pedalDown = down
        if !routePaused && monitoring { audio.pedal(down) }
        if live {
            pedals.append(Pedal(time: max(0, time - liveStart), down: down))
            if !down && repeatsSelection { scheduleScoreEnd() }
        }
    }
    func inputEvent(_ e: KeyMessage) {
        guard channel == 0 || e.channel == channel || calibrating else {
            if e.kind == .down { signal.observe(e, accepted: false) }
            return
        }
        signal.observe(e)
        if e.kind == .allOff {
            if harmonyActive { clearHarmonyInput() }
            if panel == .importing { intake.endPitchGroup() }
            clearFreeKeys()
            for p in Array(playedOnMIDI) { keyUp(p, at: e.time) }
            testKeys = []
            setPedal(false, at: e.time)
            audio.silence()
            return
        }
        if e.kind == .controllers {
            setPedal(false, at: e.time)
            return
        }
        if e.kind == .pedal {
            if harmonyActive || (browsingBooks && panel == nil) { return }
            if panel == nil || panel == .device || panel == .settings { setPedal(e.value >= 64, at: e.time) }
            return
        }
        if e.kind == .down && panel == .device && calibrating {
            let adjust = 60 - e.number
            if abs(adjust) <= 36 {
                correction = adjust
                channel = 0
                audio.silence()
                testKeys = []
                pedalDown = false
                calibrationProblem = nil
            } else {
                calibrationProblem = "偏移过大，请确认按下的是中央 C。"
            }
            calibrating = false
        }
        let pitch = e.number + correction
        guard (0...127).contains(pitch) else { return }
        if panel == .importing && intake.recordingPitch {
            intake.editPitch(pitch, event: e, on: self)
            return
        }
        // Free MIDI audition on the example keyboard. Held common tones survive
        // a change of voicing. A real attack takes over from automatic playback.
        if harmonyActive {
            if e.kind == .up {
                releaseHarmonyKey(pitch, from: .midi)
            } else {
                playHarmonyKey(pitch, from: .midi, velocity: e.value)
            }
            return
        }
        if e.kind == .up {
            if testKeys.remove(pitch) != nil { audio.release(pitch) }
            if playedOnMIDI.contains(pitch) || freeMIDIKeys.contains(pitch) {
                keyUp(pitch, at: e.time, fromMIDI: true)
            }
            return
        }
        if panel == .device || panel == .settings {
            testKeys.insert(pitch)
            if monitoring && !routePaused {
                audio.note(pitch, velocity: UInt8(e.value))
                audioProblem = audio.lastError
            }
        } else if panel == nil && page != .history {
            if playedOnMIDI.contains(pitch) || freeMIDIKeys.contains(pitch) {
                keyUp(pitch, at: e.time, fromMIDI: true)
            }
            let wasDown = !playing && pedalDown
            keyDown(pitch, at: e.time, velocity: e.value, channel: e.channel)
            if wasDown && !pedalDown { setPedal(true, at: e.time) }
        }
    }
}
