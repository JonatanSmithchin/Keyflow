import Foundation

@main struct CodecTests {
    static func compare(_ l: Lesson, _ fixture: String) throws {
        let reference = try JSONDecoder()
            .decode([[Double]].self, from: Data(contentsOf: URL(fileURLWithPath: "tests/Fixtures/\(fixture).json")))
        let found = l.parts.map { [$0.beat, Double($0.pitch), $0.length, $0.hand == .right ? 1.0 : 2.0] }
        guard reference == found else {
            print(
                "Actual: \(found.count), expected \(reference.count) missing \(Set(reference).subtracting(found).prefix(6)) extra \(Set(found).subtracting(reference).prefix(6))"
            )
            exit(1)
        }
    }

    /// Disjoint fragments occur in optical exports. In a user-authored
    /// ensemble score independent parts are never silently folded into piano.
    static func splitPair() throws {
        func attack(_ octave: Int, _ duration: Int, _ staff: Int = 1) -> String {
            "<note><pitch><step>F</step><octave>\(octave)</octave></pitch><duration>\(duration)</duration><staff>\(staff)</staff></note>"
        }
        let space = #"<note><rest measure="yes"/><duration>4</duration></note>"#
        func fragment(_ key: String, _ pitch: Int, _ unit: Int, shared: Bool = false) -> String {
            """
            <part id="\(key)">
            <measure number="1"><attributes><divisions>\(unit)</divisions><clef><sign>\(key)</sign></clef></attributes>
            \(shared ? attack(pitch,4*unit) : space)</measure>
            <measure number="2">\(attack(pitch,4*unit))</measure>
            </part>
            """
        }
        let primary = """
            <part id="P"><measure number="1"><attributes><divisions>1</divisions>
            <time><beats>4</beats><beat-type>4</beat-type></time><staves>2</staves>
            <clef number="1"><sign>G</sign></clef><clef number="2"><sign>F</sign></clef></attributes>
            \(attack(5,4))<backup><duration>4</duration></backup>\(attack(2,4,2))</measure>
            <measure number="2"><print new-page="yes"/>\(space)<backup><duration>4</duration></backup>
            <note><rest measure="yes"/><duration>4</duration><staff>2</staff></note></measure></part>
            """
        func read(_ scan: Bool, _ shared: Bool) throws -> Lesson {
            let data =
                "<score-partwise>" + fragment("G", 7, 3, shared: shared) + fragment("F", 3, 2) + primary
                + "</score-partwise>"
            return try ScoreCodec.musicXML(Data(data.utf8), title: "test", optical: scan)
        }
        let l = try read(true, false)
        precondition(l.parts.map(\.pitch) == [41, 77, 53, 101] && l.parts.map(\.beat) == [0, 0, 4, 4])
        precondition(l.parts.map(\.hand) == [.left, .right, .left, .right] && l.parts.allSatisfy { $0.length == 4 })
        precondition(l.restMarks.isEmpty && l.sourcePages == [1, 2] && l.checkBars.isEmpty)
        let separate = try read(false, false)
        let concurrent = try read(true, true)
        precondition(separate.parts.map(\.pitch) == [41, 77] && separate.restMarks.count == 2)
        precondition(separate.parts == concurrent.parts)
        print("PASS optical G/F rejoin, independent divisions, piano-only ensemble and simultaneous-part exclusions")
    }

