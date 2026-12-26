import Foundation

/// Exact duration in quarter notes. The editor counts beats in written
/// denominator units (one eighth in 6/8).
struct QuarterSpan: Hashable, Codable {
    let numerator: Int
    let denominator: Int
    init(_ n: Int, _ d: Int) {
        var a = max(0, n)
        var b = max(1, d)
        while b != 0 { (a, b) = (b, a % b) }
        numerator = max(0, n) / a
        denominator = max(1, d) / a
    }
    init(beats: Double, in unit: Int) {
        self.init(Int((beats * 10080).rounded()) * 4, 10080 * unit)
    }
    var quarters: Double { Double(numerator) / Double(max(1, denominator)) }
    func beats(in unit: Int) -> Double { quarters * Double(unit) / 4 }
    var valid: Bool { numerator > 0 && denominator > 0 && quarters <= 512 }
}

/// Never reduce 6:4 to 3:2. The printed count is musically meaningful even
/// when the numerical scaling factors are equal.
struct TupletRatio: Hashable, Codable {
    let actual: Int
    let normal: Int
    init(_ actual: Int, _ normal: Int) {
        self.actual = actual
        self.normal = normal
    }
    var valid: Bool { (1...64).contains(actual) && (1...64).contains(normal) }
    var label: String { "\(actual):\(normal)" }
    /// A two-note roll contributes a 2:1 timing factor. Retain any
    /// independent tuplet, including its unreduced printed grouping.
    var withoutTremolo: TupletRatio? {
        let scale = actual.isMultiple(of: 2) ? TupletRatio(actual / 2, normal) : TupletRatio(actual, 2 * normal)
        return scale.valid && scale.actual != scale.normal ? scale : nil
    }
}

enum NoteUnit: String, Codable, CaseIterable {
    case breve, whole, half, quarter, eighth
    case sixteenth = "16th"
    case thirtySecond = "32nd"
    case sixtyFourth = "64th"
    case oneTwentyEighth = "128th"
    case twoFiftySixth = "256th"
    var power: Int { Self.allCases.firstIndex(of: self)! - 3 }
    var quarters: Double { pow(2, Double(-power)) }
    func duration(dots: Int = 0, scaledBy ratio: TupletRatio? = nil) -> QuarterSpan {
        let n = cap(dots, 0, 3)
        let numerator = (1 << max(0, -power)) * ((1 << (n + 1)) - 1) * (ratio?.normal ?? 1)
        let denominator = (1 << (max(0, power) + n)) * (ratio?.actual ?? 1)
        return QuarterSpan(numerator, denominator)
    }
    static func matching(quarters: Double) -> (NoteUnit, Int)? {
        for value in allCases {
            for dots in 0...3 where abs(value.duration(dots: dots).quarters - quarters) < 0.00001 {
                return (value, dots)
            }
        }
        return nil
    }
}

struct BeamMark: Hashable, Codable {
    enum Kind: String, Codable {
        case begin, end
        case middle = "continue"
        case forward = "forward hook"
        case backward = "backward hook"
        var toLeft: Bool { self == .end || self == .middle }
        var toRight: Bool { self == .begin || self == .middle }
    }
    var level: Int
    var kind: Kind
}

struct TupletMark: Hashable, Codable {
    enum Evidence: String, Codable { case musicXML, modification, numeral, repeated, inferred }
    enum NumberStyle: String, Codable { case actual, both, none }
    /// The group ID spans rests, chord members and barlines. MusicXML
    /// "number" is a nesting level that can be reused within a measure.
    var id: Int
    var number = 1
    var ratio: TupletRatio
    var start = false
    var stop = false
    var bracket: Bool?
    var above: Bool?
    var display = NumberStyle.actual
    var evidence: Evidence
}

struct Rhythm: Hashable, Codable {
    var unit: NoteUnit?
    var dots = 0
    var elapsed: QuarterSpan
    var modification: TupletRatio?
    var normalUnit: NoteUnit?
    var normalDots = 0
    var groups: [TupletMark] = []
    var beams: [BeamMark] = []
    var stemUp: Bool?
    var valid: Bool {
        elapsed.valid && (0...3).contains(dots) && (0...3).contains(normalDots)
            && modification?.valid != false && groups.count <= 16
            && groups.allSatisfy { $0.ratio.valid && (1...16).contains($0.number) && $0.id > 0 }
            && beams.count <= 8 && beams.allSatisfy { (1...8).contains($0.level) }
    }
    var writtenQuarters: Double? { unit?.duration(dots: dots).quarters }
    /// Do not overwrite a manual resize or a merged tie with stale metadata.
    func matches(_ length: Double, denominator: Int) -> Bool {
        abs(elapsed.beats(in: denominator) - length) < 0.000055
    }
    func beam(_ level: Int) -> BeamMark.Kind? { beams.first { $0.level == level }?.kind }
}

