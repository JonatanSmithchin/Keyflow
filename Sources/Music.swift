import Foundation

func cap<T: Comparable>(_ x: T, _ a: T, _ b: T) -> T { min(max(x, a), b) }
func median(_ values: [Double]) -> Double {
    let v = values.sorted()
    let n = v.count
    return n == 0 ? 0 : (v[(n - 1) / 2] + v[n / 2]) / 2
}
let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
let solfege = ["Do", "Di", "Re", "Ri", "Mi", "Fa", "Fi", "Sol", "Sil", "La", "Li", "Si"]
let digits = ["1", "♯1", "2", "♯2", "3", "4", "♯4", "5", "♯5", "6", "♯6", "7"]
func pitchName(_ p: Int) -> String { names[p % 12] + "\(p/12 - 1)" }
func isBlack(_ p: Int) -> Bool { [1, 3, 6, 8, 10].contains(p % 12) }
func step(_ p: Int) -> Int { (p / 12) * 7 + [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6][p % 12] }
func signed(_ x: Int) -> String { x > 0 ? "+\(x)" : "\(x)" }
func timeLabel(_ seconds: Double) -> String {
    String(format: "%02d:%02d", max(0, Int(seconds)) / 60, max(0, Int(seconds)) % 60)
}
let macKeys: [UInt16: Int] = [
    6: 48, 19: 49, 7: 50, 20: 51, 8: 52, 9: 53, 23: 54, 11: 55, 22: 56, 45: 57, 26: 58, 46: 59, 0: 60, 13: 61, 1: 62,
    14: 63, 2: 64, 3: 65, 17: 66, 5: 67, 16: 68, 4: 69, 32: 70, 38: 71, 40: 72, 31: 73, 37: 74, 35: 75, 41: 76,
]
let keyLabels = [
    "Z", "2", "X", "3", "C", "V", "5", "B", "6", "N", "7", "M", "A", "W", "S", "E", "D", "F", "T", "G", "Y", "H", "U",
    "J", "K", "O", "L", "P", ";",
]
func keyName(_ p: Int) -> String { (48...76).contains(p) ? keyLabels[p - 48] : "" }
enum Page: String, CaseIterable, Codable {
    case pulse = "自由跟拍"
    case score = "乐谱练习"
    case history = "练习记录"
}
enum SessionMode { case example, ready, live, review, playback, demo }
enum Pattern: String, CaseIterable, Codable {
    case quarter = "四分音符"
    case eighth = "八分音符"
    case triplet = "三连音"
    case sixteenth = "十六分音符"
    case dotted = "前附点"
    case sync = "切分节奏"
    case custom = "自定义"
    var detail: String {
        switch self {
        case .quarter: return "每拍一音"
        case .eighth: return "每拍两音"
        case .triplet: return "每拍三等分"
        case .sixteenth: return "每拍四音"
        case .dotted: return "长短 · 3 比 1"
        case .sync: return "短长短 · 两拍一组"
        case .custom: return "点选要弹的位置"
        }
    }
    func positions(_ beats: Int, _ custom: Set<Int>) -> [Double] {
        var result = [Double]()
        for b in 0..<beats {
            let offsets: [Double]
            switch self {
            case .quarter: offsets = [0]
            case .eighth: offsets = [0, 0.5]
            case .triplet: offsets = [0, 1.0 / 3, 2.0 / 3]
            case .sixteenth: offsets = [0, 0.25, 0.5, 0.75]
            case .dotted: offsets = [0, 0.75]
            case .sync: offsets = b % 2 == 0 ? (b == beats - 1 ? [0] : [0, 0.5]) : [0.5]
            case .custom: offsets = (0..<4).filter { custom.contains(b * 4 + $0) }.map { Double($0) / 4 }
            }
            result += offsets.map { Double(b) + $0 }
        }
        return result.isEmpty ? [0] : result
    }
}
struct Grid: Equatable, Codable {
    var beats = 4
    var pattern = Pattern.quarter
    var custom: Set<Int> = [0, 2, 4, 8, 10, 12, 14]
    // In free 6/8, two dotted quarters are the clock. An imported score
    // follows its written denominator, so all original attack positions survive.
    var compound: Bool?
    var writtenUnit: Int?
    var isCompound: Bool { compound == true }
    var signature: String { isCompound ? "6/8" : "\(beats)/\(writtenUnit ?? 4)" }
    var beatCount: Int { isCompound ? 6 : beats }
    var denominator: Int { isCompound ? 8 : (writtenUnit ?? 4) }
    var quarterUnits: Double { isCompound ? 1.5 : 4 / Double(denominator) }
    var customResolution: Int { isCompound ? 6 : 4 }
    var slots: [Double] {
        if isCompound {
            if pattern == .custom {
                let indices = custom.filter { $0 >= 0 && $0 < beats * 6 }.sorted()
                return indices.isEmpty ? [0] : indices.map { Double($0) / 6 }
            }
            if pattern == .dotted { return [0, 2.0 / 3, 1, 1 + 2.0 / 3] }
            if pattern == .sixteenth { return (0..<12).map { Double($0) / 6 } }
        }
        return pattern.positions(beats, custom)
    }
    func title(_ item: Pattern) -> String {
        guard isCompound else { return item.rawValue }
        switch item {
        case .quarter: return "附点四分"
        case .eighth: return "二连音"
        case .triplet: return "八分音符"
        case .sixteenth: return "十六分音符"
        case .dotted: return "长短节奏"
        default: return item.rawValue
        }
    }
    func description(_ item: Pattern) -> String {
        guard isCompound else { return item.detail }
        switch item {
        case .quarter: return "每大拍一音"
        case .eighth: return "每大拍两等分"
        case .triplet: return "每大拍三音"
        case .sixteenth: return "每大拍六音"
        case .dotted: return "长短 · 2 比 1"
        default: return item.detail
        }
    }
    func at(_ i: Int) -> Double {
        let p = slots
        return Double(i / p.count * beats) + p[i % p.count]
    }
    func gap(_ i: Int) -> Double { at(i + 1) - at(i) }
    func label(_ beat: Double) -> String {
        let bar = Int(beat + 0.0001) / beats + 1
        let f = beat.truncatingRemainder(dividingBy: Double(beats))
        let s = String(format: "%.2f", f + 1)
            .replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
        return "第 \(bar) 小节 · 第 \(s) 拍"
    }
}
enum Hand: String, CaseIterable, Codable {
    case both = "双手"
    case left = "左手"
    case right = "右手"
    func includes(_ h: Hand) -> Bool { self == .both || self == h }
}
struct Target: Hashable, Codable {
    let pitch: Int
    let finger: Int
    let length: Double
    init(_ p: Int, _ f: Int, _ d: Double = 1) {
        pitch = p
        finger = f
        length = d
    }
}
struct StaffNote: Hashable, Codable {
    var beat: Double
    var key: Target
    var hand: Hand
    var tieIn = false
    var tieOut = false
    var voice = 1
    var accidental: Int?
    var spelling: String?
    var symbols: NoteSymbols?
    var printedAccidental: Bool?
    var cancelBeforeAlteration: Bool?
    var rhythm: Rhythm?
    var anchor: SourceAnchor?
    static func order(_ a: StaffNote, _ b: StaffNote) -> Bool {
        a.beat == b.beat ? a.pitch < b.pitch : a.beat < b.beat
    }
    var pitch: Int { key.pitch }
    var finger: Int { key.finger }
    var length: Double { key.length }
}
struct Step {
    var beat: Double
    var keys: [StaffNote]
}
/// The catalogue reference survives renaming the score or discarding the file.
struct MutopiaCredit: Codable, Equatable, Sendable {
    let id: Int
    let title: String
    let composer: String
    let opus: String
    let instruments: String
    let edition: String
    let license: String

