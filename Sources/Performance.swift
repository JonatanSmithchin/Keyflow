import Foundation

/// Score following has two policies. In rehearsal a wrong key leaves the target
/// pending. In a continuous take, use prior key timestamps to align substitutions
/// and omissions. A timer never advances the score without a new input.
@MainActor extension Studio {
    private func lookAhead(_ pitch: Int, _ t: Double) -> Int {
        let start = cursor
        let stop = targetEnd
        guard continuous, start < stop, let last = follower.last else { return start }
        let elapsed = t - follower.previousTime
        let steps = self.steps
        let period = follower.period ?? tentativePeriod
        let current = steps[start]
        let nextBoundary = lesson.span(from: current.beat, to: steps[min(stop - 1, start + 1)].beat)
        let gate = cap((period ?? 0.6) * max(0.1, nextBoundary) * 0.43, 0.055, 0.19)
        if elapsed < gate && !pending.isEmpty { return start }
        let active = needed.contains { $0.pitch == pitch }
        var result = start
        if !pending.isEmpty && elapsed >= gate {
            // A delayed chord tone can still belong here. A later matching key
            // or a new attack more than one slot later is evidence of a gap.
            let nextHasPitch = start + 1 < stop && steps[start + 1].keys.contains { $0.pitch == pitch }
            if !active || (nextHasPitch && elapsed > nextBoundary * (period ?? 0.7) * 0.6) {
                if start + 1 < stop { result = start + 1 }
            }
        }
        guard let seconds = period, elapsed >= 0.07, elapsed < max(3.1, seconds * 5) else { return result }
        let distance = elapsed / seconds
        let nearest = abs((lesson.musicalBeat(steps[result].beat) - last.beat) - distance)
        var best = max(0, nearest - 0.15)
        for i in result..<min(stop, start + 5) {
            let d = lesson.musicalBeat(steps[i].beat) - last.beat
            guard d <= 4.01 else { break }
            let error = abs(d - distance)
            let tolerance = cap(d * 0.2, 0.12, 0.48)
            if error < best && error < tolerance && steps[i].keys.contains(where: { $0.pitch == pitch }) {
                best = error
                result = i
            }
        }
        return result
    }
    private var tentativePeriod: Double? {
        let anchors = follower.anchors
        guard let a = anchors.first, let b = anchors.last, b.beat > a.beat else { return nil }
        let t = (b.time - a.time) / (b.beat - a.beat)
        return (0.2...2.8).contains(t) ? t : nil
    }
    private func advancePastUnplayed(_ to: Int) {
        while cursor < to && cursor < targetEnd {
            omissions += needed
            pending.removeAll()
            cursor += 1
        }
    }
    /// Grace keys sound and remain in a take, but never set the tempo,
    /// satisfy the principal attack or cause an omission in continuous mode.
    func optionalGrace(_ p: Int, _ t: Double) -> Hit? {
        if needed.contains(where: { $0.pitch == p }) { return nil }
        // A sustained final note can have a grace just after its release.
        let atEnd = cursor == targetEnd && repeatsSelection
        let recent =
            atEnd
            ? !held.isEmpty || t - lastKeyRelease <= Self.finalGraceWindow
            : follower.last == nil || t - follower.previousTime < 0.45
        for i in [cursor, cursor - 1] where i >= targetStart && i < targetEnd {
            for n in steps[i].keys
            where n.graces.contains(where: { $0.pitch == p && ($0.after ? (i < cursor && recent) : (i == cursor)) }) {
                let repeats = n.graces.filter { $0.pitch == p }.count
                let taken = hits.suffix(24).filter { $0.grace == true && $0.pitch == p && $0.beat == n.beat }.count
                if taken < repeats {
                    return Hit(pitch: p, time: t, beat: n.beat, group: -hits.count - 1, hand: n.hand, grace: true)
                }
            }
        }
        return nil
    }
    func acceptScoreKey(_ p: Int, _ t: Double) -> Hit {
        let next = lookAhead(p, t)
        if next > cursor { advancePastUnplayed(next) }
        let step = steps[cursor]
        let choices = needed
        let exact = choices.first { $0.pitch == p }
        let goal = exact ?? choices.min { abs($0.pitch - p) < abs($1.pitch - p) }
        let nearPrevious = follower.last != nil && t - follower.previousTime < 0.054 && pending.isEmpty
        if exact == nil && (!continuous || nearPrevious) {
            let key = nearPrevious && continuous ? nil : goal
            var h = Hit(
                pitch: p, time: t,
                beat: key == nil ? (hits.last(where: { $0.grace != true })?.beat ?? step.beat) : step.beat,
                group: -hits.count - 1, expected: key?.pitch, hand: key?.hand)
            if key == nil { h.extra = true }
            return h
        }
        guard let match = goal else {
            return Hit(pitch: p, time: t, beat: step.beat, group: -hits.count - 1, extra: true)
        }
        let first = pending.values.min(by: { $0.time < $1.time })
        var h: Hit
        if let first {
            h = first
            h.id = UUID()
            h.pitch = p
            h.time = t
            h.error = first.error.map { $0 + Int(((t - first.time) * 1000).rounded()) }
        } else {
            let skip = max(0, cursor - targetStart - follower.slot - 1)
            h = follower.add(p, t, skipping: skip)
            bpm = follower.bpm
        }
        h.beat = step.beat
        h.hand = match.hand
        h.expected = match.pitch
        h.slotLength = match.length
        pending[match.pitch] = h
        if first == nil && playOther && hands != .both { playAccompaniment(step.beat) }
        if step.keys.allSatisfy({ pending[$0.pitch] != nil }) {
            cursor += 1
            pending.removeAll()
        } else if continuous && cursor == targetEnd - 1 && !repeatsSelection {
            // The final chord may be incomplete. Close only after the player
            // has released all keys and left a full grace period for the chord.
            let id = h.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.45) { [weak self] in
                guard let self, self.live, self.hits.last?.id == id, self.held.isEmpty, self.continuous,
                    self.cursor == self.targetEnd - 1
                else { return }
                self.finish()
            }
        }
        return h
    }
    struct PracticeTarget {
        let bar: Int
        let hand: Hand?
        var label: String {
            if let hand { return "\(hand.rawValue) · 第 \(bar) 小节" }
            return "单练第 \(bar) 小节"
        }
    }
    var reviewSpot: Double? { reviewInsight.beat }
    var practiceBar: Int? { practiceTarget(for: reviewInsight)?.bar }

    func canPractice(_ hand: Hand, at beat: Double) -> Bool {
        guard page == .score, beat >= 0, beat < lesson.length, allowedHands.contains(hand) else { return false }
        let width = Double(lesson.meter)
        let start = floor(beat / width) * width
        let first = stepIndex(at: start)
        let last = stepIndex(at: start + width)
        if hand == hands { return first < last }
        return steps[first..<last].contains { $0.keys.contains { $0.hand == hand } }
    }
    func practiceTarget(for insight: Insight) -> PracticeTarget? {
        guard let beat = insight.beat, canPractice(insight.hand ?? hands, at: beat) else { return nil }
        return PracticeTarget(bar: Int(beat) / lesson.meter + 1, hand: insight.hand)
    }
    func practice(_ target: PracticeTarget) {
        if let hand = target.hand { changeHands(hand) }
        selectRange(target.bar)
    }

    /// Trace pages span two measures. Anchor once when the report opens so a
    /// tap or a manual page turn does not re-center the chart under the pointer.
    var traceBounds: ClosedRange<Double> {
        let width = Double(currentGrid.beats)
        let first = page == .score ? practiceStart : 0
        let last = max(hits.last?.beat ?? 0, omissions.last?.beat ?? 0)
        return first...max(first, (floor(last / width) - 1) * width)
    }
    func focusReview() {
        let bounds = traceBounds
        guard let beat = reviewSpot else {
            pageOffset = bounds.upperBound
            return
        }
        let width = Double(currentGrid.beats)
        pageOffset = cap((floor(beat / width) - 1) * width, bounds.lowerBound, bounds.upperBound)
    }
    func turnTrace(_ direction: Int) {
        let bounds = traceBounds
        let next = (pageOffset ?? bounds.upperBound) + Double(direction * currentGrid.beats)
        pageOffset = cap(next, bounds.lowerBound, bounds.upperBound)
        selectedID = nil
    }
    var errorsByHand: String {
        let wrong = hits.filter { $0.pitchMiss }
        return [Hand.left, .right]
            .map { h in
                let count = wrong.filter { $0.hand == h }.count
                let gaps = omissions.filter { $0.hand == h }.count
                return h.rawValue + "错 \(count) · 漏 \(gaps)"
            }
            .joined(separator: "　")
    }
}