    // Two simultaneous staves may have the same pitch but different releases.
    // Keep the independent notation even when one physical key is graded.
    static func unison() throws {
        var l = Lesson(title: "Two staves", caption: "", tempo: 80, targets: [])
        l.barCount = 2
        l.engraved = [
            .init(beat: 0, key: Target(60, 0, 1), hand: .right),
            .init(beat: 0, key: Target(60, 0, 4), hand: .left, tieOut: true),
            .init(beat: 1, key: Target(41, 0, 1), hand: .right),
            .init(beat: 2, key: Target(36, 0, 1), hand: .right),
            .init(beat: 3, key: Target(38, 0, 1), hand: .right),
            .init(beat: 4, key: Target(60, 0, 1), hand: .left, tieIn: true),
            .init(beat: 5, key: Target(84, 0, 1), hand: .left),
            .init(beat: 6, key: Target(88, 0, 1), hand: .left),
            .init(beat: 7, key: Target(91, 0, 1), hand: .left),
        ]
        for reverse in [false, true] {
            if reverse { l.engraved!.swapAt(0, 1) }
            let shared = l.playable(.both).filter { $0.pitch == 60 }
            precondition(shared.count == 1 && shared[0].length == 5)
            precondition(l.playable(.left).first?.length == 5 && l.playable(.right).first?.length == 1)
            precondition(l.steps(.both).first?.keys.count == 1 && !l.steps(.both).contains { $0.beat == 4 })
            let round = try MIDIFile.read(MIDIFile.score(l), title: "Roundtrip")
            precondition(round.parts.count == 8 && round.parts.filter { $0.pitch == 60 }.count == 2)
            precondition(round.playable(.left).map(\.pitch) == [60, 84, 88, 91])
            precondition(round.playable(.right).map(\.pitch) == [60, 41, 36, 38])
            precondition(round.playable(.left).first?.length == 5 && round.playable(.right).first?.length == 1)
            l.pedalSigns = [
                .init(beat: 0, kind: .start, line: false), .init(beat: 4, kind: .change, line: false),
                .init(beat: 8, kind: .stop, line: false),
            ]
            func pedals(_ first: Int) -> [Double] {
                LineMap(
                    lesson: l, notes: [], rests: [], first: first, count: 1, width: 550, height: 160, staff: true,
                    labels: false
                )
                .pedals.map(\.beat)
            }
            precondition(pedals(0) == [0] && pedals(1) == [4, 8])
        }
        l.engraved = l.parts.filter { $0.hand == .left }
        let one = try MIDIFile.read(MIDIFile.score(l), title: "LH")
        precondition(one.parts.allSatisfy { $0.hand == .left })
        print("PASS shared key, unequal releases, cross-staff MIDI, single-hand MIDI and pedal boundaries")
    }

