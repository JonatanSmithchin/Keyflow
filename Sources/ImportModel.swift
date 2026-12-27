import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor final class ImportModel: ObservableObject {
    enum Phase { case choose, mutopia, source, reading, edit }
    @Published var phase = Phase.choose
    @Published var source: URL?
    @Published var pages = 1
    @Published var options = ScanOptions()
    @Published var thumb: NSImage?
    @Published var page = 1
    @Published var warning = ""
    @Published var progress = ScanProgress("", 0)
    @Published var keepSource = true
    @Published var existing = false
    @Published var draft = Lesson.library[0]
    @Published var bar = 1
    @Published var pick: Int? { didSet { pitchGroup = nil } }
    @Published var restSelection: RestMark?
    @Published var phraseAnchor: StaffNote?
    @Published var recordingPitch = false { didSet { pitchGroup = nil } }
    @Published var listening = false
    @Published var showIssues = false
    @Published var replacement: EditTarget?
    struct EditTarget {
        let lesson: Lesson
        let bar: Int?
        let anchor: SourceAnchor?
        let rescan: Bool
    }
    @Published var zoom = 1.0
    @Published var quantum = 0.25
    @Published var undoStack = [Revision]()
    struct Revision {
        var notes: [StaffNote]
        var rests: [RestMark]
        var pedals: [PedalSign]?
        var order: PlayOrder?
        var checks: [Int]
        var reasons: [Int: String]?
        var confirmed: [Int: String]?
        var verified: [Int]?
        var pick: Int?
        var rest: RestMark?
        var bar: Int
    }
    private var scanTitle: String?
    private var scanName: String?
    private var scanCredit: MutopiaCredit?
    private var downloaded: MutopiaFile?
    private var initialTempo = 0
    private var initialOrder: PlayOrder?
    private var token = UUID()
    private var playToken = UUID()
    private struct PitchGroup {
        struct Key: Hashable {
            let channel: Int
            let pitch: Int
        }
        let start: Double
        var pitches = Set<Int>()
        var held = Set<Key>()
        var edited = false
    }
    private var pitchGroup: PitchGroup?
    private var task: Task<Void, Never>?
    let catalogue: MutopiaBrowser
    var onlineSource: MutopiaCredit? { downloaded?.credit }
    init(client: MutopiaClient = .init()) { catalogue = MutopiaBrowser(client: client) }
    lazy var review: Studio = {
        let s = Studio()
        s.audio.disabled = true
        s.labels = false
        s.guide = .off
        s.page = .score
        return s
    }()
    var isPDF: Bool { source?.pathExtension.lowercased() == "pdf" }
    var title: String {
        switch phase {
        case .choose: return "导入乐谱"
        case .mutopia: return "搜索 Mutopia 曲谱"
        case .source: return isPDF ? "选择要识别的页码" : "检查谱面"
        case .reading: return "本机识谱"
        case .edit: return existing ? "校对乐谱" : "试听与校对"
        }
    }
    var selected: StaffNote? {
        guard let i = pick, draft.parts.indices.contains(i) else { return nil }
        return draft.parts[i]
    }
    var start: Double { Double((bar - 1) * draft.meter) }
    var end: Double { Double(bar * draft.meter) }
    var indices: [Int] {
        let list = draft.parts
        return list.indices.filter { list[$0].beat >= start && list[$0].beat < end }
    }
    var draftCount: Int { draft.parts.count }
    var canSave: Bool { draftCount > 0 && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var issues: [String] {
        var w = draft.warnings.filter {
            !$0.hasPrefix("请核对第 ") && !$0.hasPrefix("两次识别有 ") && !$0.contains("小节时值或声部待核对")
        }
        if draft.parts.contains(where: { !(36...96).contains($0.pitch) })
            && !w.contains(where: { $0.contains("音域") || $0.contains("61 键") })
        {
            w.insert("有音符在 CT-S300 默认 61 键以外。请核对谱号与八度记号，可选段或分手练习。", at: 0)
        }
        return w
    }
    func clear(_ m: Studio) {
        stop(m)
        cancel()
        phase = .choose
        warning = ""
        source = nil
        thumb = nil
        page = 1
        pages = 1
        options = ScanOptions()
        keepSource = true
        existing = false
        scanTitle = nil
        scanName = nil
        scanCredit = nil
        downloaded = nil
        recordingPitch = false
        showIssues = false
        replacement = nil
        zoom = 1
        draft = Lesson.library[0]
        pick = nil
        restSelection = nil
        bar = 1
        undoStack = []
        phraseAnchor = nil
    }
    func cancel() {
        catalogue.cancel()
        token = UUID()
        task?.cancel()
        task = nil
        if phase == .reading { returnFromReading() }
    }
    func endSession() {
        cancel()
        downloaded = nil
    }
    private func returnFromReading() {
        if downloaded != nil && !isPDF {
            source = nil
            downloaded = nil
            scanCredit = nil
            scanTitle = nil
            scanName = nil
            phase = .mutopia
        } else {
            phase = thumb == nil && downloaded == nil ? .choose : .source
        }
    }
    var canBrowseMutopia: Bool { phase == .choose || phase == .mutopia }
    func browseMutopia() {
        guard canBrowseMutopia else { return }
        warning = ""
        catalogue.problem = ""
        phase = .mutopia
    }
    func importMutopia(_ piece: Mutopia.Piece, _ format: Mutopia.Format, _ m: Studio) {
        guard phase == .mutopia, m.panel == .importing else { return }
        catalogue.download(piece, format) { [weak self, weak m] file in
            guard let self, let m, self.phase == .mutopia, m.panel == .importing else { return }
            self.load(file.url, m, download: file)
        }
    }
    func chooseFile(_ m: Studio) {
        let dialog = NSOpenPanel()
        dialog.allowedContentTypes =
            [.pdf, .png, .jpeg, .heic, .tiff, .xml, .midi]
            + ["musicxml", "mxl", "heif", "webp", "midi"].compactMap { UTType(filenameExtension: $0) }
        dialog.canChooseDirectories = false
        dialog.allowsMultipleSelection = false
        dialog.prompt = "打开乐谱"
        if dialog.runModal() == .OK, let file = dialog.url { load(file, m) }
    }
    func load(_ file: URL, _ m: Studio, download: MutopiaFile? = nil) {
        do {
            let count = try Recognition.inspect(file)
            clear(m)
            source = file
            if let download {
                downloaded = download
                scanCredit = download.credit
                scanTitle = String(download.credit.name.prefix(140))
                scanName = file.lastPathComponent
            }
            if count == 0 {
                read()
                return
            }
            pages = count
            options.last = min(count, 40)
            if !isPDF { options.deskew = true }
            phase = .source
            turnTo(1)
        } catch {
            if download != nil {
                catalogue.problem = error.localizedDescription
            } else {
                warning = error.localizedDescription
            }
        }
    }
    func rescan(_ l: Lesson, _ m: Studio) {
        guard let url = m.sourceURL(l), let count = try? Recognition.inspect(url), count > 0 else {
            warning = "找不到本机原谱副本，请重新选择文件。"
            return
        }
        clear(m)
        source = url
        scanTitle = String(l.title.prefix(130)) + " · 重新识别"
        scanName = l.originalName
        scanCredit = l.mutopia
        pages = count
        options.first = cap(l.sourceFirst ?? 1, 1, count)
        // Older imports only recorded successfully recognised pages.
        options.last = cap(l.sourceLast ?? count, options.first, min(count, options.first + 39))
        options.turn = l.sourceTurn ?? 0
        options.deskew = l.sourceDeskew ?? !isPDF
        turnTo(options.first)
        read()
    }
    func turnTo(_ number: Int) {
        guard let source, !Recognition.digital.contains(source.pathExtension.lowercased()) else {
            thumb = nil
            return
        }
        page = cap(number, 1, pages)
        if !isPDF, options.deskew,
            let bitmap = try? Recognition.bitmap(
                source, longEdge: 2300, turn: options.turn, enhance: false, deskew: true)
        {
            thumb = NSImage(cgImage: bitmap, size: .init(width: bitmap.width, height: bitmap.height))
        } else {
            thumb = Recognition.thumbnail(source, page: page, turn: options.turn, size: 2300)
        }
        if thumb == nil { warning = "这一页无法预览，可换用清晰图片。" }
    }
    func read() {
        guard let url = source else { return }
        cancel()
        let id = UUID()
        token = id
        let params = options
        progress = ScanProgress("准备文件", 0.01)
        phase = .reading
        warning = ""
        let update: @Sendable (ScanProgress) -> Void = { [weak self] value in
            Task { @MainActor [weak self] in
                guard let self, self.phase == .reading, self.token == id else { return }
                self.progress = value
            }
        }
        let job = Task.detached(priority: .userInitiated) {
            try await Recognition.read(url, options: params, progress: update)
        }
        task = Task { [weak self] in
            do {
                let result = try await withTaskCancellationHandler {
                    try await job.value
                } onCancel: {
                    job.cancel()
                }
                guard let self, self.token == id, !Task.isCancelled else { return }
                var scanned = result
                if let name = self.scanTitle {
                    scanned.title = name
                    scanned.originalName = self.scanName
                    scanned.mutopia = self.scanCredit
                }
                self.startEdit(scanned)
            } catch {
                guard let self, self.token == id else { return }
                self.returnFromReading()
                if self.phase == .mutopia {
                    self.catalogue.problem = error.localizedDescription
                } else {
                    self.warning = error.localizedDescription
                }
            }
        }
    }
    /// All library and practice entry points share one draft. A click on the
    /// original page must resolve against the edited notes, including rests.
    func requestEdit(
        _ lesson: Lesson, _ m: Studio, at bar: Int? = nil, anchor: SourceAnchor? = nil, rescan: Bool = false
    ) {
        guard lesson.isImport, !m.live, !m.playing, !m.mic.armed else { return }
        let target = EditTarget(lesson: lesson, bar: bar, anchor: anchor, rescan: rescan)
        m.panel = .importing
        if phase == .edit, existing, draft.id == lesson.id, !rescan {
            stop(m)
            positionEditor(target, m, resuming: true)
        } else if phase == .edit || phase == .source || phase == .reading {
            replacement = target
        } else {
            openEditor(target, m)
        }
    }
    func openEditor(_ target: EditTarget, _ m: Studio) {
        replacement = nil
        if target.rescan {
            rescan(target.lesson, m)
        } else {
            edit(target.lesson, m)
            positionEditor(target, m, resuming: false)
        }
    }
    private func positionEditor(_ target: EditTarget, _ m: Studio, resuming: Bool) {
        if let point = target.anchor,
            let event = draft.sourceEvent(page: point.page, x: point.x, y: point.y)
        {
            focus(event)
            return
        }
        guard let b = target.bar, !resuming || b != bar else { return }
        if b != bar { jump(b) }
        guard target.anchor == nil, m.page == .score, m.lesson.id == draft.id else { return }
        if let step = m.freeStep, step.beat >= start, step.beat < end,
            let current = draft.parts.first(where: { n in
                n.beat == step.beat && step.keys.contains { $0.pitch == n.pitch && $0.hand == n.hand }
            })
        {
            select(current)
            return
        }
        guard m.hands != .both else { return }
        // Ties may give the sounding target a longer duration than the printed note.
        let notes = draft.parts.filter { $0.hand == m.hands && $0.beat >= start && $0.beat < end }
        if let goal = m.needed.first,
            let current = notes.first(where: { $0.beat == goal.beat && $0.pitch == goal.pitch })
        {
            select(current)
        } else if let rest = barRests.filter({ $0.hand == m.hands }).min(by: { $0.beat < $1.beat }),
            rest.beat < (notes.first?.beat ?? end)
        {
            selectRest(rest)
        } else if let note = notes.first {
            select(note)
        }
    }
    func edit(_ lesson: Lesson, _ m: Studio) {
        clear(m)
        existing = true
        if let url = m.sourceURL(lesson), let count = try? Recognition.inspect(url) {
            source = url
            pages = max(1, count)
            options.first = lesson.sourceFirst ?? 1
            options.last = lesson.sourceLast ?? pages
            options.turn = lesson.sourceTurn ?? 0
            options.deskew = lesson.sourceDeskew ?? false
            if count > 0 { turnTo(options.first) }
        }
        var copy = lesson
        copy.tempo = m.practiceSpeeds[lesson.id] ?? lesson.tempo
        startEdit(copy)
    }
    func startEdit(_ l: Lesson) {
        draft = l
        initialTempo = l.tempo
        initialOrder = l.playOrder
        draft.checkBars = Set(l.checkBars.filter { (1...l.bars).contains($0) }).sorted()
        if let history = l.confirmedReviews {
            let pending = Set(draft.checkBars)
            let valid = history.filter { (1...l.bars).contains($0.key) && !pending.contains($0.key) }
            draft.confirmedReviews = valid.isEmpty ? nil : valid
        }
        ScoreAudit.refresh(&draft, opening: true)
        undoStack = []
        phraseAnchor = nil
        recordingPitch = false
        showIssues = false
        warning = ""
        phase = .edit
        zoom = 1
        quantum =
            l.parts.contains(where: {
                abs(($0.beat * 3).rounded() - $0.beat * 3) < 0.001 && abs($0.beat.rounded() - $0.beat) > 0.002
            }) ? 1 / 3 : 0.25
        loadReview()
        jump(draft.checkBars.first ?? 1)
    }
    /// While a draft is closed the player can still change tempo and order.
    /// Refresh inherited values only. Undoing a note edit must not roll back
    /// a separately saved playback order.
    func resumeDraft(_ m: Studio) {
        guard phase == .edit, existing, let saved = m.imported.first(where: { $0.id == draft.id }) else { return }
        if draft.tempo == initialTempo {
            initialTempo = m.practiceSpeeds[saved.id] ?? saved.tempo
            draft.tempo = initialTempo
        }
        if saved.playOrder != initialOrder, draft.playOrder == initialOrder {
            for i in undoStack.indices where undoStack[i].order == initialOrder {
                undoStack[i].order = saved.playOrder
            }
            initialOrder = saved.playOrder
            draft.playOrder = initialOrder
            review.imported = [draft]
        }
    }
    private func loadReview() {
        review.imported = [draft]
        review.invalidateScore()
        review.lessonIndex = Lesson.library.count
        review.hands = .both
        review.throughBar = nil
    }
    // Moving between notes should not rebuild every phrase and tie in the score.
    private func syncReview() {
        if review.loopBar != bar { review.loopBar = bar }
        review.cursor = review.stepIndex(at: restSelection?.beat ?? selected?.beat ?? start)
    }
    func jump(_ to: Int) {
        guard !listening else { return }
        if bar != to {
            warning = ""
            recordingPitch = false
        }
        bar = cap(to, 1, draft.bars)
        pick = indices.first
        restSelection = pick == nil ? barRests.first : nil
        if pick == nil { recordingPitch = false }
        let sheet = draft.sourcePages.lastIndex(where: { $0 <= bar }) ?? 0
        let desired = cap(
            draft.systems?.first(where: { $0.contains(bar) })?.page ?? ((draft.sourceFirst ?? options.first) + sheet),
            1, pages)
        if desired != page && thumb != nil { turnTo(desired) }
        syncReview()
    }
    func select(_ n: StaffNote) {
        restSelection = nil
        pick = draft.parts.firstIndex(of: n)
        syncReview()
    }
    func stepNote(_ direction: Int) {
        let list = draft.parts
        guard !list.isEmpty else { return }
        let i = cap((pick ?? 0) + direction, 0, list.count - 1)
        let b = Int(list[i].beat / Double(draft.meter)) + 1
        if b != bar { jump(b) }
        pick = i
        restSelection = nil
        syncReview()
    }
    private func snapshot() {
        pitchGroup = nil
        phraseAnchor = nil
        let item = Revision(
            notes: draft.parts, rests: draft.restMarks, pedals: draft.pedalSigns, order: draft.playOrder,
            checks: draft.checkBars,
            reasons: draft.reviewReasons,
            confirmed: draft.confirmedReviews,
            verified: draft.verifiedBars,
            pick: pick, rest: restSelection, bar: bar)
        if undoStack.count >= 32 { undoStack.removeFirst() }
        undoStack.append(item)
    }
    func undo() {
        guard !listening, let v = undoStack.popLast() else { return }
        restoreNotation(v)
        loadReview()
        jump(v.bar)
        pick = v.pick
        restSelection = v.rest
        syncReview()
    }
    private func restoreNotation(_ v: Revision) {
        draft.engraved = v.notes
        draft.restMarks = v.rests
        draft.pedalSigns = v.pedals
        draft.playOrder = v.order
        phraseAnchor = nil
        draft.checkBars = v.checks
        draft.reviewReasons = v.reasons
        draft.confirmedReviews = v.confirmed
        draft.verifiedBars = v.verified
        warning = ""
    }
    func setOrder(_ order: PlayOrder?) throws {
        guard !listening else { throw ScoreFailure("请先停止试听。") }
        let checked = try order?.checked(for: draft)
        if checked != draft.playOrder { reviseNotation { $0.playOrder = checked } }
    }
    func reviseNotation(_ edit: (inout Lesson) -> Void) {
        snapshot()
        edit(&draft)
        warning = ""
        loadReview()
        syncReview()
    }
    private func put(_ proposed: StaffNote?, replacing: Int?, recordUndo: Bool = true, adding: [StaffNote] = []) {
        var note = proposed
        let priorFindings = recordUndo ? currentFindings : nil
        var list = draft.parts
        let old = replacing.flatMap { list.indices.contains($0) ? list.remove(at: $0) : nil }
        let links = draft.curves()
        if let old, old.hand != note?.hand || old.beat != note?.beat {
            for link in links where link.kind == .slur && (link.from == old || link.to == old) {
                if let note, note.hand == old.hand,
                    link.from == old ? note.beat < link.to.beat : note.beat > link.from.beat
                {
                    continue
                }
                link.detachPhrase(from: &list)
                note?
                    .changeSymbols { symbols in
                        symbols.slurs.removeAll {
                            $0.number == link.number && $0.kind == (link.from == old ? .start : .stop)
                        }
                    }
            }
        }
        if let note {
            guard
                note == old
                    || !list.contains(where: {
                        $0.beat == note.beat && $0.pitch == note.pitch && $0.hand == note.hand
                            && $0.voice == note.voice
                    })
            else {
                warning = "同一拍已经有这个音。"
                return
            }
            list.append(note)
            list.append(contentsOf: adding)
        }
        // A long tie into a chord can depend on the continuation
        // underneath it. Keep only previously valid dependent pairs.
        let overlaps =
            links
            .filter { a in
                a.kind == .tie && a.from.beat + a.from.length < a.to.beat - 0.001
                    && Int(a.from.beat) / draft.meter + 1 == bar && Int(a.to.beat) / draft.meter + 1 == bar
            }
        if recordUndo { snapshot() }
        warning = ""
        if let old {
            // Detach the other endpoint only if the relationship was broken.
            if old.tieIn
                && (note?.tieIn != true || note?.pitch != old.pitch || note?.beat != old.beat
                    || note?.hand != old.hand)
            {
                if let mate = links.first(where: { $0.kind == .tie && $0.to == old })?.from,
                    let i = list.firstIndex(of: mate)
                {
                    list[i].tieOut = false
                }
            }
            if old.tieOut
                && (note?.tieOut != true || note?.pitch != old.pitch || note?.beat != old.beat
                    || note?.length != old.length || note?.hand != old.hand)
            {
                if let mate = links.first(where: { $0.kind == .tie && $0.from == old })?.to,
                    let i = list.firstIndex(of: mate)
                {
                    list[i].tieIn = false
                }
            }
        }
        if let note, note.tieOut {
            let matches = list.indices.filter { draft.tieSpan(note, list[$0]) }
            if let i = matches.first(where: { list[$0].voice == note.voice })
                ?? (matches.count == 1 ? matches.first : nil)
            {
                list[i].tieIn = true
            }
        }
        list.sort(by: StaffNote.order)
        let chosen = note.flatMap { list.firstIndex(of: $0) }
        draft.engraved = list
        // Preserve every other rest, including rests in concurrent voices.
        if let note, old?.beat != note.beat || old?.length != note.length || old?.hand != note.hand {
            draft.restMarks = draft.restMarks.flatMap {
                $0.subtracting(hand: note.hand, voice: note.voice, from: note.beat, to: note.beat + note.length)
            }
        }
        restSelection = nil
        for link in overlaps {
            func same(_ a: StaffNote, _ b: StaffNote) -> Bool {
                a.hand == b.hand && a.pitch == b.pitch && a.beat == b.beat && a.voice == b.voice
            }
            guard let i = list.firstIndex(where: { same($0, link.from) && $0.tieOut }),
                let j = list.firstIndex(where: { same($0, link.to) && $0.tieIn }),
                !draft.tieSpan(list[i], list[j])
            else { continue }
            list[i].tieOut = false
            list[j].tieIn = false
            draft.engraved = list
            if !draft.checkBars.contains(bar) {
                requestReview("和弦的连线已改变，请核对后续音是否需要重新按键")
            }
        }
        if note != nil {
            pick = chosen
        } else {
            pick = indices.first(where: { $0 >= (replacing ?? 0) }) ?? indices.last
        }
        if recordUndo {
            auditCorrection(previous: priorFindings)
            loadReview()
            syncReview()
        }
    }
    private func repitched(_ original: StaffNote, to pitch: Int) -> StaffNote {
        guard pitch != original.pitch else { return original }
        var n = original
        n.accidental = nil
        n.printedAccidental = nil
        n.cancelBeforeAlteration = nil
        n.spelling = nil
        n.key = Target(cap(pitch, 0, 127), 0, n.length)
        n.tieIn = false
        n.tieOut = false
        return n
    }
    func modify(pitch: Int? = nil, beat: Double? = nil, length: Double? = nil, hand: Hand? = nil, tieOut: Bool? = nil)
    {
        guard var n = selected else { return }
        if let pitch { n = repitched(n, to: pitch) }
        if let beat {
            guard notatedBounds.contains(beat.roundedToTick) else {
                warning = "落点超出原谱实际写出的拍数。"
                return
            }
            n.beat = beat.roundedToTick
        }
        if let hand, hand != n.hand {
            n.hand = hand
            n.voice =
                draft.parts.first(where: { $0.hand == hand && $0.beat >= start && $0.beat < end })?.voice
                ?? (hand == .left ? 5 : 1)
            n.tieIn = false
            n.tieOut = false
        }
        if beat != nil {
            n.tieIn = false
            n.tieOut = false
        }
        if length != nil { n.tieOut = false }
        if let tieOut { n.tieOut = tieOut }
        if length != nil || beat != nil {
            let d = cap((length ?? n.length).roundedToTick, 1.0 / 10080, notatedBounds.upperBound - n.beat)
            n.key = Target(n.pitch, n.finger, d)
        }
        if let old = selected, n.beat != old.beat || n.length != old.length || n.hand != old.hand {
            n.rhythm = nil
        }
        if n != selected { put(n, replacing: pick) }
    }
    var nextReview: Int? {
        draft.checkBars.first(where: { $0 > bar }) ?? draft.checkBars.first(where: { $0 < bar })
    }
    func reviewReason(_ index: Int) -> String {
        draft.reviewReasons?[index] ?? "请核对时值和声部"
    }
    func confirmBar() {
        guard phase == .edit, !listening, draft.checkBars.contains(bar) else { return }
        snapshot()
        warning = ""
        recordingPitch = false
        var history = draft.confirmedReviews ?? [:]
        history[bar] = reviewReason(bar)
        draft.confirmedReviews = history
        draft.checkBars.removeAll { $0 == bar }
        draft.reviewReasons?[bar] = nil
        if draft.reviewReasons?.isEmpty == true { draft.reviewReasons = nil }
        review.imported = [draft]
        // Keep the exact note or rest selected on the final confirmation.
        if let nextReview { jump(nextReview) }
    }
    func reopenBar() {
        guard phase == .edit, !listening, let reason = draft.confirmedReviews?[bar] else { return }
        snapshot()
        warning = ""
        requestReview(reason)
        review.imported = [draft]
    }
    private func requestReview(_ reason: String) {
        if !draft.checkBars.contains(bar) {
            draft.checkBars.append(bar)
            draft.checkBars.sort()
        }
        draft.confirmedReviews?[bar] = nil
        if draft.confirmedReviews?.isEmpty == true { draft.confirmedReviews = nil }
        var reasons = draft.reviewReasons ?? [:]
        reasons[bar] = reason
        draft.reviewReasons = reasons
    }
    var canTie: Bool {
        guard let n = selected else { return false }
        return n.tieOut
            || draft.parts.contains {
                draft.tieSpan(n, $0)
            }
    }
    var canRemoveUnpaired: Bool {
        guard let pick, selected?.tremolo?.paired == true else { return false }
        return draft.unresolvedTremoloIndices.contains(pick)
    }
    private func removeUnpaired(_ index: Int) {
        reviseNotation { lesson in
            var notes = lesson.parts
            notes[index].changeSymbols { $0.tremolo = nil }
            // The mark can carry its own 2:1 timing scale. Drop just that
            // factor. Keep the exact elapsed value and any other group.
            if var r = notes[index].rhythm {
                r.modification = r.modification?.withoutTremolo
                let written =
                    r.elapsed.quarters * Double(r.modification?.actual ?? 1) / Double(r.modification?.normal ?? 1)
                let unit = NoteUnit.matching(quarters: written)
                r.unit = unit?.0
                r.dots = unit?.1 ?? 0
                r.normalUnit = nil
                r.normalDots = 0
                notes[index].rhythm = r
            }
            lesson.engraved = notes
            let b = Int(notes[index].beat) / lesson.meter + 1
            guard !lesson.unresolvedTremolos.contains(b) else { return }
            func updated(_ reason: String) -> String {
                let kept = reason.components(separatedBy: "。").filter { $0 != Tremolo.review }
                return kept.isEmpty ? "已移除未配对的双音交替记号，请对照原谱确认" : kept.joined(separator: "。")
            }
            if let reason = lesson.reviewReasons?[b] { lesson.reviewReasons?[b] = updated(reason) }
            if let reason = lesson.confirmedReviews?[b] { lesson.confirmedReviews?[b] = updated(reason) }
        }
    }
    func setRepetitions(_ strokes: Int?) {
        guard !listening, let n = selected else { return }
        if n.tremolo?.paired == true {
            if strokes == nil, canRemoveUnpaired, let pick { removeUnpaired(pick) }
            return
        }
        let chord = selectedChord
        guard !chord.contains(where: { $0.tremolo?.paired == true }) else { return }
        guard
            strokes == nil
                || ((1...4).contains(strokes!) && chord.allSatisfy({ $0.graces.isEmpty && !$0.tieIn && !$0.tieOut }))
        else {
            warning = "先核对同一和弦上的延音线和倚音，再设置轮指。"
            return
        }
        let value = strokes.map { Tremolo(kind: .single, strokes: $0) }
        let position = pick
        reviseNotation { lesson in
            var keys = lesson.parts
            for i in keys.indices where chord.contains(keys[i]) {
                keys[i].changeSymbols { $0.tremolo = value }
            }
            lesson.engraved = keys
        }
        pick = position
        syncReview()
    }
    func toggle(_ sign: ScoreSign) {
        guard var n = selected else { return }
        n.changeSymbols { v in
            if v.signs.contains(sign) {
                v.signs.remove(sign)
                if sign == .trill {
                    v.signs.remove(.trembleStart)
                    v.signs.remove(.trembleEnd)
                }
            } else {
                if ScoreSign.release.contains(sign) { v.signs.subtract(ScoreSign.release) }
                if ScoreSign.emphasis.contains(sign) { v.signs.subtract(ScoreSign.emphasis) }
                if sign == .fermata { v.signs.remove(.invertedFermata) }
                if sign == .invertedFermata { v.signs.remove(.fermata) }
                v.signs.insert(sign)
            }
        }
        put(n, replacing: pick)
    }
    func editGrace(_ index: Int?, pitch: Int? = nil, after: Bool = false) {
        guard var n = selected else { return }
        n.changeSymbols { v in
            if let index, v.graces.indices.contains(index) {
                if let pitch {
                    v.graces[index].pitch = cap(pitch, 0, 127)
                    v.graces[index].spelling = nil
                    v.graces[index].accidental = nil
                    v.graces[index].showAccidental = isBlack(v.graces[index].pitch)
                } else {
                    let removed = v.graces.remove(at: index)
                    for link in removed.slurs ?? [] {
                        v.slurs.removeAll { $0.number == link.number && $0.kind != link.kind }
                    }
                }
            } else if let pitch, v.graces.count < 16 {
                let p = cap(pitch, 0, 127)
                let insert = after ? v.graces.count : (v.graces.firstIndex(where: { $0.after }) ?? v.graces.count)
                v.graces.insert(
                    GraceNote(pitch: p, slash: true, after: after, showAccidental: isBlack(p)), at: insert)
            }
        }
        put(n, replacing: pick)
    }
    func updateGrace(_ index: Int, slash: Bool? = nil, flags: Int? = nil) {
        guard var n = selected, n.graces.indices.contains(index) else { return }
        n.changeSymbols { v in
            if let slash { v.graces[index].slash = slash }
            if let flags { v.graces[index].flags = cap(flags, 1, 3) }
        }
        if let old = selected, n.beat != old.beat || n.length != old.length || n.hand != old.hand {
            n.rhythm = nil
        }
        if n != selected { put(n, replacing: pick) }
    }
    func insert() { insert(at: chosenBeat) }
    func insertAfter() {
        guard let note = selected else { return }
        let next = (note.beat + note.length).roundedToTick
        guard notatedBounds.contains(next) else {
            warning = "这个音已到小节末尾，请到下一小节加音。"
            return
        }
        insert(at: next)
    }
    private func insert(at t: Double) {
        guard !listening, notatedBounds.contains(t) else { return }
        let last = selected
        let bounds = notatedBounds
        let hand = restSelection?.hand ?? last?.hand ?? .right
        var p = last?.pitch ?? (hand == .right ? 60 : 48)
        let taken = Set(draft.parts.filter { abs($0.beat - t) < 0.00001 && $0.hand == hand }.map(\.pitch))
        if taken.contains(p) {
            // Prefer a third in the written key. The new tone stays selected
            // so the player can immediately change it by hand or via MIDI.
            let tonic = draft.fifths(at: bar, offset: t - start) * 7
            let wanted =
                [p + 3, p + 4]
                .first {
                    [0, 2, 4, 5, 7, 9, 11].contains(($0 - tonic + 60) % 12) && !taken.contains($0)
                } ?? p + 3
            let choices: [Int] = (0...127).filter { !taken.contains($0) }
            if let best = choices.min(by: { a, b in abs(a - wanted) < abs(b - wanted) }) { p = best }
        }
        var new = StaffNote(
            beat: t.roundedToTick,
            key: Target(p, 0, min(restSelection?.length ?? last?.length ?? 1, bounds.upperBound - t)),
            hand: hand)
        new.voice =
            restSelection?.voice ?? last?.voice ?? draft.restMarks.first(where: {
                $0.hand == hand && $0.beat <= t && $0.beat + $0.length > t
            }
            )?
            .voice ?? 1
        if let last, t == last.beat {
            new.beat = last.beat
            new.key = Target(p, 0, last.length)
            new.rhythm = last.rhythm
        } else {
            new.rhythm = restSelection?.rhythm
        }
        new.anchor = restSelection?.anchor
        if let up = restSelection?.fermata {
            new.changeSymbols { $0.signs.insert(up ? .fermata : .invertedFermata) }
        }
        put(new, replacing: nil)
    }
    func remove() {
        guard let pick else { return }
        put(nil, replacing: pick)
    }
    func endPitchGroup() { pitchGroup = nil }
    /// Apply the first attack immediately. Overlapping attacks within 120 ms
    /// refine the same edit, using the device clock even if UI work was slow.
    func editPitch(_ pitch: Int, event: KeyMessage, on m: Studio) {
        guard phase == .edit, recordingPitch, !listening, replacement == nil, selected != nil else {
            endPitchGroup()
            return
        }
        let key = PitchGroup.Key(channel: event.channel, pitch: pitch)
        if event.kind == .up {
            pitchGroup?.held.remove(key)
            if pitchGroup?.held.isEmpty == true { endPitchGroup() }
            return
        }
        guard event.kind == .down else { return }
        var group: PitchGroup
        if let current = pitchGroup, (0...0.12).contains(event.time - current.start) {
            group = current
        } else {
            stop(m)
            group = PitchGroup(start: event.time)
        }
        group.held.insert(key)
        if group.pitches.insert(pitch).inserted {
            if m.monitoring && !m.routePaused { sound([pitch], m) }
            applyPitches(&group)
        }
        pitchGroup = group
    }
    private func applyPitches(_ group: inout PitchGroup) {
        // Always rebuild from the original note. A higher chord tone can
        // arrive before the tied or annotated pitch that should be retained.
        if group.edited, let original = undoStack.last {
            restoreNotation(original)
            pick = original.pick
        }
        guard let note = selected, let pick else { return }
        let existing = Set(
            draft.parts
                .filter {
                    $0.beat == note.beat && $0.hand == note.hand && $0.voice == note.voice && $0.pitch != note.pitch
                }
                .map(\.pitch))
        let pitches = group.pitches.subtracting(existing).sorted()
        guard let primary = pitches.min(by: { abs($0 - note.pitch) < abs($1 - note.pitch) }) else {
            warning = "同一拍已经有这个音。"
            return
        }
        warning = ""
        guard primary != note.pitch || pitches.count > 1 else { return }
        let added = pitches.filter { $0 != primary }
            .map {
                StaffNote(
                    beat: note.beat, key: Target($0, 0, note.length), hand: note.hand,
                    voice: note.voice, rhythm: note.rhythm)
            }
        let before = currentFindings
        if !group.edited { snapshot() }
        put(repitched(note, to: primary), replacing: pick, recordUndo: false, adding: added)
        group.edited = true
        auditCorrection(previous: before)
        loadReview()
        syncReview()
    }
    func stop(_ m: Studio) {
        endPitchGroup()
        playToken = UUID()
        if listening { review.stopReplay() }
        listening = false
        m.audio.silence()
    }
    func audition(_ p: Int, _ m: Studio) { audition([p], m) }
    func audition(_ pitches: [Int], _ m: Studio) {
        stop(m)
        guard !m.routePaused else {
            warning = "Mac 输出已更改，先确认耳机输出再试听。"
            return
        }
        sound(pitches, m)
    }
    private func sound(_ pitches: [Int], _ m: Studio) {
        let key = playToken
        for pitch in pitches { m.audio.note(pitch, velocity: 78) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.48) { [weak self, weak m] in
            guard self?.playToken == key else { return }
            for pitch in pitches { m?.audio.release(pitch) }
        }
    }
    func listen(_ m: Studio) {
        if listening {
            stop(m)
            return
        }
        stop(m)
        guard !m.routePaused else {
            warning = "Mac 输出已更改，先确认耳机输出再试听。"
            return
        }
        // The editor keeps the user's selection. Its temporary score follows
        // the same bar, tie, grace, rest and pedal clock as the full demo.
        syncReview()
        review.tempo = draft.tempo
        review.replay(demo: true, output: m.audio) { [weak self] in
            self?.listening = false
        }
        listening = review.playing
    }
    func save(_ m: Studio) {
        stop(m)
        do {
            let moved = existing
            var value = draft
            if existing, value.tempo == initialTempo, let saved = m.imported.first(where: { $0.id == value.id }) {
                value.tempo = saved.tempo
            }
            try m.storeScore(value, source: keepSource ? source : nil)
            if moved && draft.tempo != initialTempo && m.tempo != draft.tempo { m.setPracticeTempo(draft.tempo) }
            m.show(moved ? "已保存校对结果。" : "已加入曲库。可以自由弹奏，或点「开始练习」跟谱。")
            clear(m)
        } catch { warning = error.localizedDescription }
    }
}

extension ImportModel {
    // A correction can itself uncover a missing rest in a printed score.
    // Keep explicit confirmation separate from passing a duration check.
    var timingIssue: String? { currentFindings?.timing }
    private var currentFindings: ScoreAudit.Findings? {
        guard let systems = draft.systems else { return nil }
        let part = ScoreAudit.Bar(
            notes: draft.parts.filter { $0.beat >= start && $0.beat < end },
            rests: draft.restMarks.filter { $0.beat >= start && $0.beat < end })
        let bounds = notatedBounds
        let heads = systems.lazy.flatMap(\.measures).first { $0.bar == self.bar }?.opticalHeads
        return part.findings(
            draft.validHands.filter { $0 != .both }, from: bounds.lowerBound,
            to: bounds.upperBound, origin: start, expected: heads)
    }
    private func auditCorrection(previous: ScoreAudit.Findings?) {
        guard let previous, let live = currentFindings, live != previous else { return }
        let prior = draft.reviewReasons?[bar] ?? draft.confirmedReviews?[bar]
        let reason = live.updating(prior, after: previous)
        let uncovered =
            (live.timing != nil && live.timing != previous.timing)
            || (live.heads != nil && live.heads != previous.heads)
        if uncovered {
            draft.verifiedBars?.removeAll { $0 == bar }
            requestReview(reason)
        } else if draft.checkBars.contains(bar) {
            requestReview(reason)
        } else if draft.confirmedReviews?[bar] != nil {
            draft.confirmedReviews?[bar] = reason
        }
    }

    var barRests: [RestMark] {
        draft.restMarks.filter { $0.hidden != true && $0.beat >= start && $0.beat < end }
    }
    var notatedBounds: Range<Double> {
        if let part = draft.shortBars?.first(where: { $0.bar == bar }) {
            return part.pickup ? (end - part.beats)..<end : start..<(start + part.beats)
        }
        return start..<end
    }
    func selectRest(_ rest: RestMark) {
        guard rest.beat >= start, rest.beat < end, rest.hidden != true else { return }
        recordingPitch = false
        pick = nil
        restSelection = rest
        warning = ""
        syncReview()
    }
    func voices(_ hand: Hand) -> [Int] {
        let ns = draft.parts.filter { $0.hand == hand && $0.beat < end && $0.beat + $0.length > start }
        let vs = Set(ns.map(\.voice) + barRests.filter { $0.hand == hand }.compactMap(\.voice))
        return vs.isEmpty ? [hand == .left ? 5 : 1] : vs.sorted()
    }
    /// Only suggest silence where this particular voice leaves room.
    /// Never fill the unwritten part of a pickup or a shortened ending.
    func openings(_ hand: Hand, ignoring current: RestMark? = nil) -> [RestMark] {
        let range = notatedBounds
        let ns = draft.parts.filter { $0.hand == hand && $0.beat < end && $0.beat + $0.length > start }
        let rs = barRests.filter { $0.hand == hand && $0 != current }
        var gaps = [RestMark]()
        for v in voices(hand) {
            var occupied = ns.filter { $0.voice == v }.map { ($0.beat, $0.beat + $0.length) }
            occupied += rs.filter { $0.voice == nil || $0.voice == v }.map { ($0.beat, $0.beat + $0.length) }
            occupied.sort { $0.0 < $1.0 }
            occupied.append((range.upperBound, range.upperBound))
            var t = range.lowerBound
            for (on, off) in occupied {
                let length = (min(range.upperBound, on) - t).roundedToTick
                if length > 0 {
                    gaps.append(
                        .init(
                            beat: t, length: length, hand: hand, voice: v,
                            fullBar: length == Double(draft.meter) ? true : nil))
                }
                t = max(t, off)
            }
        }
        return gaps.sorted { $0.beat < $1.beat }
    }

    func insertRest(_ gap: RestMark) {
        var r = gap
        let full = r.length == Double(draft.meter)
        if !full {
            let quarter = Double(draft.denominator) / 4
            let choices = [4.0, 3, 2, 1.5, 1, 0.75, 0.5, 0.375, 1.0 / 3, 0.25, 0.1875, 1.0 / 6, 0.125]
            r.length = choices.map { $0 * quarter }.first(where: { $0 <= gap.length + 0.00001 }) ?? gap.length
        }
        putRest(r, replacing: nil)
    }
    func editRest(beat: Double? = nil, length: Double? = nil, hand: Hand? = nil, voice: Int? = nil) {
        guard let old = restSelection else { return }
        var r = old
        if let hand, hand != old.hand {
            r.hand = hand
            r.voice =
                openings(hand)
                .first(where: {
                    $0.beat <= r.beat + 0.00001 && $0.beat + $0.length >= r.beat + r.length - 0.00001
                })?
                .voice ?? voices(hand).first
        }
        if let voice { r.voice = voice }
        if let beat { r.beat = beat.roundedToTick }
        if let length { r.length = length.roundedToTick }
        r.fullBar = r.length == Double(draft.meter) ? true : nil
        if r != old {
            r.rhythm = nil
            putRest(r, replacing: old)
        }
    }
    func setRestHold(_ above: Bool?) {
        guard let old = restSelection, old.fermata != above else { return }
        var r = old
        r.fermata = above
        putRest(r, replacing: old)
    }
    /// The replacement is one edit. A chord has one rhythm event, so the
    /// command explicitly names its size before replacing the whole attack.
    var selectedChord: [StaffNote] {
        guard let n = selected else { return [] }
        return draft.parts.filter {
            $0.hand == n.hand && $0.voice == n.voice && $0.beat == n.beat && $0.length == n.length
        }
    }
    func replaceWithRest() {
        guard !listening, let n = selected else { return }
        let chord = selectedChord
        let end = n.beat + n.length
        let overlap = draft.parts.contains {
            $0.hand == n.hand && $0.voice == n.voice && !chord.contains($0)
                && $0.beat < end - 0.00001 && $0.beat + $0.length > n.beat + 0.00001
        }
        guard !overlap && end <= notatedBounds.upperBound + 0.00001 else {
            warning = "同声部还有持续音，先核对时值或声部再改为休止。"
            return
        }
        let hold: Bool? = n.signs.contains(.fermata) ? true : n.signs.contains(.invertedFermata) ? false : nil
        let value = RestMark(
            beat: n.beat, length: n.length, hand: n.hand, voice: n.voice,
            fermata: hold, fullBar: n.length == Double(draft.meter) ? true : nil, rhythm: n.rhythm, anchor: n.anchor)
        let before = currentFindings
        snapshot()
        for tone in chord {
            guard
                let i = draft.parts.firstIndex(where: {
                    $0.hand == tone.hand && $0.voice == tone.voice && $0.beat == tone.beat
                        && $0.length == tone.length && $0.pitch == tone.pitch
                })
            else { continue }
            put(nil, replacing: i, recordUndo: false)
        }
        let split = draft.restMarks.flatMap {
            $0.subtracting(hand: n.hand, voice: n.voice, from: n.beat, to: end)
        }
        draft.restMarks = (split + [value]).sorted { $0.beat < $1.beat }
        pick = nil
        selectRest(value)
        auditCorrection(previous: before)
        loadReview()
        syncReview()
    }
    func removeRest() {
        guard let r = restSelection else { return }
        putRest(nil, replacing: r)
    }
    private func putRest(_ next: RestMark?, replacing old: RestMark?) {
        let moved =
            old?.beat != next?.beat || old?.length != next?.length || old?.hand != next?.hand
            || old?.voice != next?.voice
        if let next, moved {
            let gaps = openings(next.hand, ignoring: old)
            let valid = voices(next.hand).filter { next.voice == nil || next.voice == $0 }
                .allSatisfy { v in
                    gaps.contains {
                        ($0.voice == v) && next.length > 0 && next.beat >= $0.beat - 0.00001
                            && next.beat + next.length <= $0.beat + $0.length + 0.00001
                    }
                }
            if (next.voice.map { !voices(next.hand).contains($0) } ?? false) || !valid {
                warning = "这里超出可用空拍，或与同声部的音符、休止重叠。"
                return
            }
        }
        snapshot()
        let priorFindings = currentFindings
        var marks = draft.restMarks
        if let old {
            if let i = marks.firstIndex(of: old) { marks.remove(at: i) }
            // Digital imports also display automatic gap rests. Keep an
            // invisible span so an intentional deletion stays deleted.
            if moved && draft.systems == nil {
                var hidden = old
                hidden.hidden = true
                hidden.fermata = nil
                hidden.anchor = nil
                hidden.rhythm = nil
                marks.append(hidden)
            }
        }
        if let next {
            marks = marks.flatMap { r in
                guard r.hidden == true else { return [r] }
                return r.subtracting(hand: next.hand, voice: next.voice, from: next.beat, to: next.beat + next.length)
            }
            marks.append(next)
        }
        draft.restMarks = marks.sorted { $0.beat < $1.beat }
        warning = ""
        restSelection = next
        pick = next == nil ? indices.first : nil
        recordingPitch = false
        auditCorrection(previous: priorFindings)
        loadReview()
        syncReview()
    }
}
extension RestMark {
    func subtracting(hand h: Hand, voice v: Int?, from t: Double, to stop: Double) -> [RestMark] {
        let off = beat + length
        guard hand == h, voice == nil || v == nil || voice == v, beat < stop - 0.00001, off > t + 0.00001 else {
            return [self]
        }
        var keep = [RestMark]()
        if beat < t - 0.00001 {
            var a = self
            a.length = (t - beat).roundedToTick
            a.fullBar = nil
            a.rhythm = nil
            keep.append(a)
        }
        if off > stop + 0.00001 {
            var b = self
            b.beat = stop.roundedToTick
            b.length = (off - stop).roundedToTick
            b.fullBar = nil
            b.rhythm = nil
            if !keep.isEmpty { b.anchor = nil }
            if !keep.isEmpty { b.fermata = nil }
            keep.append(b)
        }
        return keep
    }
}

extension ImportModel {
    var selection: ScoreEvent? { selected.map(ScoreEvent.note) ?? restSelection.map(ScoreEvent.rest) }
    func focus(_ event: ScoreEvent) {
        guard !listening else { return }
        let target = 1 + Int(event.beat) / draft.meter
        if bar != target { jump(target) }
        if let p = event.anchor?.page, p != page, thumb != nil { turnTo(p) }
        switch event {
        case .note(let n): select(n)
        case .rest(let r): selectRest(r)
        }
    }
    func focusSource(page: Int, x: Double, y: Double) {
        guard phase == .edit, !listening else { return }
        if let hit = draft.sourceEvent(page: page, x: x, y: y, after: selection) {
            focus(hit)
            return
        }
        if let row = draft.systems?.first(where: { $0.page == page && $0.top <= y && y <= $0.bottom }),
            let bar = row.measures.first(where: { $0.left <= x && x < $0.right })
        {
            jump(bar.bar)
        }
    }
}
