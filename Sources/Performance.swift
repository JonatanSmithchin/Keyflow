import Foundation

/// A substitution stays provisional until the next attack can distinguish it
/// from an insertion or deletion. Never copy the full performance or audio state.
struct ScoreCheckpoint {
    let cursor: Int
    let pending: [Int: Hit]
    let follower: Follower
    let hitIndex: Int
    let omissionCount: Int
}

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

    /// Restore score and clock together. Reassigning a key must never play it
    /// again, reorder note-offs or change the actual performance timestamps.
    func realignScore(_ pitch: Int, at time: Double) -> Bool {
        guard continuous, let last = checkpoints.last, let previous = hits.last else { return false }
        let list = steps
        let end = targetEnd
        // A correct chord member may arrive between a stray attack and the
        // note it displaced. Retain those members and their original timing.
        let wrong = hits[last.hitIndex]
        if time - wrong.time < 0.18, previous.group == wrong.group,
            list[last.cursor].keys.count > 1, wrong.expected == pitch,
            hits.count > last.hitIndex + 1
        {
            cursor = last.cursor
            pending = last.pending
            for hit in hits[(last.hitIndex + 1)...] where hit.group == wrong.group {
                if let key = hit.expected { pending[key] = hit }
            }
            markExtra(last.hitIndex)
            checkpoints.removeAll()
            return true
        }
        guard last.hitIndex == hits.count - 1, time - previous.time < 3,
            !needed.contains(where: { $0.pitch == pitch })
        else {
            // Keep the provisional assignment through the rest of this chord.
            if time - wrong.time >= 0.18 || cursor != last.cursor { checkpoints.removeAll() }
            return false
        }
        if cursor == end && repeatsSelection && held.isEmpty && !pedalDown,
            list[targetStart].keys.contains(where: { $0.pitch == pitch })
        {
            return false
        }

        // If A–B–A is played as B–A, two matching onsets at normal spacing
        // favor a missing A. A quick retrigger instead favors an extra B.
        let turn =
            last.cursor + 2 < end && time - previous.time >= 0.18
            && list[last.cursor + 1].keys.contains { $0.pitch == previous.pitch }
            && list[last.cursor + 2].keys.contains { $0.pitch == pitch }
        if !turn,
            let saved = checkpoints.last(where: { state in
                state.pending[pitch] == nil && list[state.cursor].keys.contains { $0.pitch == pitch }
                    && hits[state.hitIndex...].allSatisfy(\.pitchMiss)
            })
        {
            restoreCheckpoint(saved)
            for index in saved.hitIndex..<hits.count { markExtra(index) }
            if pending.isEmpty { checkRecoveredTime(time) }
            return true
        }

        // Two pitches in score order are evidence for a skipped group even
        // before tempo is known, or when the player didn't leave a gap.
        guard last.cursor + 1 < end else { return false }
        for i in (last.cursor + 1)..<min(end, last.cursor + 4) {
            let step = list[i]
            guard let note = step.keys.first(where: { $0.pitch == previous.pitch }) else { continue }
            let sameChord =
                time - previous.time < 0.18 && pitch != previous.pitch
                && step.keys.contains { $0.pitch == pitch }
            let nextGroup =
                i + 1 < end && time - previous.time >= 0.054
                && list[i + 1].keys.contains { $0.pitch == pitch }
            guard sameChord || nextGroup else { continue }
            restoreCheckpoint(last)
            advancePastUnplayed(i)
            checkRecoveredTime(previous.time)
            var aligned = scoreAttack(note, pitch: previous.pitch, time: previous.time)
            aligned.id = previous.id
            aligned.velocity = previous.velocity
            aligned.channel = previous.channel
            aligned.acoustic = previous.acoustic
            aligned.duration = previous.duration
            hits[last.hitIndex] = aligned
            pending[note.pitch] = aligned
            if !sameChord { advancePastUnplayed(i + 1) }
            return true
        }
        return false
    }
    private func markExtra(_ index: Int) {
        var extra = hits[index]
        extra.expected = nil
        extra.extra = true
        extra.hand = nil
        extra.error = nil
        extra.group = -index - 1
        extra.beat = steps[cursor].beat
        hits[index] = extra
    }
    private func restoreCheckpoint(_ state: ScoreCheckpoint) {
        checkpoints.removeAll(keepingCapacity: true)
        cursor = state.cursor
        pending = state.pending
        follower = state.follower
        bpm = follower.bpm
        omissions.removeLast(omissions.count - state.omissionCount)
    }
    private func checkRecoveredTime(_ time: Double) {
        guard follower.slot >= 0 else { return }
        if let period = follower.period {
            let distance = follower.at(cursor - targetStart) - follower.at(follower.slot)
            let delta = time - (follower.expectedTime + distance * period)
            if abs(delta) <= max(0.09, 0.4 * period * min(1, distance)) { return }
        }
        // A compressed skip or an extra beat changes phase. Relearn from
        // here rather than penalizing the next several correctly played notes.
        follower.restartTiming()
        bpm = nil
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
    func acceptScoreKey(_ p: Int, _ t: Double, recoveredFrom: Int?) -> Hit {
        let next = recoveredFrom == nil ? lookAhead(p, t) : cursor
        if next > cursor { advancePastUnplayed(next) }
        let step = steps[cursor]
        let choices = needed
        let exact = choices.first { $0.pitch == p }
        if exact != nil && checkpoints.last?.cursor != cursor { checkpoints.removeAll(keepingCapacity: true) }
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
        if continuous && exact == nil {
            checkpoints.append(
                ScoreCheckpoint(
                    cursor: cursor, pending: pending, follower: follower, hitIndex: hits.count,
                    omissionCount: omissions.count))
            if checkpoints.count > 2 { checkpoints.removeFirst() }
        }
        let first = pending.isEmpty
        let h = scoreAttack(match, pitch: p, time: t)
        pending[match.pitch] = h
        if first && playOther && hands != .both && (recoveredFrom ?? -1) < cursor { playAccompaniment(step.beat) }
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
    private func scoreAttack(_ note: StaffNote, pitch: Int, time: Double) -> Hit {
        var hit: Hit
        if let first = pending.values.min(by: { $0.time < $1.time }) {
            hit = first
            hit.id = UUID()
            hit.pitch = pitch
            hit.time = time
            hit.error = first.error.map { $0 + Int(((time - first.time) * 1000).rounded()) }
        } else {
            let skip = max(0, cursor - targetStart - follower.slot - 1)
            // Two large, same-direction offsets on otherwise matching pitches
            // indicate a phase shift. A single early/late note is still graded.
            if continuous, pitch == note.pitch, skip == 0, let period = follower.period,
                let last = follower.last, let error = last.error
            {
                let gap = follower.at(follower.slot + 1) - follower.at(follower.slot)
                let delta = time - follower.expectedTime - gap * period
                let limit = max(0.1, period * min(1, gap) * 0.45)
                if abs(Double(error)) > limit * 1000 && abs(delta) > limit && delta * Double(error) > 0 {
                    follower.restartTiming()
                }
            }
            hit = follower.add(pitch, time, skipping: skip)
            bpm = follower.bpm
        }
        hit.beat = note.beat
        hit.hand = note.hand
        hit.expected = note.pitch
        hit.slotLength = note.length
        return hit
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
