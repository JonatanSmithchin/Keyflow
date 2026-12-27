import Foundation

/// Keep the transport separate from SessionMode. A suspended replay still owns
/// its position, the highlighted keys and the return destination, but no clock.
enum PlaybackMotion: Equatable {
    case running, paused
    case seeking(resume: Bool)
    var dragging: Bool {
        if case .seeking = self { return true }
        return false
    }
}

struct PlaybackFrame {
    var attack = 0
    var pedal = 0
    var down = false
    var held = [Hit]()
    var sustained = [Hit]()
}

/// A random-access snapshot needs the last key-down for each sounding pitch,
/// including notes released while CC64 was down. Intervals are [start, end).
struct PlaybackIndex {
    let notes: [Hit]
    let pedals: [Pedal]
    private let tails: [Double]
    private let latestEnd: [Double]
    private let duration: Double

    init(_ notes: [Hit] = [], _ pedals: [Pedal] = [], until: Double = 0) {
        self.notes = notes
        self.pedals = pedals
        duration = until
        var nextUp = [Double](repeating: until, count: pedals.count + 1)
        for i in pedals.indices.reversed() {
            nextUp[i] = pedals[i].down ? nextUp[i + 1] : pedals[i].time
        }
        var next = [Int: Double]()
        var ends = [Double](repeating: 0, count: notes.count)
        for i in notes.indices.reversed() {
            let n = notes[i]
            let release = n.time + n.duration
            let p = Self.upperBound(pedals, release, \.time)
            let end = p > 0 && pedals[p - 1].down ? nextUp[p] : release
            // A re-strike supersedes the earlier voice on this same piano key.
            ends[i] = min(end, next[n.pitch] ?? until)
            next[n.pitch] = n.time
        }
        tails = ends
        var last = 0.0
        latestEnd = ends.map { end in
            last = max(last, end)
            return last
        }
    }

    // Use one tolerance for attacks and releases. Subtracting an excerpt's
    // origin can leave (8 + 1/3) - 8 a few ulps later than 1/3. At 240 BPM
    // even one 1/10080 beat tick is over 24,000 times this tolerance.
    private static let edge = 1e-9
    private static func upperBound<E>(_ a: [E], _ time: Double, _ key: KeyPath<E, Double>) -> Int {
        var lo = 0
        var hi = a.count
        while lo < hi {
            let i = (lo + hi) / 2
            if a[i][keyPath: key] <= time + edge { lo = i + 1 } else { hi = i }
        }
        return lo
    }
    func attackIndex(at t: Double) -> Int { Self.upperBound(notes, t, \.time) }

    /// The falling preview looks through jumps on the expanded clock.
    /// Keep it bounded to the visible interval even in a long performance.
    func visibleKeys(at time: Double, through end: Double) -> [Hit] {
        let right = attackIndex(at: end)
        var i = attackIndex(at: time)
        while i > 0 && latestEnd[i - 1] > time { i -= 1 }
        return notes[i..<max(i, right)].filter { $0.time + $0.duration > time + Self.edge }
    }
    func frame(at time: Double) -> PlaybackFrame {
        let t = cap(time, 0, duration)
        let pedal = Self.upperBound(pedals, t, \.time)
        var frame = PlaybackFrame(
            attack: attackIndex(at: t), pedal: pedal, down: t < duration && pedal > 0 && pedals[pedal - 1].down)
        var i = frame.attack
        while i > 0 && latestEnd[i - 1] > t + Self.edge {
            i -= 1
            guard tails[i] > t + Self.edge else { continue }
            let n = notes[i]
            if n.time + n.duration > t + Self.edge {
                frame.held.append(n)
            } else if frame.down {
                frame.sustained.append(n)
            }
        }
        return frame
    }
}

struct PlaybackOrigin {
    var cursor: Int
    var top: Int?
    var offset: Double?
    var selection: UUID?
}

extension Studio {
    var replayAudio: PianoSound { borrowedOutput ?? audio }
    var paused: Bool { motion == .paused }

