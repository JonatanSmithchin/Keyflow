import Foundation
import PDFKit

@main struct ScanTests {
    static func main() async {
        do { try await run() } catch {
            print("FAIL: " + error.localizedDescription)
            exit(1)
        }
    }
    static func run() async throws {
        let helper = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".build/键间.app")
            .appendingPathComponent(Recognition.helperPath)
        let f = URL(fileURLWithPath: "tests/Fixtures")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw ScoreFailure("Please build with the recognition helper before running the test.")
        }
        func load(_ name: String, _ options: ScanOptions = ScanOptions(), _ url: URL? = nil) async throws -> Lesson {
            let before = Date()
            let l = try await Recognition.read(url ?? f.appendingPathComponent(name), options: options, using: helper)
            { p in print(p.phase) }
            print(
                "\(name): \(l.parts.count) notes, \(l.bars) bars. \(l.warnings). \(Int(-before.timeIntervalSinceNow))s"
            )
            return l
        }
        func verify(_ l: Lesson, _ name: String, repeatTimes: Int = 1) throws {
            let ref = try JSONDecoder()
                .decode([[Double]].self, from: Data(contentsOf: f.appendingPathComponent(name + ".json")))
            var reference = [[Double]]()
            for i in 0..<repeatTimes { reference += ref.map { [$0[0] + Double(i * 64), $0[1], $0[2], $0[3]] } }
            let found = l.parts.map { [$0.beat, Double($0.pitch), $0.length, $0.hand == .right ? 1.0 : 2.0] }
            print(
                "Exact notes: \(Set(found).intersection(reference).count) / \(reference.count), extra \(Set(found).subtracting(reference).count)"
            )
            let matched = l.parts.filter { $0.anchor != nil }
            if l.systems != nil {
                precondition(matched.count == l.parts.count, "generated scan head alignment")
                print(
                    "Matched \(matched.count) / \(l.parts.count) head locations, \(l.restMarks.compactMap(\.anchor).count) rests"
                )
                for n in matched {
                    let a = n.anchor!
                    let event = l.sourceEvent(page: a.page, x: a.x, y: a.y)
                    precondition(
                        event == .note(n) || l.sourceEvent(page: a.page, x: a.x, y: a.y, after: event) == .note(n))
                }
            }
            if reference != found {
                print(
                    "missing \(Set(reference).subtracting(found).prefix(4)) extra \(Set(found).subtracting(reference).prefix(4))"
                )
                exit(2)
            }
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("KeyflowFixture-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let both = dir.appendingPathComponent("双手 多页.pdf")
        let doc = PDFDocument()
        for i in 0..<2 { doc.insert(PDFDocument(url: f.appendingPathComponent("duet.pdf"))!.page(at: 0)!, at: i) }
        precondition(doc.write(to: both))
        let requested = CommandLine.arguments.dropFirst(2)
        if requested.isEmpty || requested.contains("clean") {
            for name in ["duet.pdf", "duet.jpg", "chords.png"] {
                try verify(try await load(name), name.hasPrefix("duet") ? "duet" : "chords")
            }
        }
        if requested.isEmpty || requested.contains("multi") {
            try verify(try await load("multiple", ScanOptions(first: 1, last: 2), both), "duet", repeatTimes: 2)
            try verify(try await load("subset", ScanOptions(first: 2, last: 2), both), "duet")
        }
        if requested.isEmpty || requested.contains("cancel") {
            let cancel = Task { try await Recognition.read(both, options: ScanOptions(), using: helper) }
            try await Task.sleep(nanoseconds: 440_000_000)
            cancel.cancel()
            do {
                _ = try await cancel.value
                fatalError("cancellation failed")
            } catch is CancellationError { print("PASS cancellation") }
        }
        for test in requested where test.hasSuffix(".jpg") {
            let l = try await load("photo", ScanOptions(enhance: true, deskew: true), URL(fileURLWithPath: test))
            try verify(l, "duet")
        }
        print("PASS recognition integration")
    }
}
