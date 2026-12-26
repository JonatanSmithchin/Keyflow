import Foundation

extension ScoreArc {
    /// Remove the pair without touching a subsequent phrase that reuses
    /// the number or a short grace hook belonging to the same principal.
    func detachPhrase(from notes: inout [StaffNote]) {
        guard kind == .slur, let number else { return }
        for i in notes.indices {
            let n = notes[i]
            guard n.hand == from.hand, n.beat >= from.beat, n.beat <= to.beat, !n.slurs.isEmpty else { continue }
            let isStart = n.beat == from.beat && n.voice == from.voice && n.pitch == from.pitch
            let isEnd = n.beat == to.beat && n.voice == to.voice && n.pitch == to.pitch
            notes[i]
                .changeSymbols { v in
                    v.slurs.removeAll { s in
                        s.number == number
                            && ((isStart && s.kind == .start) || (isEnd && s.kind == .stop)
                                || (s.kind == .middle && n.beat > from.beat && n.beat < to.beat))
                    }
                }
        }
    }
}

extension ImportModel {
    var selectedPhrases: [ScoreArc] {
        guard let n = selected else { return [] }
        return review.printCurves(bar - 1, 1).filter { $0.kind == .slur && ($0.from == n || $0.to == n) }
    }
    var canEndPhrase: Bool {
        guard let a = phraseAnchor, let b = selected, b.beat > a.beat, b.hand == a.hand else { return false }
        return !selectedPhrases.contains { $0.from == a && $0.to == b }
    }
    func beginPhrase() {
        warning = ""
        phraseAnchor = selected
    }
    func endPhrase(above: Bool) {
        guard canEndPhrase, let a = phraseAnchor, let b = selected, let first = draft.parts.firstIndex(of: a),
            let last = pick
        else { return }
        var busy = Set<Int>()
        for n in draft.parts where n.beat >= a.beat && n.beat <= b.beat {
            for link in n.slurs { busy.insert(link.number) }
        }
        for arc in draft.curves() where arc.from.beat < a.beat && arc.to.beat > b.beat {
            if let number = arc.number { busy.insert(number) }
        }
        guard let free = (1...16).first(where: { !busy.contains($0) }) else {
            warning = "这一段的乐句线编号已满，请先核对已有连线。"
            return
        }
        reviseNotation { l in
            var notes = l.parts
            notes[first].changeSymbols { v in v.slurs.append(.init(kind: .start, number: free, above: above)) }
            notes[last].changeSymbols { v in v.slurs.append(.init(kind: .stop, number: free, above: above)) }
            l.engraved = notes
        }
    }
    func removePhrase(_ link: ScoreArc) {
        guard selectedPhrases.contains(link) else { return }
        reviseNotation { l in
            var notes = l.parts
            link.detachPhrase(from: &notes)
            l.engraved = notes
        }
    }
    var chosenBeat: Double { restSelection?.beat ?? selected?.beat ?? notatedBounds.lowerBound }
    var pedalsHere: [PedalSign] {
        (draft.pedalSigns ?? [])
            .filter { $0.beat >= start && ($0.beat < end || ($0.beat == end && end == draft.length)) }
    }
    func editPedal(_ kind: PedalSign.Kind?, at time: Double) {
        let t = time.roundedToTick
        guard t >= notatedBounds.lowerBound - 0.00001, t <= notatedBounds.upperBound + 0.00001,
            t < draft.length || kind == .stop || kind == nil
        else { return }
        let old = draft.pedalSigns ?? []
        var marks = old.filter { $0.beat != t || $0.kind == .sostenuto }
        if let kind {
            let line = old.first { $0.beat == t && $0.kind != .sostenuto }?.line ?? false
            marks.append(PedalSign(beat: t, kind: kind, line: line))
        }
        marks.sort { $0.beat < $1.beat }
        guard old != marks else { return }
        reviseNotation { $0.pedalSigns = marks.isEmpty ? nil : marks }
    }
}