    var page: URL { URL(string: "https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=\(id)")! }
    var name: String {
        let work = opus.isEmpty || title.localizedCaseInsensitiveContains(opus) ? title : "\(title) · \(opus)"
        return composer.isEmpty ? work : "\(work) · \(composer)"
    }
    var attribution: String {
        [name, edition, "The Mutopia Project", license, page.absoluteString]
            .filter { !$0.isEmpty }.joined(separator: " — ")
    }
}

struct Lesson: Identifiable, Codable {
    var title: String
    var caption: String
    var tempo: Int
    let targets: [Target]
    var bass: [Target] = []
    var referenceID: String?
    var id: String { referenceID ?? title }
    var isImport: Bool { referenceID != nil }
    var keySignature: Int = 0
    var tempoQuarter: Int?
    var sourceTempo: TempoMark?
    /// Suggested starting speed for learners. Never export as a printed metronome marking.
    var suggestedTempo: Int?
    var tempoWord: String?
    var navigation: [NavigationMark]?
    var playOrder: PlayOrder?
    var restMarks: [RestMark] = []
    var originalName: String?
    var mutopia: MutopiaCredit?
    var warnings: [String] = []
    var clefs: [ClefChange]?
    var pedalSigns: [PedalSign]?
    var systems: [SourceLine]?
    var shortBars: [ShortBar]?
    var keyChanges: [KeyChange]?
    var sourceDeskew: Bool?
    var verifiedBars: [Int]?
    var reviewReasons: [Int: String]?
    // Only an explicit confirmation belongs here. verifiedBars describes the scan.
    var confirmedReviews: [Int: String]?
    var sourcePages = [1]
    var sourceFirst: Int?
    var sourceLast: Int?
    var sourceTurn: Int?
    var checkBars = [Int]()
    var validHands: [Hand] {
        let set = Set(parts.map(\.hand))
        return set.count > 1 ? [.both, .left, .right] : set.contains(.left) ? [.left] : [.right]
    }
    var meter = 4
    var denominator = 4
    var engraved: [StaffNote]? = nil
    var barCount: Int? = nil
    var parts: [StaffNote] {
        if let engraved { return engraved }
        var result = [StaffNote]()
        for h in [Hand.left, .right] {
            var t = 0.0
            for k in h == .left ? bass : targets {
                result.append(StaffNote(beat: t, key: k, hand: h))
                t += k.length
            }
        }
        return result.sorted { $0.beat == $1.beat ? $0.pitch < $1.pitch : $0.beat < $1.beat }
    }
    // Join ties by voice. Preserve independent gestures until each voice's
    // chords, ornaments and stroke counts have been interpreted.
    private func connected(_ hand: Hand) -> [StaffNote] {
        var list = [StaffNote]()
        let notes = parts
        let predecessors = tiePredecessors(notes)
        var owners = [Int: Int]()
        for (i, n) in notes.enumerated() where hand.includes(n.hand) {
            let index: Int
            if let prior = predecessors[i], let slot = owners.removeValue(forKey: prior) {
                index = slot
                let old = list[index]
                list[index].key = Target(n.pitch, old.finger, (n.beat + n.length - old.beat).roundedToTick)
                let tails = n.graces.filter { $0.after }
                if !tails.isEmpty { list[index].changeSymbols { $0.graces += tails } }
            } else {
                index = list.count
                list.append(n)
            }
            if n.tieOut { owners[i] = index }
        }
        return list
    }
    func performanceVoices(_ hand: Hand) -> [StaffNote] {
        measured(connected(hand))
    }
    func playable(_ hand: Hand, expandRolls: Bool = false) -> [StaffNote] {
        let list = expandRolls ? performanceVoices(hand) : connected(hand)
        var result = [StaffNote]()
        var occupied = [Int: Int]()
        var onset = -1.0
        for n in list {
            if n.beat != onset {
                occupied.removeAll(keepingCapacity: true)
                onset = n.beat
            }
            if let i = occupied[n.pitch] {
                let old = result[i]
                // The player can depress this key once. Keep the longest
                // notated hold and prefer the part that carries grace notes.
                if old.graces.isEmpty && !n.graces.isEmpty { result[i] = n }
                result[i].key = Target(n.pitch, result[i].finger, max(n.length, old.length))
            } else {
                occupied[n.pitch] = result.count
                result.append(n)
            }
        }
        return result
    }
    func steps(_ hand: Hand) -> [Step] {
        let list = playable(hand, expandRolls: true)
        return Dictionary(grouping: list, by: \.beat).map { Step(beat: $0.key, keys: $0.value) }
            .sorted { $0.beat < $1.beat }
    }
    var length: Double {
        if let barCount { return Double(barCount * meter) }
        return targets.reduce(0) { $0 + $1.length }
    }
    var bars: Int { barCount ?? Int(ceil(length / Double(meter))) }
    static func five(_ p: [Int]) -> [Target] {
        var a: [Target] = []
        for i in p {
            if i < 0, let last = a.popLast() {
                a.append(Target(last.pitch, last.finger, last.length + 1))
            } else {
                a.append(Target(i, step(i) - step(60) + 1))
            }
        }
        return a
    }
    static func leftFive(_ pitches: [Int], _ length: Double) -> [Target] {
        pitches.map { Target($0, 5 - step($0) + step(48), length) }
    }
    static let library: [Lesson] = [
        Lesson(
            title: "五指阶梯", caption: "左手两拍一音，右手一拍一音。左手小指和右手拇指一起开始。", tempo: 76,
            targets: five([
                60, 62, 64, 65, 67, 65, 64, 62, 60, 64, 62, 65, 64, 62, 60, -1,
                60, 64, 67, 64, 62, 65, 67, 65, 64, 60, 65, 62, 67, -1, 64, -1,
                67, 65, 64, 65, 64, 62, 60, 62, 64, 65, 67, 64, 65, 64, 62, -1,
                60, 62, 64, 67, 65, 64, 65, 62, 64, 67, 62, 65, 64, 62, 60, -1,
            ]),
            bass: leftFive(
                [
                    48, 52, 55, 50, 48, 50, 52, 48, 48, 55, 50, 55, 52, 53, 55, 52, 55, 52, 48, 50, 52, 55, 53, 50,
                    48, 52, 53, 50, 48, 55, 52, 48,
                ], 2)),
        Lesson(
            title: "镜像五指", caption: "两手同时向外展开，再向内收回。每拍同时按下两个键。", tempo: 70,
            targets: [60, 62, 64, 65, 67, 65, 64, 62, 60, 64, 67, 64, 65, 64, 62, 60]
                .map { Target($0, step($0) - step(60) + 1) },
            bass: leftFive([55, 53, 52, 50, 48, 50, 52, 53, 55, 52, 48, 52, 50, 52, 53, 55], 1)),
        Lesson(
            title: "穿指练习", caption: "从 E4 到 F4 时，拇指从掌下穿过。下行时换回中指。", tempo: 68,
            targets: zip(
                [60, 62, 64, 65, 67, 69, 71, 72, 71, 69, 67, 65, 64, 62, 60],
                [1, 2, 3, 1, 2, 3, 4, 5, 4, 3, 2, 1, 3, 2, 1]
            )
            .enumerated().map { i, x in Target(x.0, x.1, i == 14 ? 2 : 1) },
            bass: [48, 55, 53, 55, 52, 55, 53, 48].enumerated().map { i, p in Target(p, 5 - step(p) + step(48), 2) }),
        Lesson(
            title: "跳进与回落", caption: "找到 C、E、G 三个位置。跨过中间的白键，手腕保持放松。", tempo: 72,
            targets: [60, 64, 67, 64, 62, 65, 69, 65, 64, 67, 72, 67, 60, 64, 67, 60].enumerated()
                .map { i, p in Target(p, [1, 3, 5, 3, 1, 3, 5, 3, 1, 2, 5, 2, 1, 3, 5, 1][i]) },
            bass: leftFive([48, 50, 52, 48], 4)),
        Lesson(
            title: "两音一拍", caption: "每拍弹两个音，保持两个八分音符一样长。", tempo: 60,
            targets: [60, 62, 64, 65, 67, 65, 64, 62, 60, 64, 62, 65, 64, 67, 62, 60]
                .map { Target($0, step($0) - step(60) + 1, 0.5) },
            bass: leftFive([48, 52, 55, 50, 48, 50, 52, 48], 1)),
    ]
}
struct RestMark: Codable, Hashable {
    var beat: Double
    var length: Double
    var hand: Hand
    var voice: Int?
    var fermata: Bool?
    var hidden: Bool?
    var fullBar: Bool?
    var rhythm: Rhythm?
    var anchor: SourceAnchor?
}
struct Pedal: Codable {
    var time: Double
    var down: Bool
}
struct Hit: Identifiable, Codable {
    var id = UUID()
    var pitch: Int
    var time: Double
    var duration: Double = 0.24
    var beat: Double
    var error: Int?
    var window: Int = 60
    var group = 0
    var expected: Int?
    var slotLength: Double = 1
    var beatSeconds: Double = 0.75
    var hand: Hand?
    var part = 0
    var velocity: Int?
    var acoustic: Bool?
    var channel: Int?
    var extra: Bool?
    var grace: Bool?
    var kind: Int {
        guard let e = error else { return 0 }
        return e < -window ? -1 : (e > window ? 1 : 0)
    }
    var plotBeat: Double { beat + Double(error ?? 0) / (beatSeconds * 1000) }
    var pitchMiss: Bool { extra == true || (expected != nil && expected != pitch) }
}
struct Attempt: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    var grid: Grid
    var lesson: Int?
    var hits: [Hit]
    var speed: Int?
    var duration: Double
    var hands: Hand = .both
    var bar: Int?
    var through: Int?
    var pedals = [Pedal]()
    var scoreID: String?
    var savedTitle: String?
    var finishedSteps: Int?
    var transpose = 0
    var omissions: [StaffNote]?
    var flow: Bool?
    var name: String {
        let suffix = hits.first?.acoustic == true ? " · 麦克风" : ""
        if let i = lesson {
            let t = savedTitle ?? (Lesson.library.indices.contains(i) ? Lesson.library[i].title : "导入练习")
            return t + " · " + hands.rawValue + suffix
        }
        return grid.signature + " · " + grid.title(grid.pattern) + suffix
    }
}
struct HandPair {
    var beat: Double
    var milliseconds: Int
    var lagging: String { milliseconds > 0 ? "左手" : "右手" }
}
func handPairs(_ notes: [Hit]) -> [HandPair] {
    let groups = Dictionary(grouping: notes.filter { !$0.pitchMiss && $0.hand != nil }, by: \.group)
    return groups.values
        .compactMap { g in
            guard let l = g.first(where: { $0.hand == .left }), let r = g.first(where: { $0.hand == .right }) else {
                return nil
            }
            return HandPair(beat: l.beat, milliseconds: Int(((l.time - r.time) * 1000).rounded()))
        }
        .sorted { $0.beat < $1.beat }
}
struct Summary {
    var judged = [Hit]()
    var early = 0, late = 0, mean = 0
    var aligned: Int { judged.count - early - late }
    var percent: Int { judged.isEmpty ? 0 : Int((100 * Double(aligned) / Double(judged.count)).rounded()) }
    var worst: Hit? {
        // Different subdivisions can have different tolerances in one take.
        judged.max { a, b in
            if (a.kind == 0) != (b.kind == 0) { return a.kind == 0 }
            return abs(a.error ?? 0) < abs(b.error ?? 0)
        }
    }
    init(_ hits: [Hit]) {
        var groups = Set<Int>()
        var total = 0
        for h in hits where h.error != nil && groups.insert(h.group).inserted {
            total += abs(h.error!)
            judged.append(h)
            if h.kind == -1 { early += 1 }
            if h.kind == 1 { late += 1 }
        }
        if !judged.isEmpty { mean = Int((Double(total) / Double(judged.count)).rounded()) }
    }
}

