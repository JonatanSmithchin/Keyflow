import Foundation

/// Free playing has two distinct operations. Find a starting passage once,
/// then follow the local sequence. Only an explicit user action can seek again.
struct FreeScoreFollower {
    private struct Candidate {
        var steps: Int
        var tones: Int
        var onset: Double
        var evidence: Int { steps + min(tones - 1, 2) }
    }

    private let score: ArraySlice<Step>
    private let meter: Double
    private let startAtOpening: Bool
    private var locations = [Int: [Int]]()
    private var previous = [Int: Candidate]()
    private var searchWindow: Range<Int>?
    private var lastTime: Double?
    private var lastPitch: Int?
    private var onset = -Double.infinity
    private var chord = Set<Int>()
    private var furthest: Int?

    init(steps: ArraySlice<Step>, meter: Int, startAtOpening: Bool = true) {
        score = steps
        self.meter = Double(meter)
        self.startAtOpening = startAtOpening
        for i in steps.indices {
            for key in steps[i].keys { locations[key.pitch, default: []].append(i) }
        }
    }

    mutating func locate(_ pitch: Int, at time: Double, current: Int?, window: Range<Int>?) -> Int? {
        if window != searchWindow || lastTime.map({ time - $0 > 3 || time < $0 }) == true {
            previous.removeAll()
            chord.removeAll()
            onset = -Double.infinity
        }
        searchWindow = window
        defer {
            lastPitch = pitch
            lastTime = time
        }
        if let current, window == nil { return follow(pitch, at: time, from: current) }
        let scope = window ?? score.indices
        guard !scope.isEmpty else { return nil }
        // A manual turn confines the search to the part of the score in view.
        var candidates = [Int: Candidate]()
        var best: Int?
        var strength = 0
        var ties = 0
        for i in locations[pitch] ?? [] where scope.contains(i) {
            if i == scope.lowerBound && (startAtOpening || scope.count == 1) && previous.isEmpty {
                return accept(i, pitch, time, seeking: true)
            }
            let path = extend(i, pitch, time)
            candidates[i] = path
            if path.evidence > strength {
                best = i
                strength = path.evidence
                ties = 1
            } else if path.evidence == strength {
                ties += 1
            }
        }
        previous = candidates
        // A repeated theme has no unique address yet. Wait for the first
        // distinguishing attack instead of picking the earliest occurrence.
        guard let best, ties == 1, strength >= 2 else { return nil }
        return accept(best, pitch, time, seeking: true)
    }

    private func extend(_ i: Int, _ pitch: Int, _ time: Double) -> Candidate {
        if let same = previous[i], lastPitch != pitch, time - same.onset <= 0.12 {
            return Candidate(steps: same.steps, tones: same.tones + 1, onset: same.onset)
        }
        let prior = previous[i - 1]
        let adjacent = prior.map { time - $0.onset >= 0.045 } ?? false
        return Candidate(steps: (adjacent ? prior?.steps ?? 0 : 0) + 1, tones: 1, onset: time)
    }

    private func contains(_ i: Int, _ pitch: Int) -> Bool {
        score.indices.contains(i) && score[i].keys.contains { $0.pitch == pitch }
    }

    private mutating func accept(_ index: Int, _ pitch: Int, _ time: Double, seeking: Bool = false) -> Int {
        previous.removeAll(keepingCapacity: true)
        searchWindow = nil
        furthest = seeking ? index : max(index, furthest ?? index)
        onset = time
        chord = [pitch]
        return index
    }

    private mutating func follow(_ pitch: Int, at time: Double, from current: Int) -> Int {
        guard current + 1 < score.endIndex else { return current }
        // A chord member may also be the melody note on the next beat.
        if time - onset <= 0.12 && contains(current, pitch) && chord.insert(pitch).inserted { return current }
        if contains(current + 1, pitch) { return accept(current + 1, pitch, time) }

        // After two omissions the confirming key is four positions ahead.
        // Show the first confirmed position now, then catch up on the next
        // key. Keep the visible motion bounded even in a fast passage.
        if let prior = previous[current + 3], contains(current + 4, pitch),
            score[current + 4].beat - score[current].beat <= 2 * meter, time - prior.onset >= 0.045, let lastPitch
        {
            let position = accept(current + 3, lastPitch, prior.onset)
            previous[current + 4] = Candidate(steps: 2, tones: 1, onset: time)
            return position
        }

        // Never compare against distant occurrences, even after a long pause.
        // A single stray key is provisional. Two adjacent attacks can confirm
        // one skipped onset, or that the player is repeating a short phrase.
        var candidates = [Int: Candidate]()
        // A series of short rewinds must not walk back into an earlier section.
        let low = max(score.startIndex, (furthest ?? current) - 4)
        let high = min(score.endIndex, current + 4)
        for i in (low..<high).reversed() where i != current && contains(i, pitch) {
            guard abs(score[i].beat - score[current].beat) <= (i < current ? meter : 2 * meter) else { continue }
            let path = extend(i, pitch, time)
            if i > current && (path.steps >= 2 || path.tones >= 2) { return accept(i, pitch, time) }
            if i < current && path.steps >= 2, let lastPitch, lastPitch != pitch, let lastTime,
                time - lastTime >= 0.07,
                !repeatedPair(endingAt: i, first: lastPitch, last: pitch)
            {
                return accept(i, pitch, time)
            }
            candidates[i] = path
        }
        previous = candidates
        return current
    }

    /// Another occurrence of the same pair makes it ambiguous. It can
    /// veto a rewind, but can never itself become a destination.
    private func repeatedPair(endingAt i: Int, first: Int, last: Int) -> Bool {
        (locations[last] ?? []).contains { $0 != i && contains($0 - 1, first) }
    }
}
