import AVFAudio
import Combine
import SwiftUI

// Local playback only. The optional microphone listener is a separate, user-initiated session.
final class PianoSound {
    private lazy var engine = AVAudioEngine()
    private lazy var piano = AVAudioUnitSampler()
    private lazy var voice = AVAudioUnitSampler()
    private lazy var namesPlayer = AVAudioPlayerNode()
    private var namesConnected = false
    private var cache = [Int: AVAudioPCMBuffer]()
    private var cacheFrames = 0
    private let dls = URL(
        fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
    private var prepared = false
    private var attached = false
    private var sounds = Set<Int>()
    var volume: Double = 0.48 { didSet { if prepared { engine.mainMixerNode.outputVolume = Float(volume) } } }
    var program = 0
    var shift = 0
    var outputLatency: Int? { prepared ? Int((engine.outputNode.presentationLatency * 1000).rounded()) : nil }
    func pedal(_ down: Bool) {
        guard prepared else { return }
        piano.sendController(64, withValue: down ? 127 : 0, onChannel: 0)
    }
    var disabled = false
    var lastError: String?
    func testOffline() throws -> Float {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        defer {
            silence()
            engine.stop()
            engine.disableManualRenderingMode()
        }
        setup()
        guard prepared, engine.isRunning else { throw ScoreFailure("无法启动离线声音测试。") }
        speak(62, 0.4)
        let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
        var maxLevel: Float = 0
        for _ in 0..<23 {
            _ = try engine.renderOffline(1024, to: output)
            for i in 0..<Int(output.frameLength) { maxLevel = max(maxLevel, abs(output.floatChannelData![0][i])) }
        }
        return maxLevel
    }
    func setup() {
        guard !disabled else { return }
        do {
            if !prepared {
                if !attached {
                    for unit in [piano, voice] {
                        engine.attach(unit)
                        engine.connect(unit, to: engine.mainMixerNode, format: nil)
                    }
                    engine.attach(namesPlayer)
                    engine.connect(namesPlayer, to: engine.mainMixerNode, format: Solfeggio.format)
                    namesPlayer.volume = 0.58
                    namesConnected = true
                    attached = true
                }
                try loadVoice()
                try voice.loadSoundBankInstrument(at: dls, program: 53, bankMSB: 0x79, bankLSB: 0)
                engine.mainMixerNode.outputVolume = Float(volume)
                engine.prepare()
                prepared = true
            }
            if !engine.isRunning { try engine.start() }
            lastError = nil
        } catch {
            lastError = "声音未就绪，请检查 Mac 的声音输出。"
            print(error)
        }
    }
    private func loadVoice() throws {
        try piano.loadSoundBankInstrument(at: dls, program: UInt8(program), bankMSB: 0x79, bankLSB: 0)
    }
    func instrument(_ p: Int) {
        silence()
        program = p
        if prepared { try? loadVoice() }
    }
    func note(_ p: Int, velocity: UInt8 = 85, sing: Bool = false) {
        guard !disabled else { return }
        setup()
        guard prepared, engine.isRunning else { return }
        let key = UInt8(cap(p + shift, 0, 127))
        piano.startNote(key, withVelocity: velocity, onChannel: 0)
        if sing { voice.startNote(key, withVelocity: 65, onChannel: 0) }
        sounds.insert(p)
    }
    func speak(_ p: Int, _ seconds: Double) {
        guard !disabled, namesConnected, prepared, engine.isRunning else { return }
        let pitch = Solfeggio.sungPitch(cap(p + shift, 0, 127))
        let length = cap(Int((seconds * 200).rounded()), 17, 560)
        let key = pitch * 1024 + length
        if cache[key] == nil {
            guard let sample = Solfeggio.buffer(pitch, seconds: Double(length) / 200) else { return }
            if cacheFrames > 3_000_000 {
                cache.removeAll()
                cacheFrames = 0
            }
            cache[key] = sample
            cacheFrames += Int(sample.frameLength)
        }
        if let sample = cache[key] {
            namesPlayer.scheduleBuffer(sample, at: nil, options: .interrupts)
            if !namesPlayer.isPlaying { namesPlayer.play() }
        }
    }
    func stopGuide() {
        guard prepared else { return }
        if namesConnected && namesPlayer.isPlaying { namesPlayer.stop() }
        voice.sendController(123, withValue: 0, onChannel: 0)
    }
    func release(_ p: Int) {
        guard prepared else { return }
        let key = UInt8(cap(p + shift, 0, 127))
        piano.stopNote(key, onChannel: 0)
        voice.stopNote(key, onChannel: 0)
        sounds.remove(p)
    }
    func silence() {
        pedal(false)
        stopGuide()
        for n in Array(sounds) { release(n) }
        if prepared {
            piano.sendController(123, withValue: 0, onChannel: 0)
            voice.sendController(123, withValue: 0, onChannel: 0)
        }
    }
    func suspend() {
        silence()
        if prepared && !disabled && engine.isRunning { engine.stop() }
    }
    func test() {
        note(64, velocity: 68)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.release(64) }
    }
}

enum Panel {
    case rhythm, device, microphone, settings, report, lessons, help, importing, range
    case takeTonality
    case harmony
}
enum GuideStyle: String, CaseIterable, Codable {
    case off = "仅乐器"
    case hum = "哼唱"
    case names = "唱名"
}
enum ScoreStyle: String, CaseIterable, Codable {
    case staff = "五线谱"
    case original = "原谱"
    case number = "简谱"
    case roll = "落键"
    case tonality = "调性分析"
    var usesScoreRows: Bool { self != .roll && self != .tonality }
}

@MainActor final class Studio: ObservableObject {
    lazy var intake = ImportModel()
    @Published var mic = ListeningState()
    private(set) var micChoices = [ListeningPassage]()
    var micInForeground: () -> Bool = { true }
    lazy var micSource: any MicSource = Microphone()
    @Published var page = Page.pulse
    @Published var mode = SessionMode.example
    @Published private(set) var practiceArmed = false
    @Published private(set) var freeLocalKeys = Set<Int>()
    @Published private(set) var freeMIDIKeys = Set<Int>()
    var freeKeys: Set<Int> { freeLocalKeys.union(freeMIDIKeys) }
    var freePlay: Bool {
        page != .history && panel == nil && !inStudy && !live && !playing && !practiceArmed && !mic.armed
    }
    @Published var freeFollowEnabled = true {
        didSet { if !freeFollowEnabled { resetFreePosition() } }
    }
    @Published private(set) var freeStepIndex: Int?
    private var freeFollower: FreeScoreFollower?
    private var followedTop: Int?
    private func resetFreePosition() {
        freeFollower = nil
        followedTop = nil
        if freeStepIndex != nil { freeStepIndex = nil }
    }
    func relocateFreeScore() {
        guard freePlay, page == .score, freeFollowEnabled, isScoreAvailable else { return }
        manualTop = nil
        resetFreePosition()
        freeFollower = FreeScoreFollower(
            steps: steps[targetStart..<targetEnd], meter: lesson.meter, startAtOpening: false)
        banner = nil
    }