// Rhythm tracker. Fit to preceding onsets only; the current key never moves its own target.
struct Follower {
    var grid = Grid()
    var positions: [Double]?
    var period: Double?
    var expectedTime = 0.0
    var slot = -1
    var groups = 0
    var segment = 0
    var previousTime = -1.0
    var last: Hit?
    var anchors: [(beat: Double, time: Double)] = []
    var bpm: Int? { period.map { Int((60 / $0).rounded()) } }
    mutating func restartTiming() {
        anchors.removeAll()
        period = nil
        last = nil
        previousTime = -1
        expectedTime = 0
        segment += 1
    }
    func at(_ index: Int) -> Double {
        if let p = positions, !p.isEmpty {
            if index < p.count { return p[index] }
            return p.last! + Double(index - p.count + 1)
        }
        return grid.at(index)
    }
    mutating func add(_ p: Int, _ time: Double, skipping: Int = 0) -> Hit {
        if let l = last, time - previousTime < 0.055, p != l.pitch, positions == nil {
            var h = l
            h.id = UUID()
            h.pitch = p
            h.time = time
            return h
        }
        let skippedSlots = positions == nil ? 0 : max(0, skipping)
        let predictedGap = slot < 0 ? 1 : at(slot + 1 + skippedSlots) - at(slot)
        let reset = last != nil && time - previousTime > max(3.0, (period ?? 0.8) * (predictedGap + 2.2))
        if reset {
            restartTiming()
            if positions == nil { slot = ((Int(at(slot)) / grid.beats) + 1) * grid.slots.count - 1 }
        }
        let oldSlot = slot
        slot += 1 + skippedSlots
        var err: Int?
        if let seconds = period, oldSlot >= 0 {
            expectedTime += (at(slot) - at(oldSlot)) * seconds
            if positions == nil {
                // An intentional gap may span several selected positions.
                var skipped = 0
                while skipped < 16 && time - expectedTime > (at(slot + 1) - at(slot)) * seconds * 0.62 {
                    expectedTime += (at(slot + 1) - at(slot)) * seconds
                    slot += 1
                    skipped += 1
                }
            }
            err = Int(((time - expectedTime) * 1000).rounded())
        }
        let b = at(slot)
        anchors.append((b, time))
        if anchors.count > 7 { anchors.removeFirst() }
        if anchors.count >= 3 {
            var slopes = [Double]()
            for j in 1..<anchors.count {
                for i in 0..<j {
                    let slope = (anchors[j].time - anchors[i].time) / (anchors[j].beat - anchors[i].beat)
                    if slope >= (grid.writtenUnit == 8 ? 0.11 : 0.20) && slope <= 2.8 { slopes.append(slope) }
                }
            }
            if !slopes.isEmpty {
                let estimate = median(slopes)
                if let s = period {
                    let correction = cap(estimate - s, -s * 0.16, s * 0.16)
                    period = s + 0.35 * correction
                    expectedTime += cap(time - expectedTime, -s * 0.22, s * 0.22) * 0.32
                } else if slopes.count >= 2 {
                    period = estimate
                    expectedTime = time
                }
            }
        }
        let sec = period ?? 0.75
        let span = at(slot + 1) - b
        let limit = cap(Int(sec * 1000 * min(span, 1) * 0.085), 24, 85)
        let h = Hit(
            pitch: p, time: time, beat: b, error: err, window: limit, group: groups, slotLength: span,
            beatSeconds: sec, part: segment)
        previousTime = time
        last = h
        groups += 1
        return h
    }
}

