import Foundation

extension CodecTests {
    static func rhythmCases() throws {
        let tone = "<pitch><step>D</step><octave>4</octave></pitch>"
        func attack(
            _ count: Int, _ actual: Int, _ normal: Int, _ ticks: Int,
            notation: Int? = nil, beam: Int? = nil, rest: Int? = nil, explicit: Bool = true,
            type: String = "eighth", voice: Int = 1, staff: Int = 1
        ) -> String {
            var content = ""
            for i in 0..<count {
                let item = i == rest ? "<rest/>" : tone
                let timing =
                    actual > 0
                    ? "<time-modification><actual-notes>\(actual)</actual-notes><normal-notes>\(normal)</normal-notes></time-modification>"
                    : ""
                let step = beam ?? count
                let role = i % step == 0 ? "begin" : i % step == step - 1 ? "end" : "continue"
                var mark = ""
                if actual > 0 && explicit {
                    if i == 0 {
                        let shown = notation ?? actual
                        mark =
                            "<notations><tuplet type=\"start\" number=\"1\" bracket=\"yes\" placement=\"below\"><tuplet-actual><tuplet-number>\(shown)</tuplet-number></tuplet-actual><tuplet-normal><tuplet-number>\(normal*shown/actual)</tuplet-number></tuplet-normal></tuplet></notations>"
                    } else if i == count - 1 {
                        mark = "<notations><tuplet type=\"stop\" number=\"1\"/></notations>"
                    }
                }
                let duration = ticks > 0 ? "<duration>\(ticks)</duration>" : ""
                let stem = i == rest ? "" : "<stem>down</stem>"
                let beams = step < 2 ? "" : "<beam number=\"1\">\(role)</beam>"
                content +=
                    "<note>\(item)\(duration)<voice>\(voice)</voice><type>\(type)</type>\(timing)\(stem)<staff>\(staff)</staff>\(beams)\(mark)</note>"
            }
            return content
        }
        func read(_ body: String, _ meter: Int = 2, _ unit: Int = 4) throws -> Lesson {
            let xml = """
                <score-partwise><part id="P"><measure number="1"><attributes><divisions>60</divisions>
                <key><fifths>4</fifths></key><time><beats>\(meter)</beats><beat-type>\(unit)</beat-type></time>
                <staves>2</staves></attributes>\(body)</measure></part></score-partwise>
                """
            return try ScoreCodec.musicXML(Data(xml.utf8), title: "Test")
        }
        let simple = try read(
            attack(1, 0, 0, 60, type: "quarter") + attack(1, 0, 0, 30) + attack(2, 0, 0, 15, type: "16th"))
        precondition(simple.parts.compactMap { $0.rhythm?.unit } == [.quarter, .eighth, .sixteenth, .sixteenth])
        precondition(simple.parts.allSatisfy { $0.rhythm?.groups.isEmpty == true })
        let six = try read(attack(6, 6, 4, 20, beam: 3))
        let three = try read(attack(3, 3, 2, 20) + attack(3, 3, 2, 20))
        let reduced = try read(attack(6, 3, 2, 20, notation: 6))
        let five = try read(attack(5, 5, 4, 24))
        let noDuration = try read(attack(5, 5, 4, 0))
        let implicit = try read(attack(6, 6, 4, 20, explicit: false))
        let unknown = try read(attack(6, 0, 0, 20, beam: 3))
        precondition(six.parts.map(\.beat) == three.parts.map(\.beat))
        precondition(six.parts.map(\.length) == three.parts.map(\.length))
        precondition(five.parts.map(\.beat) == noDuration.parts.map(\.beat))
        precondition(unknown.parts.allSatisfy { $0.rhythm?.groups.isEmpty == true })
        precondition(!String(decoding: ScoreCodec.write(unknown), as: UTF8.self).contains("actual-notes"))
        func check(_ l: Lesson, actual: Int, count: Int, denominator: Int = 4) throws {
            let exported = ScoreCodec.write(l)
            let copy = try ScoreCodec.musicXML(exported, title: "Round")
            let json = try JSONDecoder().decode(Lesson.self, from: JSONEncoder().encode(l))
            for score in [l, copy, json] {
                let events = score.parts.filter { $0.hand == .right }
                let groups = events.compactMap { $0.rhythm?.groups.first }
                precondition(groups.count == events.count && Set(groups.map(\.id)).count == count)
                precondition(groups.filter(\.start).count == count && groups.filter(\.stop).count == count)
                precondition(
                    groups.allSatisfy { $0.ratio.actual == actual && $0.ratio.normal == (actual == 3 ? 2 : 4) })
                precondition(events.allSatisfy { $0.rhythm?.unit == .eighth && $0.rhythm?.stemUp == false })
                precondition(
                    events.first?.rhythm?.beams.first?.kind == .begin && events.last?.rhythm?.beam(1) == .end)
                precondition(
                    events.allSatisfy {
                        score.position(of: $0).elapsed == QuarterSpan(actual == 5 ? 2 : 1, actual == 5 ? 5 : 3)
                    })
                precondition(events.allSatisfy { score.position(of: $0).denominator == denominator })
                precondition(
                    score.parts.map(\.beat) == l.parts.map(\.beat)
                        && score.parts.map(\.length) == l.parts.map(\.length))
            }
        }
        try check(six, actual: 6, count: 1)
        try check(three, actual: 3, count: 2)
        try check(five, actual: 5, count: 1)
        try check(implicit, actual: 6, count: 1)
        try check(reduced, actual: 6, count: 1)
        let silence = try read(attack(6, 6, 4, 20, rest: 2))
        try check(silence, actual: 6, count: 1)
        let back = try ScoreCodec.musicXML(ScoreCodec.write(silence), title: "Rest")
        precondition(
            back.restMarks.contains {
                $0.rhythm?.groups.first?.id == back.parts[0].rhythm?.groups.first?.id && $0.hand == .right
            })
        precondition(
            six.parts[0].rhythm?.groups.first?.bracket == true && six.parts[0].rhythm?.groups.first?.above == false)
        func layout(_ score: Lesson) -> ([TupletLayout], [Int: BeamLayout]) {
            let line = LineMap(
                lesson: score, notes: score.parts, rests: score.restMarks, first: 0, count: 1, width: 760,
                height: 212, staff: true, labels: false)
            let beams = BeamLayout.groups(line.groups[.right]!, line)
            return (TupletLayout.groups(line, hand: .right, beams: beams), beams)
        }
        let (span, beams) = layout(six)
        precondition(span.map(\.label) == ["6"] && span[0].bracket && !span[0].above)
        precondition(beams.count == 6 && beams[2]?.next == nil && beams[5]?.next == nil)
        precondition(layout(three).0.map(\.label) == ["3", "3"])
        precondition(layout(five).0.map(\.label) == ["5"] && layout(five).1.count == 5)
        precondition(layout(silence).0.map(\.label) == ["6"])
        precondition(layout(unknown).0.isEmpty)
        let fullSix = try read(attack(6, 6, 4, 20) + "<forward><duration>60</duration></forward>", 6, 8)
        try check(fullSix, actual: 6, count: 1, denominator: 8)
        let parallel = try read(
            attack(6, 6, 4, 20) + "<backup><duration>120</duration></backup>"
                + attack(3, 3, 2, 20, voice: 5, staff: 2) + attack(3, 3, 2, 20, voice: 5, staff: 2))
        try check(parallel, actual: 6, count: 1)
        let left = parallel.parts.filter { $0.hand == .left }
        precondition(
            Set(left.compactMap { $0.rhythm?.groups.first?.id }).count == 2 && left.allSatisfy { $0.voice == 5 })
        let body = attack(6, 6, 4, 20)
        let cut = body.components(separatedBy: "</note>")
        let cross =
            cut.prefix(3).joined(separator: "</note>") + "</note></measure><measure number=\"2\">"
            + cut.dropFirst(3).joined(separator: "</note>")
        let crossed = try read(cross, 1, 4)
        precondition(crossed.bars == 2 && crossed.parts[3].beat == 1)
        try check(crossed, actual: 6, count: 1)
        print(
            "PASS ordinary values, 3:2 vs 6:4, 5:4, explicit/reduced/unstated ratios, rests, beams, nested identities, two hands, 6/8 and across barlines"
        )
    }
}