    private func followFreeKey(_ pitch: Int, at time: Double) {
        guard page == .score, freeFollowEnabled else { return }
        let start = targetStart
        let end = targetEnd
        guard start < end else { return }
        if freeFollower == nil { freeFollower = FreeScoreFollower(steps: steps[start..<end], meter: lesson.meter) }
        let window = visibleSearchWindow(start..<end)
        guard let match = freeFollower?.locate(pitch, at: time, current: freeStepIndex, window: window),
            match != freeStepIndex || window != nil
        else { return }
        if style.usesScoreRows {
            let bar = Int(steps[match].beat) / lesson.meter + 1
            let line = scoreRow(bar: bar)
            let previous = scoreRow(bar: nowBar)
            let top = viewportTop(line: previous, rows: scoreRowCount, visible: visibleRows)
            // Normally turn one line at a time. A local correction within the
            // visible page should not send the whole page backwards.
            let nextTop = automaticTop(line: line, visible: visibleRows)
            if manualTop != nil && (top..<(top + visibleRows)).contains(line) {
                followedTop = top
            } else if freeStepIndex != nil && (top..<(top + visibleRows)).contains(previous)
                && abs(line - previous) <= 1
            {
                followedTop = line > previous ? min(top + 1, max(top, nextTop)) : min(top, line)
            } else if (top..<(top + visibleRows)).contains(line) && line <= previous {
                followedTop = top
            } else {
                followedTop = nextTop
            }
        }
        freeStepIndex = match
        if manualTop != nil { manualTop = nil }
    }
    private func visibleSearchWindow(_ range: Range<Int>) -> Range<Int>? {
        guard manualTop != nil, style.usesScoreRows else { return nil }
        let top = viewportTop(line: 0, rows: scoreRowCount, visible: visibleRows)
        let first: Int
        let last: Int
        if style == .original, let lines = lesson.systems, lines.indices.contains(top) {
            first = lines[top].measures.first?.bar ?? startBar
            last = lines[min(lines.count - 1, top + visibleRows - 1)].measures.last?.bar ?? endBar
        } else {
            first = top * measuresPerRow + 1
            last = (top + visibleRows) * measuresPerRow
        }
        let a = stepIndex(at: Double((first - 1) * lesson.meter))
        let b = stepIndex(at: Double(last * lesson.meter))
        return (a..<max(a, b)).clamped(to: range)
    }
    private(set) var tonalitySession = UUID()
    let harmonyPlayer = HarmonyPlayer()
    private(set) var harmonyContext: HarmonyContext?
    // Keep the underlying practice page, cursor, take and saved preferences intact.
    private enum Study { case harmony, books }
    @Published private var study: Study?
    var studyingHarmony: Bool { study == .harmony }
    var browsingBooks: Bool { study == .books }
    var inStudy: Bool { study != nil }
    var booksDirectory = Bundle.main.resourceURL?.appendingPathComponent("Books")
    @Published var bookSelection = StudyBook.czerny
    @Published var bookNumber = 1
    @Published var bookPage: Int?
    @Published var bookProblem: String?
    var bookLessons: [String: String] = [:]
    @Published var harmonyReading = false
    @Published var harmonyUnit = HarmonyUnit.first {
        didSet {
            bookLessons[harmonyUnit.book.rawValue] = harmonyUnit.id
            if studyingHarmony { bookSelection = .volume(harmonyUnit.book) }
        }
    }
    @Published var harmonyHardFirst = false
    @Published var harmonyReview = false
    private var returnToReport = false
    var harmonyActive: Bool { panel == .harmony || (studyingHarmony && panel == nil) }
    var canStudy: Bool { !live && !mic.enabled && !mic.armed && !closing }

    func studyHarmony() { enterStudy(.harmony) }
    func browseBooks() { enterStudy(.books) }

    private func enterStudy(_ destination: Study) {
        guard canStudy, study != destination, panel == nil else { return }
        if playing { stopReplay() }
        if !inStudy {
            returnToReport = panel == .report
            if returnToReport { panel = nil }
        }
        guard panel == nil else { return }
        if studyingHarmony {
            clearHarmonyInput()
            harmonyReading = false
            harmonyReview = false
        }
        cancelPractice()
        clearFreeKeys()
        audio.silence()
        pedalDown = false
        bookProblem = nil
        bookPage = nil
        study = destination
    }

    func selectHarmonyLesson(_ unit: HarmonyUnit, read: Bool = false) {
        if unit != harmonyUnit { harmonyReview = false }
        if unit != harmonyUnit || read || harmonyReading {
            clearHarmonyInput()
        } else {
            // Adjacent steps can ask the player to hold one note while adding another.
            harmonyPlayer.stop()
        }
        harmonyUnit = unit
        harmonyReading = read
    }

    func leaveHarmony() {
        guard studyingHarmony else { return }
        leaveStudy()
    }

    func leaveStudy() {
        guard inStudy else { return }
        if studyingHarmony { clearHarmonyInput() }
        harmonyReading = false
        harmonyReview = false
        bookPage = nil
        bookProblem = nil
        study = nil
        if returnToReport && mode == .review { panel = .report }
        returnToReport = false
    }

    func openHarmony(_ context: HarmonyContext) {
        guard canStudy, !inStudy else { return }
        harmonyContext = context
        open(.harmony)
        audio.silence()
        pedalDown = false
    }
    @Published var panel: Panel? {
        didSet {
            if panel != nil && oldValue == nil {
                cancelPractice()
                clearFreeKeys()
            }
            // A close and reopen can be coalesced into one SwiftUI update.
            if panel == .takeTonality { tonalitySession = UUID() }
            if oldValue == .harmony || (studyingHarmony && oldValue == nil && panel != nil) { clearHarmonyInput() }
            if oldValue == .harmony && panel != .harmony { harmonyContext = nil }
            if panel == .report && pageOffset == nil { focusReview() }
            if panel == .microphone { micChoices = singleNotePassages() }
            if mic.enabled && (panel != nil || (oldValue == .microphone && !mic.armed)) {
                endListening()
            }
            if oldValue == .microphone && !mic.enabled { mic = ListeningState() }
            if panel == .importing && oldValue != .importing { intake.resumeDraft(self) }
            if oldValue == .importing && panel != .importing {
                intake.stop(self)
                intake.cancel()
                intake.recordingPitch = false
                intake.replacement = nil
            }
            if panel == .device && !opening { refreshUSB() }
            if oldValue == .device || oldValue == .settings {
                calibrationProblem = nil
                audio.silence()
                testKeys.removeAll()
                calibrating = false
                pedalDown = false
            }
        }
    }
    @Published var imported: [Lesson] = []
    @Published var midiSources = [MIDIEndpoint]()
    @Published var connected: MIDIEndpoint?
    @Published var midiProblem: String?
    @Published var signal = PianoSignal()
    @Published var usbVisible: Bool?
    @Published var calibrationProblem: String?
    var lastInput: KeyMessage? { signal.last }
    var filteredChannel: Int? {
        guard let source = lastInput?.channel, source != channel, channel != 0 else { return nil }
        return source
    }
    var monitorStatus: String {
        if !monitoring { return "监听关闭" }
        if routePaused { return "等待确认" }
        if audioProblem != nil { return "未就绪" }
        if volume == 0 { return "应用已静音" }
        if connected == nil { return "等待输入" }
        return "监听开启"
    }
    @Published var calibrating = false
    @Published var testKeys = Set<Int>()
    var harmonyTouches: [HarmonyInput: Set<Int>] = [:]
    @Published var output = OutputDevice(name: "Mac 系统输出", wireless: false)
    @Published var channel = 0
    @Published var correction = 0
    @Published var transpose = 0 {
        didSet {
            audio.silence()
            audio.shift = transpose
        }
    }
    @Published var monitoring = true {
        didSet {
            guard oldValue != monitoring, !opening else { return }
            if !monitoring { audio.silence() } else if connected != nil && !routePaused { prepareSound() }
        }
    }
    @Published var pedalDown = false
    @Published var pedals = [Pedal]()
    @Published var banner: String?
    @Published var storageError: String?
    @Published var preferred: Int32?
    @Published var routePaused = false
    let outputWatcher = OutputWatcher()
    var routeTimer: Timer?
    var warningToken = UUID()
    var pedalIndex = 0
    var demoPedals = [Pedal]()
    var playbackPedals: [Pedal] { mode == .demo ? demoPedals : pedals }
    var playedOnMIDI = Set<Int>()
    var lastVelocity: Int?
    let input = MIDIInput()
    var folder: URL?
    var saveMonitor: AnyCancellable?
    var library: [Lesson] { Lesson.library + imported }
    var opening = false
    var closing = false
    var calibratedShift = 0
    @Published var grid = Grid()
    @Published var hits = exampleHits(Grid()) {
        didSet {
            resultsStale = true
            metricsStale = true
        }
    }
    private var resultsStale = true
    private var metricsStale = true
    private var resultCache = [Int: Bool]()
    private var metricsCache = Summary([])
    private var pairsCache = [HandPair]()
    static func noteCode(_ beat: Double, _ pitch: Int) -> Int { Int((beat * 10080).rounded()) * 128 + pitch }
    var noteResults: [Int: Bool] {
        if resultsStale {
            resultCache.removeAll(keepingCapacity: true)
            for n in omissions { resultCache[Self.noteCode(n.beat, n.pitch)] = false }
            for h in hits where h.extra != true && h.grace != true {
                resultCache[Self.noteCode(h.beat, h.expected ?? h.pitch)] = !h.pitchMiss
            }
            resultsStale = false
        }
        return resultCache
    }
    private func refreshMetrics() {
        guard metricsStale else { return }
        metricsCache = Summary(hits)
        pairsCache = handPairs(hits)
        metricsStale = false
    }
    @Published var bpm: Int? = 84
    @Published var held = Set<Int>()
    @Published var lit = Set<Int>()
    @Published var selectedID: UUID?
    @Published var focus = false
    var readingScore: Bool { page == .score && focus && style.usesScoreRows }
    static let readingChoices = 3...5
    @Published private(set) var readingRows = 4
    @Published var enlargeCurrentRow = false
    func selectReadingRows(_ count: Int) {
        readingRows = cap(count, Self.readingChoices.lowerBound, Self.readingChoices.upperBound)
    }