    /// Stop the device and timer once on mouse down, not once per pointer event.
    private func suspendReplay() {
        clock?.invalidate()
        clock = nil
        replayAudio.silence()
    }

    func dragPlayback(to seconds: Double) {
        guard playing, seconds.isFinite else { return }
        if !motion.dragging {
            let resume = !paused
            suspendReplay()
            motion = .seeking(resume: resume)
            manualTop = nil
            pageOffset = nil
            selectedID = nil
        }
        applyFrame(at: seconds, audible: false)
    }

    func finishPlaybackDrag() {
        guard playing, case .seeking(let resume) = motion else { return }
        if resume && progress < until {
            runPlayback(from: progress)
        } else {
            motion = .paused
        }
    }

    func seek(to seconds: Double) {
        guard playing, seconds.isFinite, !motion.dragging else { return }
        dragPlayback(to: seconds)
        finishPlaybackDrag()
    }

    func togglePause() {
        guard playing, !motion.dragging else { return }
        if paused {
            runPlayback(from: progress >= until ? 0 : progress)
        } else {
            suspendReplay()
            motion = .paused
            applyFrame(at: max(progress, now - liveStart), audible: false)
        }
    }

    func runPlayback(from position: Double) {
        guard playing else { return }
        motion = .running
        if !routePaused {
            replayAudio.setup()
            audioProblem = replayAudio.lastError
        }
        applyFrame(at: position, audible: !routePaused)
        liveStart = now - progress
        startClock()
        scheduleReplayWakeup()
    }

    private func applyFrame(at seconds: Double, audible: Bool) {
        progress = cap(seconds, 0, until)
        let frame = timeline.frame(at: progress)
        currentPlaybackIndex = frame.attack
        pedalIndex = frame.pedal
        pedalDown = frame.down
        if audible { replayAudio.pedal(pedalDown) }
        activeNotes.removeAll(keepingCapacity: true)
        for n in frame.held.reversed() {
            activeNotes[n.pitch] = n.time + n.duration
            if audible { playAttack(n, at: progress) }
        }
        lit = Set(activeNotes.keys)
        if audible {
            for n in frame.sustained {
                // Rebuild the resonance quietly without lighting a released key.
                playAttack(n, at: progress, resonance: true)
                replayAudio.release(n.pitch)
            }
        }
        if page == .score {
            cursor = rowDemo == nil ? targetStart : (events.first?.group ?? 0)
            if frame.attack > 0 { followAttack(events[frame.attack - 1]) }
        }
    }

    func followAttack(_ n: Hit) {
        if mode == .demo {
            cursor = n.group
        } else if page == .score {
            let i = stepIndex(at: n.beat)
            if i < steps.count && steps[i].beat == n.beat { cursor = i }
        }
    }

    func playAttack(_ e: Hit, at t: Double, resonance: Bool = false) {
        guard !routePaused else { return }
        let base = e.velocity ?? (e.hand == .left && hands == .both ? 66 : 85)
        let age = max(0, t - e.time)
        let gain = resonance ? 0.55 * exp(-age / 2.5) : 1
        let velocity = Int((Double(base) * gain).rounded())
        guard velocity > 0 else { return }
        let guided = !resonance && mode == .demo && guideIDs.contains(e.id)
        replayAudio.note(e.pitch, velocity: UInt8(cap(velocity, 1, 127)), sing: guided && guide == .hum)
        if guided && guide == .names && age < 0.04 { replayAudio.speak(e.pitch, max(0.01, e.duration - age)) }
    }
}

extension Studio {
    /// The demo clock skips the unprinted part of pickups and short endings.
    /// A take follows the actual attacks, even if the pianist stopped to think.
    func replayBeat(at time: Double, next: Int? = nil) -> Double {
        if mode == .demo {
            if let demoRoute { return demoRoute.written(lesson, at: time * Double(tempo) / 60) }
            return lesson.writtenBeat(from: practiceStart, elapsed: time * Double(tempo) / 60, until: practiceEnd)
        }
        let i = next ?? timeline.attackIndex(at: time)
        guard i > 0 else { return page == .score ? practiceStart : 0 }
        let n = events[i - 1]
        let seconds = max(0.001, n.beatSeconds)
        let span = max(0, time - n.time) / seconds
        if page == .score {
            let nextBeat = i < events.count ? events[i].beat : n.beat + n.slotLength
            return cap(n.beat + min(span, max(0, nextBeat - n.beat)), practiceStart, practiceEnd)
        }
        return max(0, n.plotBeat + span)
    }

