import Foundation

/// A lightweight snapshot for a single open popover. Locations refer to
/// printed events, not the reduced list of keys used for grading a take.
struct SymbolIndex: Identifiable {
    enum Category: String, CaseIterable {
        case grace = "倚音"
        case ornament = "颤音等记号"
        case tuplet = "连音组"
        case tie = "延音线"
        case phrase = "乐句线"
        case rest = "休止符"
        case hold = "延长记号"
        case pedal = "踏板"
        case touch = "奏法"
        case outside = "超出 61 键"
        case pitch = "全部主音符"
        var hint: String {
            switch self {
            case .grace: return "点击定位到所属主音。跟练时可以省略倚音。"
            case .ornament: return "包括颤音、波音和回音记号。"
            case .tuplet: return "一个数字对应一组，按 6:4、3:2 等比例查找，推定分组请对照原谱。"
            case .tie: return "连接同音，后面的音保持，跟练时无需再次按键。"
            case .phrase: return "表示乐句或连奏，线下的音仍然需要逐个弹出。"
            case .rest: return "只列出谱中明确写出的休止符，点按可修改时值。"
            case .hold: return "音符和休止都能带有延长记号。"
            case .pedal: return "按谱面顺序排列，点按查看所在小节。"
            case .touch: return "包括跳音、保持音、重音和琶音记号。"
            case .outside: return "按 CT-S300 默认 C2 至 C7 检查。不折叠八度。"
            case .pitch: return "保留左右手及延音线两端的原音高。"
            }
        }
    }
    enum Target {
        case note(Int)
        case rest(Int)
        case bar
    }
    struct Entry: Identifiable {
        let id: Int
        let bar: Int
        let beat: Double
        let hand: Hand?
        let title: String
        let target: Target
        var position: String {
            let s = String(format: "%.3f", beat)
                .replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
            return "第 \(bar) 小节 · \(s) 拍"
        }
        func matches(_ text: String) -> Bool {
            if text.isEmpty { return true }
            if let number = Int(text) { return number == bar }
            func normal(_ s: String) -> String {
                s.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b").lowercased()
            }
            let query = normal(text)
            let source = normal(title)
            if let first = query.first, "abcdefg".contains(first), query.last?.isNumber == true {
                // B4 is not the same as the suffix of Eb4.
                return source.split(separator: " ").contains { $0 == query }
            }
            return source.contains(query)
        }
    }
    let id = UUID()
    let entries: [Category: [Entry]]
    let initial: Category
    init(_ l: Lesson) {
        var table = [Category: [Entry]]()
        var count = 0
        func add(_ type: Category, _ at: Double, _ hand: Hand?, _ title: String, _ target: Target) {
            let bar = min(l.bars, Int(at) / l.meter + 1)
            let beat = at - Double((bar - 1) * l.meter) + 1
            table[type, default: []]
                .append(.init(id: count, bar: bar, beat: beat, hand: hand, title: title, target: target))
            count += 1
        }
        var starts = Set<Int>()
        func collect(_ rhythm: Rhythm?, _ time: Double, _ hand: Hand, _ target: Target) {
            for g in rhythm?.groups ?? [] where g.start && starts.insert(g.id).inserted {
                let suffix = g.evidence == .inferred ? " · 推定" : g.evidence == .repeated ? " · 延续" : ""
                add(.tuplet, time, hand, "\(g.ratio.actual) 连音 · \(g.ratio.label)" + suffix, target)
            }
        }
        let notes = l.parts
        var attachments = [StaffNote: Int]()
        for (i, n) in notes.enumerated() {
            attachments[n] = i
            collect(n.rhythm, n.beat, n.hand, .note(i))
            if let t = n.tremolo, t.kind != .stop {
                let name = t.kind == .unmeasured ? "自由震音" : (t.paired ? "双音交替" : "轮指") + " · \(t.strokes) 划"
                add(.touch, n.beat, n.hand, n.printedName + " · " + name, .note(i))
            }
            add(.pitch, n.beat, n.hand, n.printedName, .note(i))
            if !(36...96).contains(n.pitch) { add(.outside, n.beat, n.hand, n.printedName, .note(i)) }
            for cue in n.graces {
                let detail =
                    cue.after
                    ? "\(n.printedName) → \(cue.note.printedName) · 后倚音"
                    : "\(cue.note.printedName) → \(n.printedName)"
                add(.grace, n.beat, n.hand, detail, .note(i))
                if !(36...96).contains(cue.pitch) {
                    add(.outside, n.beat, n.hand, "倚音 " + cue.note.printedName, .note(i))
                }
            }
            for s in n.signs.sorted(by: { $0.rawValue < $1.rawValue }) where s != .trembleStart && s != .trembleEnd {
                let hold = s == .fermata || s == .invertedFermata
                add(
                    hold ? .hold : s.isOrnament ? .ornament : .touch, n.beat, n.hand, n.printedName + " · " + s.label,
                    .note(i))
            }
        }
        for curve in l.curves() where curve.kind != .trill {
            let a = curve.from
            let b = curve.to
            guard let index = attachments[a] else { continue }
            let endBar = Int(b.beat) / l.meter + 1
            let suffix = Int(a.beat) / l.meter + 1 == endBar ? "" : " · 至 \(endBar) 节"
            add(
                curve.kind == .slur ? .phrase : .tie, a.beat, a.hand, a.printedName + " → " + b.printedName + suffix,
                .note(index))
        }
        for (i, r) in l.restMarks.enumerated() where r.hidden != true {
            collect(r.rhythm, r.beat, r.hand, .rest(i))
            let d = String(format: "%.3f", r.length)
                .replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
            let label = r.fullBar == true || r.length == Double(l.meter) ? "整小节休止" : "休止 \(d) 拍"
            add(.rest, r.beat, r.hand, label, .rest(i))
            if let above = r.fermata { add(.hold, r.beat, r.hand, above ? "休止 · 上方延长" : "休止 · 下方延长", .rest(i)) }
        }
        let actions: [PedalSign.Kind: String] = [
            .start: "踩下", .stop: "放开", .change: "换踏板", .resume: "继续", .discontinue: "中断", .sostenuto: "选择延音",
        ]
        for p in l.pedalSigns ?? [] {
            add(.pedal, p.beat, nil, actions[p.kind] ?? "踏板", .bar)
        }
        entries = table.mapValues { values in
            values.sorted { a, b in
                if a.bar != b.bar { return a.bar < b.bar }
                if a.beat != b.beat { return a.beat < b.beat }
                return a.id < b.id
            }
        }
        initial = Category.allCases.first(where: { !(table[$0] ?? []).isEmpty }) ?? .pitch
    }
}

extension ImportModel {
    func locate(_ item: SymbolIndex.Entry) {
        jump(item.bar)
        switch item.target {
        case .rest(let i):
            if draft.restMarks.indices.contains(i) { selectRest(draft.restMarks[i]) }
        case .note(let i):
            if draft.parts.indices.contains(i) { select(draft.parts[i]) }
        case .bar:
            let t = start + item.beat - 1
            let candidates = review.printNotes(bar - 1, 1)
            if let next = candidates.min(by: { abs($0.beat - t) < abs($1.beat - t) }) { select(next) }
        }
    }
}