    static func graceOwners() throws {
        var l = Lesson(title: "Ornaments in chords", caption: "", tempo: 80, targets: [])
        l.barCount = 1
        let initial = [60, 64, 67].map { StaffNote(beat: 0, key: Target($0, 0, 4), hand: .right) }
        for a in 0...2 {
            for b in 0...2 {
                for flags in 0...6 {
                    var chord = initial
                    chord[a].changeSymbols { $0.graces = [GraceNote(pitch: 62, slash: true, flags: flags)] }
                    chord[b]
                        .changeSymbols {
                            $0.graces.append(GraceNote(pitch: 65, slash: false, after: true, flags: flags))
                        }
                    l.engraved = chord
                    let again = try ScoreCodec.musicXML(ScoreCodec.write(l), title: l.title)
                    precondition(again.parts.count == 3)
                    for (m, n) in zip(chord, again.parts) {
                        precondition(m.pitch == n.pitch && m.graces.map(\.pitch) == n.graces.map(\.pitch))
                        precondition(
                            m.graces.map(\.after) == n.graces.map(\.after)
                                && m.graces.map(\.flags) == n.graces.map(\.flags))
                    }
                }
            }
        }
        var note = StaffNote(beat: 0, key: Target(64, 3, 9), hand: .right)
        note.changeSymbols {
            $0.graces = [.init(pitch: 62, slash: true), .init(pitch: 65, slash: false, after: true)]
            $0.signs = [.accent, .fermata]
        }
        l.barCount = 3
        l.engraved = [note]
        let again = try ScoreCodec.musicXML(ScoreCodec.write(l), title: l.title)
        precondition(again.parts.count == 3 && again.parts.map(\.finger) == [3, 0, 0])
        precondition(again.parts.map(\.signs) == [[.accent], [], [.fermata]])
        precondition(again.parts.map { $0.graces.map(\.pitch) } == [[62], [], [65]])
        precondition(again.playable(.right).map { $0.graces.map(\.pitch) } == [[62, 65]])
        precondition(again.playable(.right).map(\.length) == [9])
        print("PASS 63 chord ornament assignments and grace placement across barlines")
    }
    static func layers() {
        var l = Lesson(title: "Two voices", caption: "", tempo: 80, targets: [])
        l.barCount = 1
        var notes: [StaffNote] = [
            .init(beat: 0, key: Target(64, 0, 4), hand: .right, voice: 2),
            .init(beat: 0, key: Target(67, 0, 4), hand: .right, voice: 2),
            .init(beat: 0, key: Target(72, 0, 1), hand: .right),
            .init(beat: 1, key: Target(74, 0, 0.25), hand: .right),
            .init(beat: 1.25, key: Target(76, 0, 0.5), hand: .right),
            .init(beat: 1.75, key: Target(72, 0, 0.25), hand: .right),
            .init(beat: 2, key: Target(101, 0, 2), hand: .right),
            .init(beat: 2, key: Target(43, 0, 2), hand: .left),
        ]
        notes[6].changeSymbols { $0.signs.insert(.fermata) }
        l.engraved = notes
        for height in [95.0, 132, 218, 325] {
            let map = LineMap(
                lesson: l, notes: notes, rests: [], first: 0, count: 1, width: 536, height: height, staff: true,
                labels: true)
            let group = map.groups[.right]!
            precondition(group.count == 6 && group[0].x == group[1].x)
            precondition(group[0].notes.count == 2 && !group[0].value.stem && group[1].value.stem)
            precondition(group[0].stemUp == false && group[1].stemUp == true)
            let frames = BeamLayout.groups(group, map)
            precondition(frames.count == 3 && frames[2]?.flags == 1 && frames[3]?.flags == 1)
            precondition(frames[2]?.hooks == 1..<2 && frames[4]?.hooks == 1..<2 && frames[3]?.hooks.isEmpty == true)
            precondition(frames[2]!.hookLength > 0 && frames[4]!.hookLength < 0)
            precondition(frames[3]?.up == true && frames[3]!.y > 0)
            precondition(map.registerNotes(group[5]).map(\.printedName) == ["F7"])
            precondition(map.ordinate(notes[6]) - map.spacing * 3.04 > 0)
            precondition(map.groups[.left]!.first!.x == group[5].x)
        }
        let numbers = LineMap(
            lesson: l, notes: notes, rests: [], first: 0, count: 1, width: 536, height: 132, staff: false,
            labels: false)
        precondition(numbers.groups[.right]![0].notes.count == 3)
        print("PASS simultaneous unstemmed chords, independent voices, partial beams and extreme register labels")
    }
    static func captions() {
        var hi = StaffNote(beat: 0, key: Target(101, 0, 0.25), hand: .right, voice: 1)
        let lower = StaffNote(beat: 0, key: Target(89, 0, 0.5), hand: .right, voice: 2)
        let upper = hi
        hi.voice = 3
        let keys = [upper, hi, lower]
        precondition(keys.distinctLabels.map(\.printedName) == ["F7", "F6"])
        var lesson = Lesson(title: "registers", caption: "", tempo: 72, targets: [])
        lesson.engraved = keys
        lesson.barCount = 1
        let m = LineMap(
            lesson: lesson, notes: keys, rests: [], first: 0, count: 1, width: 450, height: 140, staff: true,
            labels: true)
        let groups = m.groups[.right]!
        precondition(groups.count == 3 && groups.flatMap(\.notes).count == 3)
        precondition(groups.flatMap(m.registerNotes).map(\.printedName) == ["F6", "F7"])
        for width in [160.0, 330, 530, 720, 920, 1240] {
            for active in 0..<32 {
                let names = (0..<32)
                    .map { i in
                        StaffCaption(
                            x: width * (Double(i) + 0.5) / 32, width: i % 3 == 0 ? 23 : 14,
                            priority: i == active ? 1000 : 10)
                    }
                let bounds = 0.0...width
                let result = StaffCaption.positions(names, within: bounds, reserved: [])
                precondition(result[active] != nil)
                let cells = result.map { i, x in (x - names[i].width * 0.5)...(x + names[i].width * 0.5) }
                    .sorted { $0.lowerBound < $1.lowerBound }
                precondition(cells.first!.lowerBound >= 0 && cells.last!.upperBound <= width)
                for (a, b) in zip(cells, cells.dropFirst()) { precondition(a.upperBound + 1 < b.lowerBound) }
            }
        }
        let places = StaffCaption.positions(
            [.init(x: 50, width: 20, priority: 1000), .init(x: 80, width: 15, priority: 0)],
            within: 0...120, reserved: [39...60])
        precondition(places == [1: 80])
        print("PASS 192 dense caption layouts, simultaneous F6/F7, shared-head labels and reserved symbol space")
    }
    static func main() throws {
        captions()
        try rhythmCases()
        layers()
        try graceOwners()
        try unison()
        try splitPair()
        for name in ["duet.musicxml", "duet-pdf.mxl", "duet-jpg.mxl", "chords.musicxml", "chords-png.mxl"] {
            let file = URL(fileURLWithPath: "tests/Fixtures/" + name)
            let l = try ScoreCodec.readFile(file)
            let fixture = name.hasPrefix("duet") ? "duet" : "chords"
            try compare(l, fixture)
            print("PASS \(name) \(l.parts.count) notes, \(l.bars) bars, checks \(l.checkBars)")
            let exported = MIDIFile.score(l)
            let m = try MIDIFile.read(exported, title: l.title)
            try compare(m, fixture)
            let again = try ScoreCodec.musicXML(ScoreCodec.write(l), title: "export")
            try compare(again, fixture)
            precondition(again.tempo == l.tempo)
            print("PASS MIDI + MusicXML round trip")
        }
        var tied = Lesson(title: "A & B <C>", caption: "", tempo: 95, targets: [])
        tied.meter = 6
        tied.denominator = 8
        tied.barCount = 2
        tied.engraved = [
            StaffNote(beat: 1, key: Target(50, 4, 2), hand: .left),
            StaffNote(beat: 1, key: Target(65, 1, 4), hand: .right),
            StaffNote(beat: 2, key: Target(67, 2, 1), hand: .right),
            StaffNote(beat: 5, key: Target(69, 3, 3), hand: .right),
        ]
        let unwrapped = try ScoreCodec.musicXML(ScoreCodec.write(tied), title: "test")
        precondition(
            unwrapped.title == tied.title && unwrapped.meter == 6 && unwrapped.denominator == 8
                && unwrapped.tempo == 95 && unwrapped.parts.count == 5)
        precondition(unwrapped.playable(.both).count == 4 && unwrapped.playable(.both).last?.length == 3)
        precondition(unwrapped.steps(.both).count == 3)
        print("PASS multi-voice overlap, ties, escaped title, 6/8")
        for bad in [Data(), Data("MThd".utf8), Data([77, 84, 104, 100, 0, 0, 0, 6, 0, 1, 0, 1, 0x81, 1])] {
            do {
                _ = try MIDIFile.read(bad, title: "x")
                fatalError("Invalid MIDI accepted")
            } catch is ScoreFailure {}
        }
        for bad in [
            "", "<!DOCTYPE score [<!ENTITY x 'bad'>]><score-partwise/>", "<score-partwise/>", "<note><pitch></note>",
        ] {
            do {
                _ = try ScoreCodec.musicXML(Data(bad.utf8), title: "x")
                fatalError("Invalid XML accepted")
            } catch is ScoreFailure {}
        }
        print("PASS corrupt, empty and unsupported files")
        let lesson = Lesson.library[4]
        let view = LineMap(
            lesson: lesson, notes: lesson.parts, rests: [], first: 0, count: 2, width: 840, height: 128, staff: true,
            labels: true)
        for i in 0..<8 {
            let beat = Double(i)
            let bass = view.groups[.left]!.first { $0.beat == beat }!
            let upper = view.groups[.right]!.first { $0.beat == beat }!
            precondition(bass.x == upper.x && upper.x < view.x(beat + 0.5))
            precondition(view.nearest(bass.x, view.ordinate(bass.notes[0]))?.pitch == bass.notes[0].pitch)
        }
        precondition(
            view.rests.isEmpty && ValueStyle(quarters: 0.75).dotted && ValueStyle(quarters: 1.0 / 3).written == nil)
        print("PASS hand alignment with 1:2 durations, small-window note selection, dots, triplets")
    }
}