    var playbackVisit: Int { demoRoute?.index(at: progress * Double(tempo) / 60) ?? 0 }
    func playbackBar(at seconds: Double) -> Int {
        if mode == .demo, let route = demoRoute, !route.visits.isEmpty {
            return route.visits[route.index(at: seconds * Double(tempo) / 60)].bar
        }
        let beat = replayBeat(at: seconds)
        let bar = Int(max(0, beat) / Double(currentGrid.beats)) + 1
        return page == .score ? cap(bar, startBar, endBar) : bar
    }

    var jumpsByBar: Bool { mode == .demo && barTimes.count > 1 }
    var skipSeconds: Double { until <= 12 ? 0.5 : 5 }
    func skipPlayback(_ direction: Int) {
        guard playing else { return }
        if jumpsByBar {
            let index = cap(playbackVisit + direction, 0, barTimes.count - 1)
            seek(to: barTimes[index])
        } else {
            seek(to: progress + Double(direction) * skipSeconds)
        }
    }
}

extension Studio {
    /// The visual keyboard and both paper views follow the same half-open
    /// attack intervals. Pedal resonance does not keep a key depressed.
    func playingNow(_ note: StaffNote, at t: Double) -> Bool {
        guard playing, lit.contains(note.pitch) else { return false }
        let start = note.tremolo?.kind == .stop ? note.beat - note.length : note.beat
        let end = note.beat + note.length * (note.tremolo?.kind == .start ? 2 : 1)
        return t + 0.0000001 >= start && t < end - 0.0000001
    }
    func currentScoreEvents(_ bar: Int) -> [ScoreEvent] {
        let beat = progressBeat
        var result = printNotes(bar - 1, 1).filter { playingNow($0, at: beat) }.map(ScoreEvent.note)
        for r in printRests(bar - 1, 1) where r.hidden != true && beat >= r.beat && beat < r.beat + r.length {
            result.append(.rest(r))
        }
        return result
    }
}

struct FallingKey {
    let hand: Hand
    let pitch: Int
    let printedName: String
    let distance: Double
    let length: Double
}
extension Studio {
    func rollWindow(at position: Double) -> [FallingKey] {
        if mode == .demo {
            let tick = 60.0 / Double(tempo)
            return timeline.visibleKeys(at: progress, through: progress + 5.6 * tick)
                .map { hit in
                    let original = printedNameForAttack(hit)
                    return .init(
                        hand: hit.hand ?? .right, pitch: hit.pitch, printedName: original,
                        distance: (hit.time - progress) / tick, length: hit.duration / tick)
                }
        }
        let current = lesson.musicalBeat(position)
        let from = practiceStart
        let to = practiceEnd
        var result = [FallingKey]()
        for n in demonstrationNotes {
            if n.beat >= to { break }
            let stop = min(n.beat + n.length, to)
            if stop <= position - 0.0001 || stop <= from { continue }
            let attack = max(n.beat, from)
            let distance = lesson.musicalBeat(attack) - current
            if distance > 5.6 { break }
            result.append(
                .init(
                    hand: n.hand, pitch: n.pitch, printedName: n.printedName,
                    distance: distance, length: lesson.span(from: attack, to: stop)))
        }
        return result
    }
    private func printedNameForAttack(_ hit: Hit) -> String {
        guard hit.grace != true, steps.indices.contains(hit.group) else { return pitchName(hit.pitch) }
        return steps[hit.group].keys.first { $0.pitch == hit.pitch }?.printedName ?? pitchName(hit.pitch)
    }
}