func exampleHits(_ grid: Grid) -> [Hit] {
    let tones = [60, 62, 64, 67, 65, 64, 62, 60, 64, 65, 67, 69, 67, 65, 64, 62]
    let delta = [0, 12, -92, 19, 38, 106, -21, 8, -32, -14, 85, 4, 49, -71, 13, 20]
    let n = grid.slots.count * 2
    var hits = [Hit]()
    for i in 0..<n {
        let b = grid.at(i)
        let span = grid.gap(i)
        let sec = 60.0 / 84.0
        let e = Int(Double(delta[i % delta.count]) * max(0.38, min(1, span)))
        let d = sec * span * [0.58, 0.72, 0.67, 0.51][i % 4]
        hits.append(
            Hit(
                pitch: tones[i % tones.count], time: (b - grid.at(0)) * sec + Double(e) / 1000, duration: d, beat: b,
                error: i == 0 ? nil : e, window: cap(Int(sec * 85 * min(span, 1)), 24, 85), group: i,
                slotLength: span, beatSeconds: sec))
    }
    return hits
}

extension Lesson {
    var sane: Bool {
        guard (1...16).contains(meter), [1, 2, 4, 8, 16].contains(denominator),
            (1...1400).contains(barCount ?? 0), !parts.isEmpty, parts.count <= 50_000,
            (25...240).contains(tempo), (25...240).contains(suggestedTempo ?? tempo),
            sourceTempo?.valid != false, (tempoWord?.count ?? 0) <= 64,
            let id = referenceID, UUID(uuidString: id) != nil
        else { return false }
        guard (-7...7).contains(keySignature), checkBars.allSatisfy({ (1...bars).contains($0) }),
            (shortBars ?? [])
                .allSatisfy({ (1...bars).contains($0.bar) && $0.beats > 0 && $0.beats <= Double(meter) }),
            (keyChanges ?? [])
                .allSatisfy({
                    (1...bars).contains($0.bar) && (-7...7).contains($0.fifths)
                        && (0...Double(meter)).contains($0.offset ?? 0)
                }),
            restMarks.allSatisfy({
                $0.beat >= 0 && $0.beat < length && $0.length > 0 && $0.length <= 128 && $0.hand != .both
                    && $0.rhythm?.valid != false && $0.anchor?.valid != false
            }),
            (clefs ?? []).allSatisfy({ (0...length).contains($0.beat) && $0.hand != .both }),
            (pedalSigns ?? []).allSatisfy({ (0...length).contains($0.beat) })
        else { return false }
        if let navigation, !navigation.allSatisfy({ $0.valid && $0.bar >= 1 && $0.bar <= bars }) { return false }
        if let lines = systems {
            guard lines.flatMap(\.measures).map(\.bar) == Array(1...bars),
                lines.allSatisfy({ row in
                    row.page > 0 && row.top >= 0 && row.bottom <= 1.001 && row.bottom > row.top
                        && row.left >= 0 && row.right <= 1.001 && row.left < row.right && row.aspect > 0
                        && row.measures.allSatisfy { $0.left >= 0 && $0.right <= 1.01 && $0.left < $0.right }
                })
            else { return false }
        }
        guard
            parts.allSatisfy({
                $0.graces.allSatisfy { (0...127).contains($0.pitch) && (0...6).contains($0.flags) }
                    && (0...127).contains($0.pitch) && $0.beat.isFinite && $0.beat >= 0 && $0.beat < length
                    && $0.length.isFinite
                    && $0.length > 0 && $0.length <= 128 && $0.hand != .both && $0.rhythm?.valid != false
                    && $0.anchor?.valid != false && $0.tremolo?.valid != false
            })
        else { return false }
        if let playOrder { return (try? playOrder.checked(for: self)) == playOrder }
        return true
    }
}