/// Full-page coordinates with a top-left origin, before zoom, crop or pan.
struct SourceAnchor: Codable, Hashable {
    var page: Int
    var x: Double
    var y: Double
    var span: Double
    var valid: Bool { page > 0 && (0.0...1.0).contains(x) && (0.0...1.0).contains(y) && span > 0 && span < 1 }
}

struct EventPosition {
    let measure: Int
    let meter: Int
    let denominator: Int
    let localBeat: Double
    let fifths: Int
    let offset: QuarterSpan
    let elapsed: QuarterSpan
}

extension Lesson {
    func position(at beat: Double, length: Double, rhythm: Rhythm?) -> EventPosition {
        let bar = cap(1 + Int(beat) / meter, 1, bars)
        let offset = beat - Double((bar - 1) * meter)
        let elapsed: QuarterSpan
        if let rhythm, rhythm.matches(length, denominator: denominator) {
            elapsed = rhythm.elapsed
        } else {
            elapsed = QuarterSpan(beats: length, in: denominator)
        }
        return EventPosition(
            measure: bar, meter: meter, denominator: denominator, localBeat: offset,
            fifths: fifths(at: bar, offset: offset),
            offset: QuarterSpan(beats: offset, in: denominator), elapsed: elapsed)
    }
    func position(of note: StaffNote) -> EventPosition {
        position(at: note.beat, length: note.length, rhythm: note.rhythm)
    }
    func position(of rest: RestMark) -> EventPosition {
        position(at: rest.beat, length: rest.length, rhythm: rest.rhythm)
    }
}

/// The source sheet and editor select the same immutable musical event.
/// Coordinates survive pitch edits and note↔rest conversions, whereas a
/// new attack entered by hand has no evidence in the source.
enum ScoreEvent: Equatable {
    case note(StaffNote)
    case rest(RestMark)
    var beat: Double {
        switch self {
        case .note(let n): return n.beat
        case .rest(let r): return r.beat
        }
    }
    var hand: Hand {
        switch self {
        case .note(let n): return n.hand
        case .rest(let r): return r.hand
        }
    }
    var anchor: SourceAnchor? {
        switch self {
        case .note(let n): return n.anchor
        case .rest(let r): return r.anchor
        }
    }
    var rhythm: Rhythm? {
        switch self {
        case .note(let n): return n.rhythm
        case .rest(let r): return r.rhythm
        }
    }
}
extension Lesson {
    /// Top-left page fractions, independent of crop, zoom and device scale.
    /// A shared unison can have two stems at the exact same coordinate.
    /// Repeated clicks cycle those owners without selecting a nearby pitch.
    func sourceEvent(page: Int, x: Double, y: Double, after current: ScoreEvent? = nil) -> ScoreEvent? {
        guard let lines = systems,
            let line = lines.first(where: {
                $0.page == page && $0.left <= x && x <= $0.right && $0.top <= y && y <= $0.bottom
            }), line.aspect > 0
        else { return nil }
        var matches = [ScoreEvent]()
        var closest = Double.infinity
        func consider(_ e: ScoreEvent, _ point: SourceAnchor) {
            guard point.page == page, point.valid else { return }
            let distance = hypot(x - point.x, (y - point.y) * line.aspect)
            guard distance < point.span * 0.91 else { return }
            if distance < closest - 0.000001 {
                matches.removeAll()
                closest = distance
            }
            if abs(distance - closest) < 0.000001 { matches.append(e) }
        }
        for n in parts { if let a = n.anchor { consider(.note(n), a) } }
        for r in restMarks where r.hidden != true { if let a = r.anchor { consider(.rest(r), a) } }
        if let current, let i = matches.firstIndex(of: current) { return matches[(i + 1) % matches.count] }
        return matches.first
    }
}

extension NoteUnit {
    var chinese: String {
        switch self {
        case .breve: return "倍全"
        case .whole: return "全"
        case .half: return "二分"
        case .quarter: return "四分"
        case .eighth: return "八分"
        case .sixteenth: return "十六分"
        case .thirtySecond: return "三十二分"
        case .sixtyFourth: return "六十四分"
        case .oneTwentyEighth: return "128 分"
        case .twoFiftySixth: return "256 分"
        }
    }
}
extension Rhythm {
    var brief: String {
        let written = (dots == 0 ? "" : dots == 1 ? "附点" : "\(dots) 附点") + (unit?.chinese ?? "")
        return ([written] + groups.map { $0.ratio.label }).filter { !$0.isEmpty }.joined(separator: " · ")
    }
    func detail(denominator: Int) -> String {
        let value = QuarterSpan(elapsed.numerator * denominator, elapsed.denominator * 4)
        let time = value.denominator == 1 ? String(value.numerator) : "\(value.numerator)/\(value.denominator)"
        var info = brief + "　实际占 \(time) 拍"
        if let g = groups.first {
            switch g.evidence {
            case .numeral: info += "　原谱数字"
            case .musicXML: info += "　原谱分组"
            case .modification: info += "　按文件比例分组"
            case .repeated: info += "　延续已标明的节奏型"
            case .inferred: info += "　按符杠和拍长推定"
            }
        }
        return info
    }
}
