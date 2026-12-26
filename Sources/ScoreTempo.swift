import Foundation

/// Keep the source's unit, augmentation dots and numerical value independent
/// of the integer editor clock. In 6/8 one dotted quarter is three ticks of
/// the score's eighth-note beat grid.
struct TempoMark: Codable, Hashable {
    enum Source: String, Codable { case metronome, sound, pdf, midi }
    var source: Source
    var value: Double
    var unit = NoteUnit.quarter
    var dots = 0
    var valid: Bool { value.isFinite && value > 0 && value < 1000 && (0...3).contains(dots) }
    var quarterRate: Double { value * unit.duration(dots: dots).quarters }
    func bpm(denominator: Int) -> Double { quarterRate * Double(denominator) / 4 }
    func practice(denominator: Int) -> Int { cap(Int(bpm(denominator: denominator).rounded()), 25, 240) }
    var display: String {
        let amount = value.formatted(.number.precision(.fractionLength(0...2)))
        return unit.chinese(dots: dots) + " = " + amount
    }
    var origin: String {
        switch source {
        case .metronome, .pdf: return "谱面标记"
        case .sound: return "文件播放速度"
        case .midi: return "MIDI 速度"
        }
    }
    static func term(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !text.isEmpty, text.count < 64 else { return nil }
        let words = text.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let known: Set<String> = [
            "grave", "largo", "larghetto", "lento", "adagio", "andante", "andantino",
            "moderato", "allegretto", "allegro", "vivace", "vivacissimo", "presto", "prestissimo", "maestoso",
            "energico", "sostenuto", "adagetto", "adagietto", "animato", "agitato", "cantabile", "andante", "comodo",
        ]
        let qualifiers: Set<String> = [
            "assai", "molto", "non", "troppo", "ma", "poco", "con", "moto", "brio", "fuoco", "e",
            "sempre", "espressivo", "tranquillo", "quasi", "più", "piu", "poco", "un", "vivamente", "rubato", "alla",
            "breve",
        ]
        guard words.contains(where: known.contains),
            words.allSatisfy({ known.contains($0) || qualifiers.contains($0) })
        else { return nil }
        return text
    }
}

extension NoteUnit {
    func chinese(dots: Int = 0) -> String {
        let unit: String
        switch self {
        case .breve: unit = "二全音符"
        case .whole: unit = "全音符"
        case .half: unit = "二分音符"
        case .quarter: unit = "四分音符"
        case .eighth: unit = "八分音符"
        case .sixteenth: unit = "十六分音符"
        default: unit = "\(4 << power) 分音符"
        }
        return ["", "附点", "双附点", "三附点"][cap(dots, 0, 3)] + unit
    }
}
extension Lesson {
    static let initialPracticeTempo = 76
    var clockUnit: NoteUnit { NoteUnit.matching(quarters: 4 / Double(denominator))?.0 ?? .quarter }
    var referenceTempo: Int {
        sourceTempo?.practice(denominator: denominator) ?? (isImport ? Self.initialPracticeTempo : tempo)
    }
    var noTempo: Bool { isImport && sourceTempo == nil }
    var compoundPulses: Bool { denominator == 8 && meter >= 6 && meter.isMultiple(of: 3) }
    mutating func adoptTempo(_ mark: TempoMark) {
        guard mark.valid else { return }
        sourceTempo = mark
        tempo = mark.practice(denominator: denominator)
        tempoQuarter = Int(mark.quarterRate.rounded())
    }
    func recentTempo(_ attempts: [Attempt]) -> Int? {
        let same = attempts.filter { a in
            if let ref = a.scoreID { return ref == id }
            return !isImport && a.lesson == Lesson.library.firstIndex(where: { $0.id == id }) && a.lesson != nil
        }
        guard
            let a = same.filter({ $0.speed != nil && !$0.hits.isEmpty && $0.grid.denominator > 0 })
                .max(by: { $0.date < $1.date }),
            let speed = a.speed, speed > 0 && speed <= 999
        else { return nil }
        let value = Int((Double(speed) * a.grid.quarterUnits * Double(denominator) / 4).rounded())
        return (25...240).contains(value) ? value : nil
    }
}

/// Tap on a monotonic clock. Reject bounced clicks, reset after a pause,
/// and estimate the median of the last intervals to ignore a missed tap.
struct TapTempo {
    private(set) var times: [Double] = []
    mutating func tap(_ time: Double) {
        guard time.isFinite else { return }
        if let previous = times.last {
            let gap = time - previous
            if gap < 0.135 { return }
            if gap > 2.65 { times = [] }
        }
        times.append(time)
        if times.count > 9 { times.removeFirst() }
    }
    func estimate(scale: Double = 1) -> Int? {
        guard times.count >= 4 else { return nil }
        let timespans = zip(times, times.dropFirst()).map { $1 - $0 }
        let initial = median(timespans)
        let good = timespans.filter { abs($0 - initial) <= initial * 0.24 }
        guard good.count >= max(2, (timespans.count + 1) / 2), scale > 0 && scale <= 16 else { return nil }
        return Int((60 / median(good) * scale).rounded())
    }
}