/// A microphone can score one sounding pitch. Keep both hands intact in
/// the library and make any shorter practice range explicit before selection.
struct ListeningPassage: Equatable, Identifiable {
    let hand: Hand
    let bars: ClosedRange<Int>
    var id: Hand { hand }
    var span: String {
        bars.lowerBound == bars.upperBound ? "\(bars.lowerBound)" : "\(bars.lowerBound)–\(bars.upperBound)"
    }
    static func find(_ lesson: Lesson, hand: Hand, within range: ClosedRange<Int>) -> Self? {
        guard hand != .both, lesson.meter > 0, range.lowerBound > 0, range.upperBound <= lesson.bars else {
            return nil
        }
        let meter = Double(lesson.meter)
        let from = Double(range.lowerBound - 1) * meter
        let to = Double(range.upperBound) * meter
        var until = -1.0
        var invalid = Set<Int>()
        var strikes = [Int: Int]()
        for step in lesson.steps(hand) {
            if step.beat >= to { break }
            let bar = Int(step.beat / meter) + 1
            if step.beat >= from, range.contains(bar) {
                if step.keys.count != 1 || !(36...96).contains(step.keys[0].pitch) || step.beat < until - 0.0001 {
                    invalid.insert(bar)
                } else {
                    strikes[bar, default: 0] += 1
                }
            }
            for note in step.keys { until = max(until, note.beat + note.length) }
        }
        guard !strikes.isEmpty else { return nil }
        if invalid.isEmpty { return Self(hand: hand, bars: range) }
        var best: Self?
        var count = 0
        var bestCount = 0
        var start: Int?
        for bar in range {
            if invalid.contains(bar) {
                count = 0
                start = nil
                continue
            }
            guard let n = strikes[bar] else { continue }
            if start == nil { start = bar }
            count += n
            if let start, count > bestCount {
                best = Self(hand: hand, bars: start...bar)
                bestCount = count
            }
        }
        return best
    }
}