    func rowsOnScreen(total: Int, automatic: Int) -> Int {
        let desired = readingScore ? readingRows : (style == .original ? originalRows ?? automatic : automatic)
        return max(0, min(total, max(1, desired)))
    }
    @Published var fullKeys = false
    @Published var volume: Double = 0.48 { didSet { audio.volume = volume } }
    @Published var patch = 0 { didSet { audio.instrument(patch) } }
    @Published var style: ScoreStyle = .staff {
        didSet {
            if style != oldValue {
                manualTop = nil
                followedTop = nil
            }
        }
    }
    var originalURL: URL? {
        guard let rows = lesson.systems, !rows.isEmpty, let url = sourceURL(lesson),
            FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }
    @Published var lessonIndex = 0
    @Published var tempo = Lesson.library[0].tempo
    var practiceSpeeds = [String: Int]()
    func setPracticeTempo(_ value: Int) {
        guard !playing && !live else { return }
        tempo = cap(value, 25, 240)
        practiceSpeeds[lesson.id] = tempo == lesson.tempo ? nil : tempo
        persist()
    }
    @Published var guide: GuideStyle = .names { didSet { audio.stopGuide() } }
    var guideIDs = Set<UUID>()
    @Published var cursor = 0
    @Published var hands: Hand = .both
    @Published var pending = [Int: Hit]()
    @Published var omissions = [StaffNote]() { didSet { resultsStale = true } }
    @Published var continuous = false
    @Published var missingScore: String?
    @Published var activeTake: Attempt?
    @Published var playOther = false
    @Published var handSplit = 60
    @Published var loopBar: Int? = nil
    @Published var throughBar: Int?
    @Published var largeScore = false
    @Published var measuresPerRow = 4 { didSet { if measuresPerRow != oldValue { followedTop = nil } } }
    @Published var originalRows: Int? = nil
    @Published var labels = true
    @Published var scrollRequest = 0
    @Published var manualTop: Int?
    private(set) var visibleRows = 2
    private var scoreRowCount: Int {
        if style == .original, let lines = lesson.systems { return lines.count }
        return (lesson.bars + measuresPerRow - 1) / measuresPerRow
    }
    func setViewport(_ size: Int) {
        let count = max(1, size)
        guard count != visibleRows else { return }
        visibleRows = count
        followedTop = nil
        if let top = manualTop {
            let adjusted = cap(top, 0, max(0, scoreRowCount - count))
            if adjusted != top { manualTop = adjusted }
        }
    }
    private func scoreRow(bar: Int) -> Int {
        if style == .original, let lines = lesson.systems {
            return lines.firstIndex { $0.contains(bar) } ?? 0
        }
        return (bar - 1) / measuresPerRow
    }
    /// Use the displayed system, including variable lengths on the original page.
    func barsForRow(_ index: Int) -> BarRun? {
        guard style.usesScoreRows, (0..<scoreRowCount).contains(index) else { return nil }
        if style == .original, let rows = lesson.systems {
            let measures = rows[index].measures
            guard let first = measures.first?.bar, let last = measures.last?.bar,
                first >= 1, first <= last, last <= lesson.bars
            else { return nil }
            return BarRun(first, last)
        }
        let start = index * measuresPerRow
        return BarRun(start + 1, min(start + measuresPerRow, lesson.bars))
    }
    private func automaticTop(line: Int, visible: Int) -> Int {
        max(0, line - (max(1, visible) - 1) / 2)
    }
    func viewportTop(line: Int, rows: Int, visible: Int) -> Int {
        var automatic = automaticTop(line: line, visible: visible)
        if let demo = rowDemo {
            // Keep the clicked row under the pointer. Only shift if resizing
            // or changing the notation would put the playhead off screen.
            automatic = cap(demo.top, max(0, line - visible + 1), line)
        }
        if visible == visibleRows, freeStep != nil, let top = followedTop, line >= top, line < top + visible {
            automatic = top
        }
        return cap(manualTop ?? automatic, 0, max(0, rows - visible))
    }
    func turnRows(_ delta: Int) {
        guard page == .score, style.usesScoreRows, panel == nil, !inStudy else { return }
        let rows = scoreRowCount
        let top = viewportTop(line: scoreRow(bar: nowBar), rows: rows, visible: visibleRows)
        let desired = cap(top + delta, 0, max(0, rows - visibleRows))
        if desired != top { manualTop = desired }
    }
    private var stepMemo: [Step] = []
    private var handNotes = [StaffNote]()
    var demonstrationNotes: [StaffNote] {
        if hands == .both || playOther { return performanceNotes }
        _ = steps
        return handNotes
    }
    private var stepKey = ""
    var startBar: Int { loopBar ?? 1 }
    var endBar: Int { throughBar ?? loopBar ?? lesson.bars }
    var practiceEnd: Double { Double(endBar * lesson.meter) }
    var practiceStart: Double { Double((startBar - 1) * lesson.meter) }
    var nowBar: Int {
        if mode == .demo, let route = demoRoute, !route.visits.isEmpty { return route.visits[playbackVisit].bar }
        let b = Int(floor(progressBeat / Double(lesson.meter))) + 1
        return page == .score ? cap(b, startBar, endBar) : cap(b, 1, lesson.bars)
    }
    var rangeTitle: String {
        if loopBar == nil { return "全曲 · \(lesson.bars) 小节" }
        return startBar == endBar ? "第 \(startBar) 小节" : "第 \(startBar)–\(endBar) 小节"
    }
    var repeatsSelection: Bool {
        page == .score && loopBar != nil && (startBar > 1 || endBar < lesson.bars)
            && !mic.armed && hits.first?.acoustic != true
    }
    var previousPass: Attempt? { mode == .ready && repeatsSelection ? activeTake : nil }
    func selectRange(_ a: Int?, _ b: Int? = nil) {
        endListening()
        if live { finish(report: false) }
        loopBar = a
        throughBar = a == nil ? nil : b
        reset()
        scrollRequest += 1
    }
    /// Only restore ranges from the same score and hand. Validate before
    /// converting to beats, since the stored bounds may predate an edit.
    func restoreRange(_ first: Int?, through last: Int?) {
        loopBar = nil
        throughBar = nil
        guard let first, (1...lesson.bars).contains(first), (first...lesson.bars).contains(last ?? first),
            stepIndex(at: Double((first - 1) * lesson.meter)) < stepIndex(at: Double((last ?? first) * lesson.meter))
        else { return }
        loopBar = first
        throughBar = last
    }
    @Published var repeatDemo = false
    private(set) var rowDemo: (bars: BarRun, top: Int)?
    var highlightedBars: BarRun? { rowDemo?.bars ?? loopBar.map { BarRun($0, endBar) } }
    var canDemoRow: Bool {
        page == .score && style.usesScoreRows && !inStudy && !live && !practiceArmed
            && !mic.armed && (!playing || rowDemo != nil)
    }
    @Published var saved = [Attempt]()
    @Published var progress = 0.0
    @Published var motion = PlaybackMotion.running
    var timeline = PlaybackIndex()
    var barTimes = [Double]()
    var demoRoute: PlaybackRoute?
    var replayOrigin: PlaybackOrigin?
    weak var borrowedOutput: PianoSound?
    var onReplayEnd: (() -> Void)?
    @Published var elapsed = 0.0
    @Published var audioProblem: String?
    @Published var playbackSource = SessionMode.example
    @Published var reportAfterReplay = false
    @Published var pageOffset: Double? = nil
    @Published var details = false
    var follower = Follower()
    var checkpoints = [ScoreCheckpoint]()
    let audio = PianoSound()
    var liveStart = 0.0
    static let finalGraceWindow = 0.16
    var lastKeyRelease = 0.0
    var heldIndex = [Int: Int]()
    var clock: Timer?
    var events: [Hit] = []
    var until = 0.0
    var currentPlaybackIndex = 0
    var activeNotes = [Int: Double]()
    var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }
    var lesson: Lesson {
        if Lesson.library.indices.contains(lessonIndex) { return Lesson.library[lessonIndex] }
        let importedIndex = lessonIndex - Lesson.library.count
        return imported.indices.contains(importedIndex) ? imported[importedIndex] : Lesson.library[0]
    }
    private var partKey = ""
    private var partMemo: [StaffNote] = []
    private var printed = [Int: [StaffNote]]()
    private var silences = [Int: [RestMark]]()
    private var scoreCurves = [ScoreArc]()
    func printCurves(_ from: Int, _ count: Int) -> [ScoreArc] {
        _ = parts
        let a = Double(from * lesson.meter)
        let b = Double((from + count) * lesson.meter)
        return scoreCurves.filter { $0.from.beat < b && $0.to.beat >= a }
    }
    func printNotes(_ from: Int, _ count: Int) -> [StaffNote] {
        _ = parts
        return (from..<(from + count)).flatMap { printed[$0] ?? [] }
    }
    func printRests(_ from: Int, _ count: Int) -> [RestMark] {
        _ = parts
        return (from..<(from + count)).flatMap { silences[$0] ?? [] }
    }
    private var playableMemo = [StaffNote]()
    var performanceNotes: [StaffNote] {
        _ = parts
        return playableMemo
    }
    private var handMemo: [Int: Hand] = [:]
    private var availableHands: [Hand] = []
    private var scoreKeyRange = 36...96
    private var extraKeyBars: [Int: Set<String>] = [:]
    var extendedBars: [(bar: Int, notes: String)] {
        _ = parts
        return extraKeyBars.keys.sorted().map { ($0, extraKeyBars[$0]!.sorted().joined(separator: "、")) }
    }
    var fullKeyRange: ClosedRange<Int> {
        guard page == .score else { return 36...96 }
        _ = parts
        return scoreKeyRange
    }
    var visibleKeyRange: ClosedRange<Int> { fullKeys ? fullKeyRange : 48...77 }
    var parts: [StaffNote] {
        let key = lesson.id
        if partKey != key {
            partKey = key
            partMemo = lesson.parts
            scoreCurves = lesson.curves()
            playableMemo = lesson.playable(.both, expandRolls: true)
            handMemo.removeAll()
            let meter = lesson.meter
            printed = Dictionary(grouping: partMemo, by: { Int($0.beat) / meter })
            silences = Dictionary(grouping: lesson.restMarks, by: { Int($0.beat) / meter })
            // Keep the keyboard and falling roll stationary for the entire piece.
            // Extend the display for notes outside the 61 keys without changing
            // any pitch in the score, the player's MIDI input or their take.
            var low = 36
            var high = 96
            extraKeyBars.removeAll()
            func include(_ key: StaffNote, at note: StaffNote) {
                guard !(36...96).contains(key.pitch) else { return }
                low = min(low, key.pitch)
                high = max(high, key.pitch)
                let bar = Int(note.beat) / meter + 1
                extraKeyBars[bar, default: []].insert(note.hand.rawValue + " " + key.printedName)
            }
            for n in partMemo {
                handMemo[n.pitch] = n.hand
                include(n, at: n)
                for grace in n.graces { include(grace.note, at: n) }
            }
            // Use white keys at both edges, including scores wider than a piano.
            let first = low < 21 ? low - (isBlack(low) ? 1 : 0) : low < 24 ? 21 : low < 36 ? 24 : 36
            let last = high > 108 ? high + (isBlack(high) ? 1 : 0) : high > 96 ? 108 : 96
            scoreKeyRange = first...last
            availableHands = lesson.validHands
        }
        return partMemo
    }
    var allowedHands: [Hand] {
        _ = parts
        return availableHands
    }
    var isScoreAvailable: Bool { targetStart < targetEnd }

    var steps: [Step] {
        let key = "\(lesson.id)-\(hands.rawValue)"
        if stepKey != key {
            stepKey = key
            stepMemo = lesson.steps(hands)
            handNotes = stepMemo.flatMap(\.keys)
        }
        return stepMemo
    }
    private(set) var scoreRevision = UUID()
    func invalidateScore() {
        resetFreePosition()
        scoreRevision = UUID()
        stepKey = ""
        partKey = ""
    }
    func stepIndex(at beat: Double) -> Int {
        let list = steps
        var lo = 0
        var hi = list.count
        while lo < hi {
            let m = lo + (hi - lo) / 2
            if list[m].beat < beat { lo = m + 1 } else { hi = m }
        }
        return lo
    }
    var targetEnd: Int { loopBar == nil ? steps.count : stepIndex(at: practiceEnd) }
    var targetStart: Int { loopBar == nil ? 0 : stepIndex(at: practiceStart) }
    var stepNow: Step? {
        let list = steps
        guard list.indices.contains(cursor) else { return nil }
        if let rowDemo {
            let bar = Int(list[cursor].beat) / lesson.meter + 1
            return (rowDemo.bars.first...rowDemo.bars.last).contains(bar) ? list[cursor] : nil
        }
        return cursor < targetEnd ? list[cursor] : nil
    }
    var freeStep: Step? {
        guard let i = freeStepIndex, !playing, panel != .report, steps.indices.contains(i) else { return nil }
        return steps[i]
    }
    var displayedStep: Step? { freeStep ?? stepNow }
    var needed: [StaffNote] { (stepNow?.keys ?? []).filter { pending[$0.pitch] == nil } }
    var target: Target? { needed.first?.key }
    var matchedPairs: [HandPair] {
        refreshMetrics()
        return pairsCache
    }
    var handGap: Int? {
        let pairs = matchedPairs
        return pairs.isEmpty ? nil : Int(median(pairs.map { Double(abs($0.milliseconds)) }).rounded())
    }
    var weakHand: HandPair? { matchedPairs.max { abs($0.milliseconds) < abs($1.milliseconds) } }
    func changeHands(_ hand: Hand) {
        guard hands != hand else { return }
        endListening()
        if live { finish(report: false) }
        hands = hand
        if targetStart >= targetEnd {
            loopBar = nil
            throughBar = nil
        }
        reset()
    }
    var progressBeat: Double {
        if playing { return playBeat }
        return displayedStep?.beat ?? (freePlay && style == .roll ? practiceStart : practiceEnd)
    }
    func handFor(_ pitch: Int) -> Hand {
        if page == .score {
            if let n = displayedStep?.keys.first(where: { $0.pitch == pitch }) { return n.hand }
            if !freePlay, let h = hits.last(where: { $0.pitch == pitch })?.hand { return h }
            _ = parts
            if let h = handMemo[pitch] { return h }
        }
        return pitch < handSplit ? .left : .right
    }
    var currentGrid: Grid { page == .score ? Grid(beats: lesson.meter, writtenUnit: lesson.denominator) : grid }
    var playing: Bool { mode == .playback || mode == .demo }
    var live: Bool { mode == .live }
    var example: Bool { mode == .example || (mode == .playback && playbackSource == .example) }
    var summary: Summary {
        refreshMetrics()
        return metricsCache
    }
    var selected: Hit? { hits.first { $0.id == selectedID } }
    var displayHit: Hit? {
        if playing { return currentPlaybackIndex > 0 ? events[currentPlaybackIndex - 1] : nil }
        return selected ?? hits.last
    }
    var traceHits: [Hit] {
        guard live && !heldIndex.isEmpty else { return hits }
        var list = hits
        for i in heldIndex.values where list.indices.contains(i) {
            list[i].duration = max(0.045, elapsed - list[i].time)
        }
        return list
    }
    var lastBeat: Double { displayHit?.beat ?? 0 }
    var playBeat: Double {
        if playing { return replayBeat(at: progress, next: currentPlaybackIndex) }
        if live, let n = hits.last { return n.plotBeat + min(n.slotLength, max(0, elapsed - n.time) / n.beatSeconds) }
        return lastBeat
    }
    var hint: String {
        if !mic.armed && routePaused { return "Mac 声音输出已更换，监听已暂停。请在右上角声音面板确认耳机。" }
        if let problem = audioProblem { return problem }
        if let error = storageError { return error }
        if playing && motion.dragging { return "松开定位到这里，暂停时可安静地查看谱面。" }
        if playing && paused { return progress >= until ? "已到结尾。按空格从头播放。" : "已暂停。拖动进度条定位，按空格继续播放。" }
        if let message = banner { return message }
        if mic.armed && !live && page == .pulse { return "麦克风正在听。一次弹一个音，第一个音就是起拍。按空格结束。" }
        if freePlay {
            if !monitoring && connected != nil { return "Mac 发声已关闭，可在右上角的连接面板开启。" }
            if volume == 0 { return "键间已静音，可在右上角调整音量。" }
            if page == .score && freeFollowEnabled && isScoreAvailable {
                if freeStep != nil { return "自由弹奏 · 第 \(nowBar) 小节　不评分，不保存" }
                let range = loopBar == nil ? "任意小节" : "选段内"
                return "从\(range)起弹，乐谱会跟着走。自由弹奏不评分、不保存。"
            }
            if mode == .review { return "已回到自由弹奏。点「复盘」可以回听刚才的练习。" }
            return "自由弹奏不评分、不保存。点「开始练习」后，从第一个音开始计时。"
        }
        if let n = selected { return hitDetails(n) }
        if page == .score {
            if mode == .demo {
                if let rowDemo { return "正在示范第 \(rowDemo.bars.label) 小节，播完这一行就停。" }
                return "示范中　"
                    + (stepNow?.keys.map { $0.hand.rawValue + " " + solfege[$0.pitch % 12] }.joined(separator: "　·　")
                        ?? "")
            }
            if mode == .review { return "这一段结束。点击复盘查看双手配合与落点。" }
            if mode == .playback { return hits.first?.acoustic == true ? "根据麦克风估计的音高和时值回放。" : "按原速度回放，保留原演奏的力度与踏板。" }
            if !isScoreAvailable { return "所选手在这段休止，换个小节或选择双手。" }
            if live && cursor >= targetEnd && repeatsSelection {
                if pedalDown { return "松开琴键和延音踏板，回到选段开头。" }
                return held.isEmpty ? "下一遍由你起拍。" : "松开琴键，回到选段开头。"
            }
            let chord = needed
            let goal = [Hand.left, .right]
                .compactMap { hand -> String? in
                    let pitches = chord.filter { $0.hand == hand }
                        .map { n in
                            let finger = n.finger > 0 && chord.count <= 4 ? " · \(n.finger) 指" : ""
                            let key =
                                mic.armed || connected != nil || keyName(n.pitch).isEmpty || chord.count > 7
                                ? "" : " (\(keyName(n.pitch)))"
                            return n.printedName + finger + key
                        }
                    return pitches.isEmpty ? nil : hand.rawValue + " " + pitches.joined(separator: "  ")
                }
                .joined(separator: "　+　")
            if practiceArmed { return "弹下第一个音开始　" + goal }
            if !pending.isEmpty { return "再弹　" + goal }
            if !needed.isEmpty { return (needed.count > 1 ? "一起弹　" : "下一音　") + goal }
        }
        if mode == .playback { return example ? "正在播放示例。彩条的左端是按下琴键的时刻。" : "按原速度回放。留意同一拍上的落点。" }
        if practiceArmed { return "按下第一个键起拍，按 Esc 取消。" }
        if mode == .review { return advice }
        if bpm == nil { return "正在跟随你的速度。按选好的节奏型继续弹，前几个音不评分。" }
        if let h = hits.last, h.error == nil { return "速度已估出。继续弹，下一拍开始显示偏差。" }
        if let h = hits.last, let e = h.error {
            if h.kind == 0 { return "落点在参考范围内。保持现在的脉搏。" }
            return "\(pitchName(h.pitch)) \(e<0 ? "提前":"滞后") \(abs(e)) 毫秒。\(e<0 ? "让下一拍自然走完。":"把手指提前移到下一个键上。")"
        }
        return "保持自然的节奏，软件会跟随你。"
    }
    private func hitDetails(_ n: Hit) -> String {
        let error =
            n.error.map { $0 == 0 ? "正好合拍" : ($0 < 0 ? "提前 " : "滞后 ") + "\(abs($0)) ms" }
            ?? (n.grace == true ? "装饰音" : n.pitchMiss ? "音高不符" : "估速参考")
        let hand = n.hand.map { $0.rawValue + " " } ?? ""
        let expected = n.pitchMiss ? n.expected.map { "，应为 " + pitchName($0) } ?? "，多弹" : ""
        return "\(currentGrid.label(n.beat))　" + hand + pitchName(n.pitch) + expected
            + " · \(error) · " + (n.acoustic == true ? "估计发声 " : "按住 ") + "\(Int(n.duration*1000)) ms"
            + (n.velocity.map { " · 力度 \($0)" } ?? "")
    }
    var advice: String { reviewInsight.message }
    var reviewInsight: Insight {
        if let selected { return Insight(beat: selected.beat, message: hitDetails(selected)) }
        if let missingScore {
            return Insight(beat: nil, message: "《\(missingScore)》已从曲库移除。这里仍可以回听原演奏，核对节奏和双手的相对时间。")
        }
        if page == .score, let n = omissions.first {
            let hand = n.hand != .both && canPractice(n.hand, at: n.beat) ? n.hand : nil
            let goal = hand.map { $0.rawValue + "漏了 " } ?? "漏了 "
            let action = hand == nil ? "对照谱面再试一遍。" : "先单练这只手，再合手试一遍。"
            return Insight(
                beat: n.beat, message: "\(currentGrid.label(n.beat))，\(goal)\(pitchName(n.pitch))。" + action,
                hand: hand)
        }
        if page == .score, let h = hits.first(where: { $0.pitchMiss && $0.extra != true }), let p = h.expected {
            return Insight(
                beat: h.beat,
                message: "\(currentGrid.label(h.beat))，把 \(pitchName(p)) 弹成了 \(pitchName(h.pitch))。单练这一小节，先看亮键再下指。")
        }
        if page == .score, let extra = hits.first(where: { $0.extra == true }) {
            return Insight(
                beat: extra.beat,
                message: "\(currentGrid.label(extra.beat)) 附近多弹了 \(pitchName(extra.pitch))。单练这一小节，留意相邻键。")
        }
        if page == .score, let insight = Insight.hands(matchedPairs, currentGrid) { return insight }
        if let insight = Insight.timing(summary, currentGrid) { return insight }
        let velocities = hits.compactMap(\.velocity)
        if velocities.count >= 8 && Set(velocities).count == 1 {
            return Insight(
                beat: nil, message: "力度一直为 \(velocities[0])。如果需要练强弱，请把琴的 MIDIOutVelocity 设为 Off，并检查 Touch Response。")
        }
        let s = summary
        guard let h = s.worst, let e = h.error else {
            return Insight(beat: nil, message: "可分析的落点还不够。试着连续弹两小节，前三组音用来估速。")
        }
        if s.early + s.late == 0 {
            let message =
                page == .score
                ? "这一段已分析的 \(s.judged.count) 组落点都在参考范围内。试着关闭提示，再独立弹一遍。"
                : "已分析的 \(s.judged.count) 个落点都在参考范围内。试试换成更密的节奏型。"
            return Insight(beat: nil, message: message)
        }
        return Insight(
            beat: h.beat,
            message:
                "\(currentGrid.label(h.beat)) 的 \(pitchName(h.pitch)) \(e<0 ? "提前":"滞后")了 \(abs(e)) ms。\(e<0 ? "放慢一点，给上一拍留足时值。":"提前准备这个键，单练这一小节。")"
        )
    }
    func halt() {
        cancelPractice()
        clearFreeKeys()
        checkpoints.removeAll()
        clock?.invalidate()
        clock = nil
        replayAudio.silence()
        borrowedOutput = nil
        onReplayEnd = nil
        replayOrigin = nil
        motion = .running
        timeline = PlaybackIndex()
        barTimes.removeAll()
        demoRoute = nil
        rowDemo = nil
        currentPlaybackIndex = 0
        held.removeAll()
        heldIndex.removeAll()
        lit.removeAll()
        activeNotes.removeAll()
        playedOnMIDI.removeAll()
        pedalDown = false
        pedalIndex = 0
        progress = 0
    }
    func reset(_ showExample: Bool = false) {
        leaveStudy()
        halt()
        resetFreePosition()
        selectedID = nil
        pageOffset = nil
        manualTop = nil
        panel = nil
        audioProblem = nil
        elapsed = 0
        lastKeyRelease = 0
        mode = showExample && page == .pulse ? .example : .ready
        hits = example ? exampleHits(grid) : []
        bpm = example ? 84 : nil
        activeTake = nil
        missingScore = nil
        omissions = []
        pedals = []
        pending.removeAll()
        cursor = targetStart
        follower = Follower(grid: currentGrid)
        if page == .score { follower.positions = steps[targetStart..<targetEnd].map { lesson.musicalBeat($0.beat) } }
    }
    func navigate(_ newPage: Page) {
        leaveStudy()
        if page == newPage { return }
        endListening()
        if live { finish(report: false) }
        page = newPage
        focus = false
        reset()
    }
    func configure(_ g: Grid) {
        if live { finish(report: false) }
        grid = g
        reset()
    }
    func choose(_ index: Int) {
        if live { finish(report: false) }
        guard library.indices.contains(index) else { return }
        lessonIndex = index
        if let n = Czerny599.number(lesson.id) { bookNumber = n }
        if style == .original && originalURL == nil { style = .staff }
        tempo = practiceSpeeds[lesson.id] ?? lesson.tempo
        if !allowedHands.contains(hands) { hands = allowedHands.first ?? .both }
        loopBar = nil
        throughBar = nil
        if parts.contains(where: { $0.pitch < 48 || $0.pitch > 77 }) { fullKeys = true }
        reset()
        scrollRequest += 1
    }
    /// The display updates at most every 22 ms between attacks. During replay,
    /// wake sooner for a key, release or pedal instead of rounding it to a frame.
    func scheduleReplayWakeup() {
        guard playing, motion == .running, let clock else { return }
        var soonest = until
        if currentPlaybackIndex < events.count { soonest = min(soonest, events[currentPlaybackIndex].time) }
        if pedalIndex < playbackPedals.count { soonest = min(soonest, playbackPedals[pedalIndex].time) }
        if let release = activeNotes.values.min() { soonest = min(soonest, release) }
        let remaining = soonest - (now - liveStart)
        clock.fireDate = Date(timeIntervalSinceNow: cap(remaining, 0.0005, 1.0 / 45))
    }
    func startClock() {
        clock?.invalidate()
        let t = Timer(timeInterval: 1.0 / 45.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }
    func armPractice() {
        guard !closing, !live, !practiceArmed, !mic.enabled, !inStudy, page != .history,
            panel == nil || panel == .report, page != .score || isScoreAvailable
        else { return }
        if playing { stopReplay() }
        reset()
        banner = nil
        practiceArmed = true
    }
    func cancelPractice() {
        if practiceArmed { practiceArmed = false }
    }
    func clearFreeKeys() {
        guard !freeLocalKeys.isEmpty || !freeMIDIKeys.isEmpty || (!live && !playing && pedalDown) else { return }
        freeLocalKeys.removeAll()
        freeMIDIKeys.removeAll()
        audio.silence()
        pedalDown = false
    }
    private func monitorKey(_ pitch: Int, velocity: Int?) {
        if let velocity { lastVelocity = velocity }
        guard !routePaused, velocity == nil || monitoring else { return }
        audio.note(pitch, velocity: UInt8(cap(velocity ?? 85, 1, 127)))
        audioProblem = audio.lastError
    }
    func keyDown(
        _ p: Int, at hostTime: Double? = nil, velocity: Int? = nil, channel: Int? = nil, acoustic: Bool = false
    ) {
        guard acoustic == mic.armed, !inStudy else { return }
        guard !closing, panel == nil, page != .history, !held.contains(p) else { return }
        if playing {
            reportAfterReplay = false
            stopReplay()
        }
        // Auditioning never touches the current take, cursor or practice clock.
        if freePlay {
            let heldOnMIDI = freeMIDIKeys.contains(p)
            let sounding = freeLocalKeys.contains(p) || (monitoring && heldOnMIDI)
            if velocity != nil {
                freeMIDIKeys.insert(p)
            } else if !freeLocalKeys.insert(p).inserted {
                return
            }
            if !sounding { monitorKey(p, velocity: velocity) }
            if velocity == nil || !heldOnMIDI { followFreeKey(p, at: hostTime ?? now) }
            return
        }
        guard live || practiceArmed || acoustic else { return }
        if page == .score && targetStart >= targetEnd { return }
        let time = hostTime ?? now
        let elapsed = max(0, time - liveStart)
        let grace = page == .score && live ? optionalGrace(p, elapsed) : nil
        let oldCursor = cursor
        let recovered = page == .score && live && grace == nil && realignScore(p, at: elapsed)
        if page == .score && live && cursor >= targetEnd && grace == nil {
            // A new attack can arrive in the same MIDI batch as the final release.
            // Save the completed pass, then process this attack at its original time.
            guard repeatsSelection, held.isEmpty, !pedalDown else { return }
            finish(report: false)
        }
        if !live {
            banner = nil
            reset()
            liveStart = time
            mode = .live
            startClock()
            scrollRequest += 1
        }
        selectedID = nil
        pageOffset = nil
        held.insert(p)
        if velocity != nil { playedOnMIDI.insert(p) }
        if !acoustic { monitorKey(p, velocity: velocity) }
        let t = max(0, time - liveStart)
        var h: Hit
        if page == .score, let cue = grace ?? (t == 0 ? optionalGrace(p, t) : nil) {
            h = cue
        } else if page == .score, stepNow != nil {
            h = acceptScoreKey(p, t, recoveredFrom: recovered ? oldCursor : nil)
        } else {
            h = follower.add(p, t)
            bpm = follower.bpm
        }
        h.velocity = velocity
        h.channel = channel
        h.acoustic = acoustic ? true : nil
        heldIndex[p] = hits.count
        hits.append(h)
        if page == .score && cursor >= targetEnd && !repeatsSelection {
            let id = h.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
                guard let self, self.live, self.hits.last?.id == id else { return }
                self.finish()
            }
        }
    }
    func playAccompaniment(_ beat: Double) {
        guard !mic.armed else { return }
        let end = cursor + 1 < targetEnd ? steps[cursor + 1].beat : practiceEnd
        let rate = follower.period ?? 60.0 / Double(tempo)
        let token = liveStart
        guard !routePaused else { return }
        for n in performanceNotes where n.hand != hands && n.beat >= beat && n.beat < end {
            let span = lesson.span(from: n.beat, to: min(practiceEnd, n.beat + n.length))
            DispatchQueue.main.asyncAfter(deadline: .now() + lesson.span(from: beat, to: n.beat) * rate) {
                [weak self] in
                guard let self, self.live, !self.routePaused, self.liveStart == token, self.playOther,
                    self.cursor <= self.targetEnd,
                    self.cursor == self.targetEnd || self.steps[self.cursor].beat <= end
                else { return }
                self.audio.note(n.pitch, velocity: 55)
                self.lit.insert(n.pitch)
                let release = self.now + span * rate * 0.76
                self.activeNotes[n.pitch] = release
                DispatchQueue.main.asyncAfter(deadline: .now() + span * rate * 0.76) { [weak self] in
                    guard let self, self.live, self.liveStart == token, self.activeNotes[n.pitch] == release else {
                        return
                    }
                    self.lit.remove(n.pitch)
                    if !self.held.contains(n.pitch) { self.audio.release(n.pitch) }
                }
            }
        }
    }
    func keyUp(_ p: Int, at hostTime: Double? = nil, fromMIDI: Bool = false) {
        if fromMIDI ? freeMIDIKeys.remove(p) != nil : freeLocalKeys.remove(p) != nil {
            if !freeLocalKeys.contains(p) && !(monitoring && freeMIDIKeys.contains(p)) { audio.release(p) }
            return
        }
        guard held.remove(p) != nil else { return }
        playedOnMIDI.remove(p)
        audio.release(p)
        if let i = heldIndex.removeValue(forKey: p), hits.indices.contains(i) {
            hits[i].duration = max(0.008, (hostTime ?? now) - liveStart - hits[i].time)
            lastKeyRelease = max(lastKeyRelease, hits[i].time + hits[i].duration)
        }
        scheduleScoreEnd()
    }
    /// Allow a written after-grace or the remaining notes of a final chord.
    /// A later hit invalidates the callback, even for back-to-back takes.
    func scheduleScoreEnd() {
        guard page == .score, live, held.isEmpty, let last = hits.last?.id else { return }
        let repeating = repeatsSelection
        guard !repeating || !pedalDown else { return }
        let partial = continuous && cursor == targetEnd - 1 && !pending.isEmpty
        guard cursor >= targetEnd || (partial && repeating) else { return }
        let delay = partial ? 1.45 : checkpoints.isEmpty ? Self.finalGraceWindow : 0.85
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.live, self.held.isEmpty, self.hits.last?.id == last else { return }
            guard repeating else { return self.finish() }
            guard !self.pedalDown else { return }
            self.finish(report: false)
            let pass = self.activeTake
            self.reset()
            self.activeTake = pass
            self.practiceArmed = true
            self.scrollRequest += 1
        }
    }
    func releaseKeys() { for p in Array(held) { keyUp(p) } }
    func finish(report: Bool = false) {
        guard live else { return }
        closeMicrophone()
        if page == .score && continuous && !pending.isEmpty {
            omissions += needed
            pending.removeAll()
            cursor += 1
        }
        releaseKeys()
        let lastRelease = hits.map { $0.time + $0.duration }.max() ?? 0
        if pedalDown { setPedal(false, at: now) }
        elapsed = max(lastRelease, pedals.last?.time ?? 0)
        halt()
        mode = .review
        selectedID = nil
        if !hits.isEmpty {
            let a = Attempt(
                grid: currentGrid, lesson: page == .score ? lessonIndex : nil, hits: hits, speed: bpm,
                duration: elapsed, hands: hands, bar: loopBar, through: throughBar, pedals: pedals,
                scoreID: page == .score ? lesson.id : nil, savedTitle: page == .score ? lesson.title : nil,
                finishedSteps: cursor, transpose: transpose, omissions: omissions, flow: continuous)
            activeTake = a
            saved.insert(a, at: 0)
            saveAttempt(a)
            if report { panel = .report }
        }
    }
    func restore(_ a: Attempt) {
        let location = a.scoreID.flatMap { id in library.firstIndex(where: { $0.id == id }) }
        let missing = a.lesson != nil && a.scoreID != nil && location == nil
        page = a.lesson == nil || missing ? .pulse : .score
        if let i = a.lesson, !missing {
            lessonIndex = location ?? (library.indices.contains(i) ? i : 0)
            if let n = currentExercise { bookNumber = n }
            tempo = practiceSpeeds[lesson.id] ?? lesson.tempo
            hands = allowedHands.contains(a.hands) ? a.hands : allowedHands.first ?? .both
            restoreRange(hands == a.hands ? a.bar : nil, through: a.through)
            if let flow = a.flow { continuous = flow }
        } else {
            grid = a.grid
        }
        showReport(a, missing: missing)
    }
    func reviewPreviousPass() {
        guard let pass = previousPass else { return }
        showReport(pass, missing: false)
    }
    private func showReport(_ a: Attempt, missing: Bool) {
        reset()
        mode = .review
        hits = a.hits
        bpm = a.speed
        elapsed = a.duration
        pedals = a.pedals
        omissions = a.omissions ?? []
        activeTake = a
        if missing { missingScore = a.savedTitle ?? "原谱" }
        if page == .score { cursor = cap(a.finishedSteps ?? targetEnd, targetStart, targetEnd) }
        panel = .report
    }
    func replay(demo: Bool = false, back: Bool = false, output: PianoSound? = nil, onEnd: (() -> Void)? = nil) {
        guard !inStudy else { return }
        endListening()
        if playing {
            stopReplay()
            return
        }
        if live { finish(report: false) }
        if !demo && hits.isEmpty { return }
        if demo && targetStart >= targetEnd && output == nil { return }
        let route = demo ? PlaybackRoute(lesson, range: loopBar.map { BarRun($0, endBar) }) : nil
        beginReplay(route: route, back: back, output: output, onEnd: onEnd)
    }
    func toggleRowDemo(_ index: Int) {
        guard canDemoRow, panel == nil, !closing, let bars = barsForRow(index) else { return }
        let top = viewportTop(line: scoreRow(bar: nowBar), rows: scoreRowCount, visible: visibleRows)
        if let current = rowDemo {
            stopReplay()
            if current.bars == bars { return }
        }
        beginReplay(route: PlaybackRoute(lesson, range: bars), row: (bars, top))
    }
    private func beginReplay(
        route: PlaybackRoute?, row: (bars: BarRun, top: Int)? = nil, back: Bool = false,
        output: PianoSound? = nil, onEnd: (() -> Void)? = nil
    ) {
        let attacks = route?.attacks(lesson, hand: playOther ? .both : hands) ?? []
        if row != nil && attacks.isEmpty {
            show("当前手别在这一行休止。")
            return
        }
        let origin = PlaybackOrigin(cursor: cursor, top: manualTop, offset: pageOffset, selection: selectedID)
        selectedID = nil
        pageOffset = nil
        manualTop = nil
        panel = nil
        playbackSource = mode
        reportAfterReplay = back
        halt()
        borrowedOutput = output
        onReplayEnd = onEnd
        replayOrigin = origin
        if let route {
            events = []
            demoRoute = route
            rowDemo = row
            let beat = 60.0 / Double(tempo)
            barTimes = route.visits.map { $0.at * beat }
            let list = steps
            let start = row.map { stepIndex(at: Double(($0.bars.first - 1) * lesson.meter)) } ?? targetStart
            let limit = row.map { stepIndex(at: Double($0.bars.last * lesson.meter)) } ?? targetEnd
            var group = start
            // A unison is a single target for both hands, but each
            // individual staff still owns its part when heard alone.
            for event in attacks {
                let key = event.note
                if group < limit && list[group].beat > key.beat { group = start }
                while group + 1 < limit && list[group + 1].beat <= key.beat { group += 1 }
                events.append(
                    Hit(
                        pitch: event.pitch, time: event.at * beat, duration: event.held(forMIDI: false) * beat,
                        beat: key.beat, group: group, slotLength: key.length, beatSeconds: beat,
                        hand: key.hand, velocity: event.velocity(key.hand == .left && hands == .both ? 66 : 85),
                        grace: event.grace))
            }
            events.sort { $0.time < $1.time }
            demoPedals = route.pedals(lesson, seconds: beat)
            let melodyHand: Hand = hands == .left ? .left : .right
            let groups = Dictionary(grouping: events.filter { $0.hand == melodyHand && $0.grace != true }, by: \.time)
            guideIDs = Set(groups.values.compactMap { $0.max(by: { $0.pitch < $1.pitch })?.id })
            cursor = events.first?.group ?? start
            mode = .demo
            scrollRequest += 1
            until = route.duration * beat
        } else {
            mode = .playback
            events = hits.sorted { $0.time < $1.time }
            until = max(events.map { $0.time + $0.duration }.max() ?? 0, pedals.last?.time ?? 0) + 0.32
        }
        guard until.isFinite && until > 0 else {
            stopReplay()
            return
        }
        timeline = PlaybackIndex(events, playbackPedals, until: until)
        runPlayback(from: 0)
    }
    func stopReplay() {
        guard playing else { return }
        let origin = replayOrigin
        let didEnd = onReplayEnd
        halt()
        mode = playbackSource
        if let origin {
            cursor = origin.cursor
            manualTop = origin.top
            pageOffset = origin.offset
            selectedID = origin.selection
        }
        if reportAfterReplay { panel = .report }
        didEnd?()
    }
    func tick() {
        if live {
            let delta = now - liveStart
            if delta - (hits.last?.time ?? 0) < 3.2 || !held.isEmpty || Int(delta) != Int(elapsed) { elapsed = delta }
            return
        }
        guard playing, motion == .running else { return }
        advancePlayback(to: now - liveStart)
    }
    func advancePlayback(to time: Double) {
        guard playing, motion == .running, time.isFinite, time >= progress else { return }
        if time >= until {
            if mode == .demo && rowDemo == nil && repeatDemo {
                replayAudio.silence()
                runPlayback(from: 0)
            } else {
                stopReplay()
            }
            return
        }
        // A busy main thread or a waking Mac may miss several attacks.
        // Jump over expired notes instead of playing a burst of stale events.
        if time - progress > 0.12 {
            replayAudio.silence()
            runPlayback(from: time)
            return
        }
        progress = time
        while pedalIndex < playbackPedals.count && playbackPedals[pedalIndex].time <= progress {
            pedalDown = playbackPedals[pedalIndex].down
            replayAudio.pedal(pedalDown)
            pedalIndex += 1
        }
        for (p, end) in activeNotes where progress >= end {
            replayAudio.release(p)
            lit.remove(p)
            activeNotes.removeValue(forKey: p)
        }
        while currentPlaybackIndex < events.count && events[currentPlaybackIndex].time <= progress {
            let e = events[currentPlaybackIndex]
            currentPlaybackIndex += 1
            followAttack(e)
            guard e.time + e.duration > progress else { continue }
            if activeNotes[e.pitch] != nil { replayAudio.release(e.pitch) }
            playAttack(e, at: progress)
            lit.insert(e.pitch)
            activeNotes[e.pitch] = e.time + e.duration
        }
        scheduleReplayWakeup()
    }
    func primary() {
        if playing {
            togglePause()
        } else if live {
            finish()
        } else if mic.armed {
            endListening()
        } else if practiceArmed {
            cancelPractice()
        } else if page == .pulse && !hits.isEmpty {
            replay()
        }
    }
    func open(_ p: Panel) {
        if playing { stopReplay() }
        if live { finish(report: false) }
        panel = p
    }
}
