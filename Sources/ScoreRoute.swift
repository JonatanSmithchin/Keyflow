import Foundation

/// A sign is evidence from the score. It never modifies the playback
/// order until the pianist explicitly chooses a finite sequence of bars.
struct NavigationMark: Codable, Hashable {
    enum Kind: String, Codable {
        case forward, backward, ending, close, discontinue
        case segno, dalSegno, daCapo, fine, toCoda, coda
    }
    var bar: Int
    var kind: Kind
    var passes = [Int]()
    var times = 2
    var target = ""
    var manual = false

    var label: String {
        let numbers = passes.map(String.init).joined(separator: "、")
        switch kind {
        case .forward: return "反复起点"
        case .backward: return times == 2 ? "反复终点" : "反复终点 · 共 \(times) 遍"
        case .ending: return "第 \(numbers) 结尾"
        case .close, .discontinue: return "第 \(numbers) 结尾结束"
        case .segno: return "Segno · 记号"
        case .dalSegno: return "D.S. · 回到记号"
        case .daCapo: return "D.C. · 回到开头"
        case .fine: return "Fine · 结束"
        case .toCoda: return "To Coda · 跳至尾声"
        case .coda: return "Coda · 尾声"
        }
    }
    var valid: Bool {
        target.count <= 64 && passes.count <= 16 && passes.allSatisfy { (1...32).contains($0) }
            && (0...999).contains(times)
    }
}

struct BarRun: Codable, Hashable {
    let first: Int
    let last: Int
    init(_ first: Int, _ last: Int) {
        self.first = first
        self.last = last
    }
    var label: String { first == last ? "\(first)" : "\(first)–\(last)" }
}

/// Ranges instead of a program counter or an open-ended loop. Contiguous
/// ranges coalesce so tied notes, grace groups and pedals survive the join.
struct PlayOrder: Codable, Hashable {
    let runs: [BarRun]
    var label: String { runs.map(\.label).joined(separator: ", ") }
    var count: Int { runs.reduce(0) { $0 + ($1.last - $1.first + 1) } }

