import Foundation

extension StaffNote {
    var written: (step: String, alter: Int, octave: Int) {
        if let letter = spelling, let alt = accidental, let offset = ScoreCodec.pitchTable[letter],
            (pitch - offset - alt) % 12 == 0
        {
            return (letter, alt, (pitch - offset - alt) / 12 - 1)
        }
        return (String(names[pitch % 12].prefix(1)), isBlack(pitch) ? 1 : 0, pitch / 12 - 1)
    }
    var printedName: String {
        let w = written
        let sign = [-2: "𝄫", -1: "♭", 1: "♯", 2: "𝄪"][w.alter] ?? ""
        return w.step + sign + String(w.octave)
    }
    var position: Int {
        let w = written
        let index = ["C": 0, "D": 1, "E": 2, "F": 3, "G": 4, "A": 5, "B": 6][w.step] ?? 0
        return (w.octave + 1) * 7 + index
    }
}

extension ScoreCodec {
    private static func escape(_ str: String) -> String {
        str.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
    /// Normalized interchange. Export what the player hears after corrections.
    /// Preserve a chord's common attack, split bar-crossing notes into ties and
    /// move overlaps into separate voices rather than shifting their onsets.
    static func write(_ l: Lesson) -> Data {
        let div = 10080
        let ticks = div * 4 / l.denominator
        let barTicks = l.meter * ticks
        let title = escape(l.title)
        let credit =
            l.mutopia.map {
                "<creator type=\"composer\">\(escape($0.composer))</creator>"
                    + "<rights>\(escape($0.license))</rights><source>\(escape($0.attribution))</source>"
            } ?? ""
        var xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <score-partwise version="4.0"><work><work-title>\(title)</work-title></work>
            <identification>\(credit)<miscellaneous><miscellaneous-field name="KeyflowPracticeTempo">\(l.tempo)</miscellaneous-field></miscellaneous></identification>
            <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>
            <part id="P1">
            """
        var byBar = [Int: [StaffNote]]()
        for note in l.parts {
            var onset = Int((note.beat * Double(ticks)).rounded())
            let end = min(barTicks * l.bars, onset + max(1, Int((note.length * Double(ticks)).rounded())))
            while onset < end {
                let bar = onset / barTicks
                let stop = min(end, (bar + 1) * barTicks)
                var n = note
                n.beat = Double(onset % barTicks) / Double(ticks)
                n.key = Target(note.pitch, n.finger, Double(stop - onset) / Double(ticks))
                let continuation = onset != Int((note.beat * Double(ticks)).rounded())
                if continuation {
                    n.tieIn = true
                    n.printedAccidental = nil
                    n.cancelBeforeAlteration = nil
                    n.key = Target(n.pitch, 0, n.length)
                }
                if stop < end { n.tieOut = true }
                if continuation || stop < end {
                    // Only the first segment is attacked. Decorations before
                    // that attack and after the release must not be duplicated.
                    n.changeSymbols { v in
                        v.graces.removeAll { $0.after ? stop < end : continuation }
                        if continuation { v.slurs.removeAll() }
                        let endings: Set<ScoreSign> = [.fermata, .invertedFermata, .trembleEnd]
                        if continuation { v.signs.formIntersection(endings) }
                        if stop < end { v.signs.subtract(endings) }
                    }
                }
                byBar[bar, default: []].append(n)
                onset = stop
            }
        }
        func valid(_ r: Rhythm?, _ d: Int) -> Rhythm? {
            guard let r, r.valid, abs(r.elapsed.quarters * Double(div) - Double(d)) <= 0.51 else { return nil }
            return r
        }
        func notation(_ d: Int, _ rhythm: Rhythm? = nil) -> String {
            if let rhythm, rhythm.unit != nil || rhythm.modification != nil { return rhythm.xmlValue() }
            for (len, kind) in [
                (4.0, "whole"), (2.0, "half"), (1.0, "quarter"), (0.5, "eighth"), (0.25, "16th"), (0.125, "32nd"),
                (0.0625, "64th"),
            ] {
                if d == Int(len * Double(div)) { return "<type>\(kind)</type>" }
                if d == Int(len * Double(div) * 1.5) { return "<type>\(kind)</type><dot/>" }
                for dots in 2...3 where d == Int(len * Double(div) * (2 - pow(0.5, Double(dots)))) {
                    return "<type>\(kind)</type>" + String(repeating: "<dot/>", count: dots)
                }
            }
            return ""
        }
        func hold(_ above: Bool) -> String {
            "<fermata type=\"\(above ? "upright":"inverted")\"/>"
        }
        func rest(_ d: Int, _ staff: Int, _ voice: Int, _ printed: RestMark? = nil) -> String {
            guard d > 0 else { return "" }
            let full = d == barTicks && (printed?.fullBar ?? true)
            let tag = full ? "<rest measure=\"yes\"/>" : "<rest/>"
            let rhythm = valid(printed?.rhythm, d)
            var xml = printed?.hidden == true ? "<note print-object=\"no\">" : "<note>"
            xml +=
                tag + "<duration>\(d)</duration><voice>\(voice)</voice>" + (full ? "" : notation(d, rhythm))
                + "<staff>\(staff)</staff>" + (rhythm?.xmlBeams ?? "")
            let marks = (printed?.fermata.map(hold) ?? "") + (rhythm?.xmlTuplets ?? "")
            if !marks.isEmpty { xml += "<notations>" + marks + "</notations>" }
            return xml + "</note>"
        }
        func cue(_ cue: GraceNote, _ staff: Int, _ voice: Int) -> String {
            let w = cue.note.written
            let when = cue.after ? " steal-time-previous=\"10\"" : ""
            var xml = "<note><grace slash=\"\(cue.slash ? "yes":"no")\"\(when)/><pitch><step>\(w.step)</step>"
            if w.alter != 0 { xml += "<alter>\(w.alter)</alter>" }
            let name = ["quarter", "eighth", "16th", "32nd", "64th", "128th", "256th"][cap(cue.flags, 0, 6)]
            xml += "<octave>\(w.octave)</octave></pitch><voice>\(voice)</voice><type>\(name)</type>"
            if cue.showAccidental == true {
                let acc =
                    [-2: "flat-flat", -1: "flat", 0: "natural", 1: "sharp", 2: "double-sharp"][w.alter] ?? "natural"
                xml += "<accidental>\(acc)</accidental>"
            }
            xml += "<staff>\(staff)</staff>"
            var tags = slurs(cue.slurs ?? [])
            if let finger = cue.finger, finger > 0 {
                tags += "<technical><fingering>\(finger)</fingering></technical>"
            }
            if !tags.isEmpty { xml += "<notations>\(tags)</notations>" }
            return xml + "</note>"
        }
        func slurs(_ links: [SlurEnd]) -> String {
            var tags = ""
            for slur in links {
                let placement = slur.above.map { " placement=\"\($0 ? "above":"below")\"" } ?? ""
                tags += "<slur type=\"\(slur.kind.rawValue)\" number=\"\(cap(slur.number,1,16))\"\(placement)/>"
            }
            return tags
        }
        func symbols(_ n: StaffNote) -> String {
            var tags = slurs(n.slurs)
            let signs = n.signs
            if signs.contains(.arpeggiate) { tags += "<arpeggiate/>" }
            if signs.contains(.fermata) { tags += hold(true) }
            if signs.contains(.invertedFermata) { tags += hold(false) }
            var arts = ""
            for sign in [ScoreSign.accent, .marcato, .staccato, .staccatissimo, .detachedLegato, .tenuto]
            where signs.contains(sign) {
                arts += "<\(sign.rawValue)/>"
            }
            if !arts.isEmpty { tags += "<articulations>" + arts + "</articulations>" }
            var ornaments = ""
            for sign in [ScoreSign.trill, .mordent, .upperMordent, .turn, .invertedTurn] where signs.contains(sign) {
                ornaments += "<\(sign.rawValue)/>"
            }
            if signs.contains(.trembleStart) { ornaments += "<wavy-line type=\"start\"/>" }
            if signs.contains(.trembleEnd) { ornaments += "<wavy-line type=\"stop\"/>" }
            if let t = n.tremolo, t.valid {
                ornaments += "<tremolo type=\"\(t.kind.rawValue)\">\(t.strokes)</tremolo>"
            }
            if !ornaments.isEmpty { tags += "<ornaments>" + ornaments + "</ornaments>" }
            return tags
        }
        func staffKey(_ clef: StaffClef, _ staff: Int) -> String {
            "<clef number=\"\(staff)\"><sign>\(clef.rawValue)</sign><line>\(clef == .treble ? 2:4)</line></clef>"
        }
        func emit(_ n: StaffNote, _ d: Int, _ staff: Int, _ voice: Int, _ chord: Bool) -> String {
            let w = n.written
            var s = "<note>" + (chord ? "<chord/>" : "") + "<pitch><step>\(w.step)</step>"
            if w.alter != 0 { s += "<alter>\(w.alter)</alter>" }
            s += "<octave>\(w.octave)</octave></pitch><duration>\(d)</duration>"
            if n.tieIn { s += "<tie type=\"stop\"/>" }
            if n.tieOut { s += "<tie type=\"start\"/>" }
            let rhythm = valid(n.rhythm, d)
            var duration = notation(d, rhythm)
            if n.printedAccidental == true,
                let name = [-2: "flat-flat", -1: "flat", 0: "natural", 1: "sharp", 2: "double-sharp"][w.alter]
            {
                let name = n.cancelBeforeAlteration == true && abs(w.alter) == 1 ? "natural-" + name : name
                let index = duration.range(of: "<time-modification>")?.lowerBound ?? duration.endIndex
                duration.insert(contentsOf: "<accidental>\(name)</accidental>", at: index)
            }
            s += "<voice>\(voice)</voice>" + duration + (rhythm?.xmlStem ?? "") + "<staff>\(staff)</staff>"
            if !chord { s += rhythm?.xmlBeams ?? "" }
            let marks = symbols(n) + (chord ? "" : (rhythm?.xmlTuplets ?? ""))
            if n.tieIn || n.tieOut || n.finger > 0 || !marks.isEmpty {
                s += "<notations>"
                if n.tieIn { s += "<tied type=\"stop\"/>" }
                if n.tieOut { s += "<tied type=\"start\"/>" }
                if n.finger > 0 { s += "<technical><fingering>\(n.finger)</fingering></technical>" }
                s += marks + "</notations>"
            }
            return s + "</note>"
        }
        struct Cluster {
            var at: Int
            var length: Int
            var keys: [StaffNote]
            var rest: RestMark?
            var track = 1
        }
        let silenceByBar = Dictionary(grouping: l.restMarks, by: { Int($0.beat) / l.meter })
        let pedalByBar = Dictionary(grouping: l.pedalSigns ?? [], by: { min(l.bars - 1, Int($0.beat) / l.meter) })
        let navigation = Dictionary(grouping: l.navigation ?? [], by: \.bar)
        for i in 0..<l.bars {
            let base = Double(i * l.meter)
            let piece = l.shortBars?.first(where: { $0.bar == i + 1 })
            let span = piece.map { cap(Int(($0.beats * Double(ticks)).rounded()), 1, barTicks) } ?? barTicks
            let offset = piece?.pickup == true ? barTicks - span : 0
            let implicit = piece == nil ? "" : " implicit=\"yes\""
            xml += "\n<measure number=\"\(i+1)\"\(implicit)>"
            if i > 0 && l.sourcePages.contains(i + 1) { xml += "<print new-page=\"yes\"/>" }
            let signs = navigation[i + 1] ?? []
            xml += NavigationMark.barlineXML(signs, left: true)
            if i == 0 {
                let hi = staffKey(l.clef(for: .right, at: 0), 1)
                let lo = staffKey(l.clef(for: .left, at: 0), 2)
                xml +=
                    "<attributes><divisions>\(div)</divisions><key><fifths>\(l.keySignature)</fifths></key><time><beats>\(l.meter)</beats><beat-type>\(l.denominator)</beat-type></time><staves>2</staves>"
                    + hi + lo + "</attributes>"
                if let word = l.tempoWord {
                    xml += "<direction><direction-type><words>\(escape(word))</words></direction-type></direction>"
                }
                if let source = l.sourceTempo, source.valid {
                    let playback = "<sound tempo=\"\(source.quarterRate)\"/>"
                    if source.source == .metronome || source.source == .pdf {
                        let dots = String(repeating: "<beat-unit-dot/>", count: source.dots)
                        xml +=
                            "<direction><direction-type><metronome><beat-unit>\(source.unit.rawValue)</beat-unit>\(dots)<per-minute>\(source.value)</per-minute></metronome></direction-type>\(playback)</direction>"
                    } else {
                        xml += playback
                    }
                }
            } else if l.fifths(at: i + 1) != l.fifths(at: i, offset: Double(l.meter)) {
                xml += "<attributes><key><fifths>\(l.fifths(at:i+1))</fifths></key></attributes>"
            }
            for change in l.keyChanges ?? [] where change.bar == i + 1 && (change.offset ?? 0) > 0 {
                let t = cap(Int(((change.offset ?? 0) * Double(ticks)).rounded()) - offset, 0, span)
                if t > 0 { xml += "<forward><duration>\(t)</duration></forward>" }
                xml += "<attributes><key><fifths>\(change.fifths)</fifths></key></attributes>"
                if t > 0 { xml += "<backup><duration>\(t)</duration></backup>" }
            }
            for mark in signs { xml += mark.directionXML(span: span) }
            for p in pedalByBar[i] ?? [] {
                let t = cap(Int(((p.beat - base) * Double(ticks)).rounded()) - offset, 0, span)
                xml +=
                    "<direction placement=\"below\"><direction-type><pedal type=\"\(p.kind.rawValue)\" line=\"\(p.line ? "yes":"no")\"/></direction-type><offset>\(t)</offset><staff>2</staff></direction>"
            }
            var started = false
            for hand in [Hand.right, .left] {
                let staff = hand == .right ? 1 : 2
                let ns = (byBar[i] ?? []).filter { $0.hand == hand }
                var clusters = [Cluster]()
                let grouped = Dictionary(grouping: ns, by: { Int(($0.beat * Double(ticks)).rounded()) - offset })
                for at in grouped.keys.sorted() {
                    let sets = Dictionary(
                        grouping: grouped[at]!, by: { "\($0.voice):\(Int(($0.length*Double(ticks)).rounded()))" })
                    for g in sets.values {
                        let d = Int((g[0].length * Double(ticks)).rounded())
                        // In a chord, MusicXML associates prefix graces with
                        // the first note, and suffix graces with the last.
                        // Concurrent grace groups need independent voices.
                        let decorated = g.filter { !$0.graces.isEmpty }
                        let plain = g.filter { $0.graces.isEmpty }
                        func cluster(_ keys: [StaffNote]) {
                            if !keys.isEmpty {
                                clusters.append(Cluster(at: at, length: d, keys: keys, track: g[0].voice))
                            }
                        }
                        if g.count == 1 || decorated.isEmpty {
                            cluster(g)
                        } else if decorated.count == 1 && decorated[0].graces.allSatisfy({ !$0.after }) {
                            cluster(decorated + plain)
                        } else if decorated.count == 1 && decorated[0].graces.allSatisfy({ $0.after }) {
                            cluster(plain + decorated)
                        } else {
                            cluster(plain)
                            for owner in decorated { cluster([owner]) }
                        }
                    }
                }
                for r in silenceByBar[i] ?? [] where r.hand == hand {
                    let t = Int(((r.beat - base) * Double(ticks)).rounded()) - offset
                    let d = Int((r.length * Double(ticks)).rounded())
                    if t >= 0 && t < span && d > 0 {
                        clusters.append(
                            .init(at: t, length: min(span - t, d), keys: [], rest: r, track: r.voice ?? 1))
                    }
                }
                clusters.sort { a, b in
                    if a.track != b.track { return a.track < b.track }
                    if a.at != b.at { return a.at < b.at }
                    return a.length > b.length
                }
                var lines = [[Cluster]]()
                for c in clusters where c.at >= 0 && c.at < span {
                    if let k = lines.firstIndex(where: {
                        ($0.last?.at ?? 0) + ($0.last?.length ?? 0) <= c.at && $0.first?.track == c.track
                    }) {
                        lines[k].append(c)
                    } else {
                        lines.append([c])
                    }
                }
                if lines.isEmpty { lines = [[]] }
                var assigned = Set<Int>()
                for (v, line) in lines.enumerated() {
                    let preferred = line.first?.track ?? (staff == 1 ? 1 : 51)
                    let voice =
                        !assigned.contains(preferred) ? preferred : (1...99).first { !assigned.contains($0) } ?? 99
                    assigned.insert(voice)
                    if started { xml += "<backup><duration>\(span)</duration></backup>" }
                    started = true
                    var cursor = 0
                    func gap(_ delta: Int) -> String {
                        guard delta > 0 else { return "" }
                        // Empty time in a scanned source is not evidence of
                        // a printed rest, in particular for cross-staff notes.
                        if lines.count > 1 || l.systems != nil {
                            return
                                "<forward><duration>\(delta)</duration><voice>\(voice)</voice><staff>\(staff)</staff></forward>"
                        }
                        return rest(delta, staff, voice)
                    }
                    var changes = (l.clefs ?? [])
                        .filter {
                            $0.hand == hand && $0.beat >= base && $0.beat < base + Double(l.meter) && $0.beat > 0
                        }
                    for item in line {
                        xml += gap(item.at - cursor)
                        if v == 0 {
                            while let c = changes.first,
                                Int(((c.beat - base) * Double(ticks)).rounded()) - offset <= item.at
                            {
                                xml += "<attributes>" + staffKey(c.clef, staff) + "</attributes>"
                                changes.removeFirst()
                            }
                        }
                        if let r = item.rest { xml += rest(item.length, staff, voice, r) }
                        let graces = item.keys.flatMap(\.graces)
                        for g in graces where !g.after { xml += cue(g, staff, voice) }
                        for (j, n) in item.keys.enumerated() {
                            xml += emit(n, min(span - item.at, item.length), staff, voice, j > 0)
                        }
                        for g in graces where g.after { xml += cue(g, staff, voice) }
                        cursor = item.at + item.length
                    }
                    xml += gap(span - cursor)
                }
            }
            xml += NavigationMark.barlineXML(signs, left: false)
            xml += "</measure>"
        }
        xml += "\n</part></score-partwise>"
        return Data(xml.utf8)
    }
}

extension Rhythm {
    fileprivate func xmlValue() -> String {
        var body = unit.map { "<type>\($0.rawValue)</type>" + String(repeating: "<dot/>", count: dots) } ?? ""
        if let m = modification {
            body +=
                "<time-modification><actual-notes>\(m.actual)</actual-notes><normal-notes>\(m.normal)</normal-notes>"
            if let normalUnit {
                body += "<normal-type>\(normalUnit.rawValue)</normal-type>"
                body += String(repeating: "<normal-dot/>", count: normalDots)
            }
            body += "</time-modification>"
        }
        return body
    }
    fileprivate var xmlStem: String { stemUp.map { "<stem>\($0 ? "up" : "down")</stem>" } ?? "" }
    fileprivate var xmlBeams: String {
        beams.sorted { $0.level < $1.level }
            .map { "<beam number=\"\($0.level)\">\($0.kind.rawValue)</beam>" }.joined()
    }
    fileprivate var xmlTuplets: String {
        var tags = ""
        for g in groups where g.start {
            var item = "<tuplet type=\"start\" number=\"\(g.number)\" show-number=\"\(g.display.rawValue)\""
            if let bracket = g.bracket { item += " bracket=\"\(bracket ? "yes" : "no")\"" }
            if let above = g.above { item += " placement=\"\(above ? "above":"below")\"" }
            item += "><tuplet-actual><tuplet-number>\(g.ratio.actual)</tuplet-number></tuplet-actual>"
            item += "<tuplet-normal><tuplet-number>\(g.ratio.normal)</tuplet-number></tuplet-normal></tuplet>"
            tags += item
        }
        for g in groups.reversed() where g.stop {
            tags += "<tuplet type=\"stop\" number=\"\(g.number)\"/>"
        }
        return tags
    }
}

extension NavigationMark {
    fileprivate func directionXML(span: Int) -> String {
        var value = target.isEmpty ? "1" : target
        let tag: String
        let printed: String
        switch kind {
        case .segno:
            tag = "segno"
            printed = "<segno/>"
        case .coda:
            tag = "coda"
            printed = "<coda/>"
        case .daCapo:
            tag = "dacapo"
            value = "yes"
            printed = "<words>D.C.</words>"
        case .dalSegno:
            tag = "dalsegno"
            printed = "<words>D.S.</words>"
        case .toCoda:
            tag = "tocoda"
            printed = "<words>To Coda</words>"
        case .fine:
            tag = "fine"
            value = target.isEmpty ? "yes" : target
            printed = "<words>Fine</words>"
        default: return ""
        }
        let attr = value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let offset = kind == .segno || kind == .coda ? "" : "<offset>\(span)</offset>"
        let sound = manual ? "" : "<sound \(tag)=\"\(attr)\"/>"
        return
            "<direction placement=\"above\"><direction-type>\(printed)</direction-type>\(offset)\(sound)</direction>"
    }
    fileprivate static func barlineXML(_ signs: [NavigationMark], left: Bool) -> String {
        let side = left ? "left" : "right"
        var body = ""
        if let e = signs.first(where: { left ? $0.kind == .ending : $0.kind == .close || $0.kind == .discontinue }),
            !e.passes.isEmpty
        {
            let n = e.passes.map(String.init).joined(separator: ",")
            let type = left ? "start" : e.kind == .discontinue ? "discontinue" : "stop"
            body += "<ending number=\"\(n)\" type=\"\(type)\"/>"
        }
        if let r = signs.first(where: { $0.kind == (left ? .forward : .backward) }) {
            let times = left || r.times == 2 ? "" : " times=\"\(r.times)\""
            body += "<repeat direction=\"\(left ? "forward" : "backward")\"\(times)/>"
        }
        return body.isEmpty ? "" : "<barline location=\"\(side)\">\(body)</barline>"
    }
}