    init(_ runs: [BarRun], bars: Int) throws {
        guard !runs.isEmpty, runs.count <= 128 else { throw ScoreFailure("可输入 1 至 128 段小节。") }
        var output = [BarRun]()
        var count = 0
        for run in runs {
            guard run.first >= 1, run.first <= run.last, run.last <= bars else {
                throw ScoreFailure("请输入 1 至 \(bars) 小节之间的正向范围。")
            }
            count += run.last - run.first + 1
            guard count <= 5600 else { throw ScoreFailure("展开后超过 5600 小节，请分段试听。") }
            if let previous = output.last, previous.last + 1 == run.first {
                output[output.count - 1] = BarRun(previous.first, run.last)
            } else {
                output.append(run)
            }
        }
        self.runs = output
    }
    init(text: String, bars: Int) throws {
        guard text.utf8.count <= 4096 else { throw ScoreFailure("顺序过长，请缩短后再试。") }
        let fields = text.components(separatedBy: CharacterSet(charactersIn: ",，、\n"))
        let list = try fields.map { item -> BarRun in
            let values = item.components(separatedBy: CharacterSet(charactersIn: "-–—至〜~～"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard values.count == 1 || values.count == 2, let first = Int(values[0]), let last = Int(values.last!)
            else {
                throw ScoreFailure("用逗号隔开各段，例如 1–4, 1–3, 5。")
            }
            return BarRun(first, last)
        }
        try self.init(list, bars: bars)
    }
    func checked(for lesson: Lesson) throws -> PlayOrder {
        let value = try PlayOrder(runs, bars: lesson.bars)
        var visits = [Int](repeating: 0, count: lesson.bars + 1)
        for r in value.runs { for i in r.first...r.last { visits[i] += 1 } }
        var total = 0
        let original = lesson.parts
        let source = original.contains { $0.tremolo != nil } ? lesson.measured(original) : original
        for n in source {
            let i = 1 + Int(n.beat) / lesson.meter
            guard visits.indices.contains(i) else { throw ScoreFailure("谱面音符超出小节范围。") }
            let count = visits[i]
            if count == 0 { continue }
            total += count * (n.graces.count + 1)
        }
        guard total <= 200000 else { throw ScoreFailure("反复次数过多，请缩短试听顺序。") }
        return value
    }
}

extension Lesson {
    mutating func addNavigation(_ input: [NavigationMark]) {
        guard !input.isEmpty else { return }
        var signs = navigation ?? []
        var index = [String: Int]()
        for (i, sign) in signs.enumerated() { index["\(sign.bar)-\(sign.kind)"] = i }
        for sign in input where (1...bars).contains(sign.bar) && sign.valid {
            let id = "\(sign.bar)-\(sign.kind)"
            if let i = index[id] {
                // Repeated directions across staves, or a printed symbol and
                // a matching sound directive, describe the same occurrence.
                if signs[i].target.isEmpty { signs[i].target = sign.target }
                if sign.manual || (!sign.target.isEmpty && signs[i].target != sign.target)
                    || (!sign.passes.isEmpty && signs[i].passes != sign.passes)
                {
                    signs[i].manual = true
                }
            } else {
                index[id] = signs.count
                signs.append(sign)
            }
        }
        navigation =
            signs.isEmpty
            ? nil : signs.sorted { $0.bar == $1.bar ? $0.kind.rawValue < $1.kind.rawValue : $0.bar < $1.bar }
    }

    /// Deliberately conservative. Mixed jump/repeat policies, overlapping
    /// endings or incomplete target pairs still appear in the manual editor.
    var suggestedOrder: PlayOrder? {
        guard let marks = navigation, !marks.isEmpty, marks.allSatisfy({ !$0.manual }) else { return nil }
        func all(_ type: NavigationMark.Kind) -> [NavigationMark] { marks.filter { $0.kind == type } }
        func make(_ ranges: [BarRun]) -> PlayOrder? { try? PlayOrder(ranges, bars: bars).checked(for: self) }
        let jump = all(.daCapo) + all(.dalSegno)
        let forward = all(.forward)
        let back = all(.backward)
        let endings = all(.ending)
        let ends = (all(.close) + all(.discontinue)).sorted { $0.bar < $1.bar }
        if !jump.isEmpty {
            guard jump.count == 1, forward.isEmpty, back.isEmpty, endings.isEmpty, ends.isEmpty else { return nil }
            let j = jump[0]
            func target(_ kind: NavigationMark.Kind, _ name: String) -> Int? {
                let matches = all(kind).filter { name.isEmpty || $0.target.isEmpty || $0.target == name }
                return matches.count == 1 ? matches[0].bar : nil
            }
            guard let begin = j.kind == .daCapo ? 1 : target(.segno, j.target), begin < j.bar else { return nil }
            let toCoda = all(.toCoda)
            if !toCoda.isEmpty || !all(.coda).isEmpty {
                guard toCoda.count == 1, all(.fine).isEmpty, let out = toCoda.first, out.bar >= begin,
                    out.bar < j.bar, let dest = target(.coda, out.target), dest > j.bar
                else { return nil }
                return make([BarRun(1, j.bar), BarRun(begin, out.bar), BarRun(dest, bars)])
            }
            let fine = all(.fine)
            guard fine.count <= 1 else { return nil }
            let finish = fine.first?.bar ?? j.bar
            guard finish >= begin, finish <= j.bar else { return nil }
            return make([BarRun(1, j.bar), BarRun(begin, finish)])
        }
        guard !back.isEmpty, all(.segno).isEmpty, all(.coda).isEmpty, all(.toCoda).isEmpty, all(.fine).isEmpty,
            endings.count == ends.count
        else { return nil }
        var cursor = 1
        var sections = [BarRun]()
        var usedForward = 0
        var usedEndings = 0
        for mark in back {
            guard cursor <= mark.bar, (2...16).contains(mark.times) else { return nil }
            let open = forward.filter { $0.bar >= cursor && $0.bar <= mark.bar }
            guard open.count <= 1 else { return nil }
            usedForward += open.count
            let start = open.first?.bar ?? cursor
            let alternate = endings.filter { $0.bar >= start && $0.bar <= mark.bar }
            guard alternate.count <= 1 else { return nil }
            sections.append(.init(cursor, mark.bar))
            if let first = alternate.first {
                guard mark.times == 2, first.passes == [1], first.bar > start,
                    let close = ends.first(where: { $0.bar == mark.bar }), close.passes == [1],
                    let second = endings.first(where: { $0.bar == mark.bar + 1 }), second.passes == [2],
                    ends.contains(where: { $0.bar >= second.bar && $0.passes == [2] })
                else { return nil }
                sections.append(.init(start, first.bar - 1))
                usedEndings += 2
            } else {
                for _ in 1..<mark.times { sections.append(.init(start, mark.bar)) }
            }
            cursor = mark.bar + 1
            if sections.count > 128 { return nil }
        }
        guard usedForward == forward.count, usedEndings == endings.count else { return nil }
        if cursor <= bars { sections.append(.init(cursor, bars)) }
        return make(sections)
    }
}

/// Map a linear playback clock back to the printed score. Entries for the
/// same bar on different passes deliberately have different offsets.
struct PlaybackRoute {
    struct Section {
        let from: Double
        let to: Double
        let at: Double
    }
    struct Visit {
        let bar: Int
        let at: Double
        let section: Int
    }
    var sections = [Section]()
    var visits = [Visit]()
    var duration = 0.0
    let custom: Bool
    init(_ l: Lesson, range: BarRun? = nil) {
        let proposed = range == nil ? l.playOrder : nil
        let order = proposed.flatMap { try? $0.checked(for: l) }
        custom = order != nil
        let runs = order?.runs ?? [range ?? BarRun(1, l.bars)]
        for run in runs where run.first >= 1 && run.first <= run.last && run.last <= l.bars {
            let from = Double((run.first - 1) * l.meter)
            let to = Double(run.last * l.meter)
            let section = Section(from: from, to: to, at: duration)
            for i in run.first...run.last {
                let beat = Double((i - 1) * l.meter)
                visits.append(.init(bar: i, at: duration + l.span(from: from, to: beat), section: sections.count))
            }
            sections.append(section)
            duration += l.span(from: from, to: to)
        }
    }
    func index(at elapsed: Double) -> Int {
        var lo = 0
        var hi = visits.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if visits[mid].at <= elapsed + 1e-9 { lo = mid + 1 } else { hi = mid }
        }
        return max(0, lo - 1)
    }
    func written(_ l: Lesson, at elapsed: Double) -> Double {
        guard !visits.isEmpty else { return 0 }
        let visit = visits[index(at: elapsed)]
        let start = Double((visit.bar - 1) * l.meter)
        return l.writtenBeat(from: start, elapsed: max(0, elapsed - visit.at), until: start + Double(l.meter))
    }
    func attacks(_ l: Lesson, notes: [StaffNote]) -> [ScoreAttack] {
        var events = [ScoreAttack]()
        for section in sections {
            for e in l.attacks(notes, from: section.from, to: section.to) {
                events.append(
                    .init(note: e.note, at: section.at + e.at, pitch: e.pitch, span: e.span, grace: e.grace))
            }
        }
        return events
    }
    func pedals(_ l: Lesson, seconds: Double) -> [Pedal] {
        var result = [Pedal]()
        for section in sections {
            for p in l.sustain(from: section.from, to: section.to, seconds: 1) {
                result.append(.init(time: (section.at + p.time) * seconds, down: p.down))
            }
        }
        return result
    }
    func signatures(_ l: Lesson) -> [(at: Double, fifths: Int)] {
        var signs = [(at: Double, fifths: Int)]()
        for section in sections {
            let value = l.fifths(at: Int(section.from) / l.meter + 1)
            if value != signs.last?.fifths { signs.append((section.at, value)) }
            for change in l.keyChanges ?? [] {
                let t = change.beat(l.meter)
                if section.from < t && t < section.to && change.fifths != signs.last?.fifths {
                    signs.append((section.at + l.span(from: section.from, to: t), change.fifths))
                }
            }
        }
        return signs
    }
}
