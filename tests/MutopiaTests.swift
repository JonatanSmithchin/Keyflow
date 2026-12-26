import Foundation

/// All URLs are intercepted by a private session. The only scores in this test
/// are generated from the app's built-in exercise and our own two-bar PDF.
private final class CatalogueFixture: URLProtocol {
    static let table = """
        <table class="table-bordered result-table">
        <tr><td>Étude &amp; <i>Jouer</i> № 2</td><td>by A. Example (1800–1860)</td>
            <td>Op. 7</td><td>&nbsp;</td></tr>
        <tr><td>for Piano</td><td></td><td>Study</td><td></td></tr>
        <tr><td>Edition &lt;A&gt;</td><td><a href="../legal.html#ccasa">Creative Commons Attribution-ShareAlike 4.0</a></td>
            <td><a href="piece-info.cgi?id=37">More Information</a></td><td></td></tr>
        <tr><td><a href="../ftp/study/part.mid">MIDI</a></td>
            <td><a href="/ftp/study/part-let.pdf">Letter</a></td>
            <td><a href="https://www.mutopiaproject.org/ftp/study/part-a4.pdf">A4</a></td></tr></table>
        """
    static let next = #"<a href="make-table.cgi?startat=10&amp;searchingfor=UNRELATED">Next 10</a>"#
    static let empty = #"<div class="alert alert-info" role="alert">Sorry, no matches were found.</div>"#
    static func page(_ contents: String) -> Data {
        Data("<!doctype html><html><head><meta charset='utf-8'></head><body>\(contents)</body></html>".utf8)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = items.first { $0.name == "searchingfor" }?.value
        var status = 200
        var headers = [String: String]()
        let data: Data
        switch url.lastPathComponent {
        case "make-table.cgi":
            switch query {
            case "wait": return
            case "shorter":
                data = Self.page(items.contains { $0.name == "startat" } ? Self.empty : Self.table + Self.next)
            case "empty": data = Self.page(Self.empty)
            case "failure":
                status = 503
                data = Self.page(Self.table)
            case "large":
                headers["Content-Length"] = "2000000"
                data = Self.page(Self.table)
            case "timeout":
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            case "Bach":
                if items.contains(URLQueryItem(name: "startat", value: "10")) {
                    data = Self.page(Self.table.replacingOccurrences(of: "id=37", with: "id=38"))
                } else {
                    data = Self.page(Self.table + Self.next)
                }
            default: data = Self.page("<p>Maintenance</p>")
            }
        case "part.mid": data = MIDIFile.score(Lesson.library[0])
        case "part-a4.pdf": data = ExercisePage(1).pdf
        case "needs-review.pdf": data = ExercisePage(2, missing: true).pdf
        case "broken.mid": data = Data("MThd".utf8)
        case "wait.mid": return
        default: data = Self.page("This is not a score")
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension TestHarness {
    private static func checkMutopiaCatalogue() throws {
        let url = try Mutopia.Query(keywords: "  巴赫   BWV  846 + A&B #1? 中文  ").url(offset: 10)
        let args = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        check(url.host == "www.mutopiaproject.org" && url.path == "/cgibin/make-table.cgi", "official search")
        check(
            args == [
                .init(name: "searchingfor", value: "Bach BWV 846 + A&B #1? 中文"),
                .init(name: "Instrument", value: "Piano"), .init(name: "startat", value: "10"),
            ] && url.absoluteString.contains("%2B"), "composer alias, special characters, filters and next page")
        let all = try Mutopia.Query(keywords: "Mozart", piano: false).url()
        check(!all.absoluteString.contains("Instrument="), "clear instrument filter")
        check((try? Mutopia.Query(keywords: String(repeating: "x", count: 301)).url()) == nil, "bounded query")
        for (input, expected) in [
            ("巴赫BWV846", "Bach BWV 846"), ("莫扎特Ｋ５４５", "Mozart K 545"),
            ("K.545", "K 545"), ("WoO59", "WoO 59"), ("肖邦夜曲", "Chopin Nocturne"),
            ("贝多芬月光奏鸣曲", "Beethoven Moonlight"), ("致爱丽丝", "WoO 59"),
            ("巴赫 BWV Anh. 117a", "Bach BWV Anh. 117a"), ("Book2 + C#", "Book2 + C#"),
        ] {
            check(Mutopia.Query(keywords: input).term == expected, "search expansion \(input)")
        }
        let blocked = [
            "http://www.mutopiaproject.org/ftp/a.mid", "https://example.org/ftp/a.mid",
            "https://www.mutopiaproject.org@example.org/ftp/a.mid", "https://user@www.mutopiaproject.org/ftp/a.mid",
            "https://www.mutopiaproject.org:8443/ftp/a.mid", "https://www.mutopiaproject.org/a.mid",
            "https://www.mutopiaproject.org/ftp/%2E%2E/a.mid", "https://www.mutopiaproject.org/ftp/a.mid?go=x",
            "file:///ftp/test.mid", "https://www.mutopiaproject.org/ftp/a.mid.zip",
        ]
        for link in blocked { check(!Mutopia.Format.midi.accepts(URL(string: link)!), "reject \(link)") }
        let t = CatalogueFixture.table
        let unsafe = t.replacingOccurrences(of: "../ftp/study/part.mid", with: "https://example.org/ftp/file.mid")
            .replacingOccurrences(of: "id=37", with: "id=39")
            .replacingOccurrences(of: "-a4.pdf", with: "-a4-pdfs.zip")
        let page = try Mutopia.parse(CatalogueFixture.page(t + t + unsafe + CatalogueFixture.next))
        check(page.pieces.map(\.id) == [37, 39] && page.next == 10, "one row per id, pagination")
        let row = page.pieces[0]
        check(
            row.credit.title == "Étude & Jouer № 2" && row.credit.composer == "A. Example",
            "UTF-8, entities, inline markup")
        check(row.credit.edition == "Edition <A>" && row.credit.instruments == "Piano", "source and instruments")
        check(row.credit.license == "Creative Commons Attribution-ShareAlike 4.0", "per-piece licence")
        check(
            row.pdf?.lastPathComponent == "part-a4.pdf" && row.midi?.path == "/ftp/study/part.mid",
            "A4 and relative links")
        check(
            page.pieces[1].midi == nil && page.pieces[1].pdf?.lastPathComponent == "part-let.pdf",
            "safe fallback to Letter")
        let archiveOnly = unsafe.replacingOccurrences(of: "-let.pdf", with: "-let.zip")
        let unsupported = try Mutopia.parse(CatalogueFixture.page(archiveOnly))
        check(unsupported.pieces.first?.pdf == nil && unsupported.pieces.first?.id == 39, "keep details for archives")
        let malicious = t.replacingOccurrences(
            of: "piece-info.cgi", with: "https://example.org/cgibin/piece-info.cgi")
        for invalid in ["", malicious, "<html>Maintenance</html>", "<!ENTITY bad SYSTEM 'file:///x'>" + t] {
            check(
                (try? Mutopia.parse(CatalogueFixture.page(invalid))) == nil, "invalid results are not empty searches")
        }
    }

    @MainActor private static func checkOnlineReview(_ m: Studio, local: Lesson, credit: MutopiaCredit) throws
        -> Lesson
    {
        let flow = m.intake
        guard flow.phase == .edit, let file = flow.source, flow.draft.checkBars == [1] else {
            throw ScoreFailure("Expected a downloaded PDF with one missing note")
        }
        let id = flow.draft.id
        let reason = flow.reviewReason(1)
        flow.draft.title = "Proofread PDF"
        flow.draft.tempo = 83
        let order = try PlayOrder(text: "1-2,1-2", bars: flow.draft.bars)
        try flow.setOrder(order)
        flow.confirmBar()
        m.panel = nil
        m.open(.lessons)
        flow.requestEdit(local, m)
        check(
            flow.replacement?.lesson.id == local.id && m.panel == .importing && !flow.existing,
            "editing a local score first asks about the retained online draft")
        flow.replacement = nil  // “继续当前草稿”
        check(
            flow.draft.id == id && flow.draft.title == "Proofread PDF" && flow.source == file
                && flow.onlineSource == credit && FileManager.default.fileExists(atPath: file.path)
                && flow.draft.tempo == 83 && flow.draft.playOrder == order
                && flow.draft.confirmedReviews == [1: reason],
            "cancelling replacement keeps the file, attribution, playback settings and review history")
        flow.undo()
        check(flow.draft.checkBars == [1] && flow.reviewReason(1) == reason, "confirmation remains undoable")
        flow.confirmBar()
        flow.save(m)
        let saved = m.lesson
        check(
            saved.id == id && saved.confirmedReviews == [1: reason] && saved.mutopia == credit
                && saved.playOrder == order && saved.tempo == 83
                && !FileManager.default.fileExists(atPath: file.path)
                && m.imported.contains(where: { $0.id == local.id && $0.mutopia == nil }),
            "saving the reviewed PDF releases only its temporary copy")
        return saved
    }

    @MainActor static func checkMutopia(_ root: URL) async throws {
        try checkMutopiaCatalogue()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogueFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let m = Studio()
        m.audio.disabled = true
        m.startSession(dataAt: root, hardware: false)
        let flow = ImportModel(client: .init(session: session))
        m.intake = flow
        m.panel = .importing
        flow.browseMutopia()
        let browser = flow.catalogue
        let fm = FileManager.default
        func finish() async throws {
            for _ in 0..<500 where browser.activity != nil || flow.phase == .reading {
                try await Task.sleep(for: .milliseconds(10))
            }
            check(browser.activity == nil && flow.phase != .reading, "Mutopia request finished")
        }

        for term in ["timeout", "failure", "large", "unexpected"] {
            browser.query.keywords = term
            browser.search()
            try await finish()
            check(!browser.problem.isEmpty && browser.pages.isEmpty, "recognize \(term)")
        }
        browser.query.keywords = "empty"
        browser.search()
        try await finish()
        check(browser.pages.last?.pieces.isEmpty == true && browser.problem.isEmpty, "zero matches")
        browser.query.keywords = "shorter"
        browser.search()
        try await finish()
        browser.search(next: true)
        try await finish()
        check(
            browser.pages.count == 1 && browser.pages.last?.next == nil && browser.pages.last?.pieces.count == 1,
            "a disappearing next page keeps the last nonempty results")
        browser.query.keywords = "wait"
        browser.search()
        try await Task.sleep(for: .milliseconds(20))
        check(browser.activity != nil, "cancellable search")
        browser.query.keywords = "巴赫"
        check(browser.pages.isEmpty && browser.activity == nil, "criteria change cancels request")
        browser.search()
        try await finish()
        guard let piece = browser.pages.last?.pieces.first else { throw ScoreFailure(browser.problem) }
        browser.search(next: true)
        try await finish()
        check(
            browser.pages.last?.pieces.first?.id == 38 && browser.pages.last?.next == nil,
            "retains search on next page")
        browser.previous()
        check(browser.pages.count == 1 && browser.pages.last?.pieces.first?.id == 37, "back from cache")
        func other(_ name: String) -> Mutopia.Piece {
            .init(credit: piece.credit, midi: Mutopia.site.appendingPathComponent("ftp/\(name).mid"), pdf: nil)
        }
        flow.importMutopia(other("wait"), .midi, m)
        try await Task.sleep(for: .milliseconds(20))
        check(browser.activity != nil, "active transfer")
        m.panel = nil
        check(browser.activity == nil && flow.source == nil, "closing panel cancels transfer")
        flow.importMutopia(other("wait"), .midi, m)
        check(browser.activity == nil, "closed panel cannot restart a download")
        m.panel = .importing
        flow.importMutopia(other("wait"), .midi, m)
        let local = URL(fileURLWithPath: "tests/Fixtures/duet.musicxml")
        flow.load(local, m)
        try await finish()
        check(
            flow.phase == .edit && flow.source == local && flow.draft.mutopia == nil && browser.problem.isEmpty,
            "a local file supersedes an in-flight download")
        func checkProtectedReview(_ url: URL) {
            let draft = flow.draft
            m.panel = .lessons
            check(!flow.canBrowseMutopia, "no catalogue shortcut over proofreading")
            m.panel = .importing
            flow.browseMutopia()
            flow.importMutopia(piece, .pdf, m)
            check(
                flow.phase == .edit && flow.source == url && flow.draft.id == draft.id
                    && flow.draft.title == draft.title && flow.draft.mutopia == draft.mutopia
                    && browser.activity == nil && fm.fileExists(atPath: url.path),
                "returning to an unsaved review cannot replace it with an online score")
        }
        flow.draft.title = "Pending local changes"
        checkProtectedReview(local)
        flow.clear(m)
        flow.browseMutopia()
        for file in ["html", "broken"] {
            flow.importMutopia(other(file), .midi, m)
            try await finish()
            check(
                flow.phase == .mutopia && !browser.problem.isEmpty && flow.source == nil
                    && m.imported.isEmpty && browser.pages.count == 1, "failed file returns to results")
        }
        flow.importMutopia(piece, .midi, m)
        try await finish()
        check(flow.phase == .edit && flow.draft.sane && m.imported.isEmpty, "MIDI enters unsaved review")
        check(flow.draft.title == piece.credit.name && flow.draft.mutopia == piece.credit, "attributed draft")
        let midi = flow.source!
        flow.draft.title = " "
        flow.save(m)
        check(
            flow.phase == .edit && !flow.warning.isEmpty && m.imported.isEmpty && flow.onlineSource == piece.credit
                && fm.fileExists(atPath: midi.path), "failed save keeps the staged download and attribution")
        flow.draft.title = "My study"
        m.panel = nil
        check(fm.fileExists(atPath: midi.path) && flow.phase == .edit, "keep unsaved review on close")
        checkProtectedReview(midi)
        flow.draft.tempo = 93
        flow.save(m)
        let saved = m.lesson
        check(
            m.imported.count == 1 && saved.title == "My study" && saved.mutopia == piece.credit, "renaming and saving"
        )
        check(!fm.fileExists(atPath: midi.deletingLastPathComponent().path), "release staged MIDI")
        let copy = m.sourceURL(saved)!
        check(try Data(contentsOf: copy) == MIDIFile.score(Lesson.library[0]), "copy original before cleanup")
        let xml = ScoreCodec.write(saved)
        let exported = MIDIFile.score(saved)
        let doc = try XMLDocument(data: xml, options: .nodeLoadExternalEntitiesNever)
        let identification = try doc.nodes(forXPath: "/score-partwise/identification")
        let metadata = identification.first as? XMLElement
        check(
            identification.count == 1
                && metadata?.elements(forName: "creator").first?.stringValue == piece.credit.composer
                && metadata?.elements(forName: "rights").first?.stringValue == piece.credit.license
                && metadata?.elements(forName: "source").first?.stringValue == piece.credit.attribution,
            "one MusicXML identification retains composer, licence and origin")
        let reopened = try ScoreCodec.musicXML(xml, title: "xml")
        check(
            saved.tempo == 93 && reopened.tempo == 93 && reopened.tempoQuarter == saved.tempoQuarter,
            "credited export preserves both practice speed and source tempo")
        check(
            String(decoding: xml, as: UTF8.self).contains("Edition &lt;A&gt;")
                && exported.range(of: Data(piece.credit.attribution.utf8)) != nil, "XML and MIDI credit")
        check(try reopened.sane && MIDIFile.read(exported, title: "midi").sane, "playable exports")

        m.panel = .importing
        flow.browseMutopia()
        flow.importMutopia(piece, .pdf, m)
        try await finish()
        check(flow.phase == .source && flow.isPDF && flow.pages == 1 && flow.thumb != nil, "PDF page picker")
        let pdf = flow.source!
        flow.browseMutopia()
        flow.importMutopia(piece, .midi, m)
        check(
            flow.phase == .source && flow.source == pdf && browser.activity == nil,
            "a stale result cannot take over the PDF page picker")
        flow.read()
        flow.browseMutopia()
        flow.importMutopia(piece, .midi, m)
        check(flow.phase == .reading && browser.activity == nil, "preserve pending PDF recognition")
        try await finish()
        check(flow.phase == .edit && flow.draft.sane && flow.draft.mutopia == piece.credit, "PDF recognition")
        flow.save(m)
        let savedPDF = m.lesson
        let original = m.sourceURL(savedPDF)!
        check(
            m.imported.count == 2 && savedPDF.id != saved.id && savedPDF.mutopia == piece.credit
                && !fm.fileExists(atPath: pdf.path) && fm.fileExists(atPath: original.path), "separate edition")
        m.panel = .importing
        flow.rescan(savedPDF, m)
        try await finish()
        check(
            flow.phase == .edit && flow.source == original && flow.draft.id != savedPDF.id
                && flow.draft.mutopia == piece.credit && flow.onlineSource == nil, "offline rescan retains credits")
        flow.keepSource = false
        flow.save(m)
        check(
            m.imported.count == 3 && !fm.fileExists(atPath: m.sourceURL(m.lesson)!.path)
                && fm.fileExists(atPath: original.path)
                && fm.fileExists(atPath: copy.path), "opt-out and independent cleanup")
        m.panel = .importing
        flow.browseMutopia()
        flow.importMutopia(piece, .pdf, m)
        try await finish()
        let unused = flow.source!
        flow.load(local, m)
        try await finish()
        check(
            flow.phase == .edit && flow.draft.mutopia == nil && !fm.fileExists(atPath: unused.path),
            "local import resets remote metadata")
        flow.save(m)
        let localScore = m.lesson
        check(localScore.mutopia == nil && m.imported.count == 4, "keep a separate local score")
        m.panel = .importing
        flow.browseMutopia()
        let incomplete = Mutopia.Piece(
            credit: piece.credit, midi: nil, pdf: Mutopia.site.appendingPathComponent("ftp/needs-review.pdf"))
        flow.importMutopia(incomplete, .pdf, m)
        try await finish()
        flow.read()
        try await finish()
        let reviewed = try checkOnlineReview(m, local: localScore, credit: piece.credit)

        m.panel = .importing
        flow.browseMutopia()
        flow.importMutopia(piece, .pdf, m)
        try await finish()
        let discarded = flow.source!
        m.panel = nil
        flow.requestEdit(localScore, m)
        guard let target = flow.replacement else { throw ScoreFailure("Missing PDF replacement confirmation") }
        flow.openEditor(target, m)
        check(
            flow.existing && flow.draft.id == localScore.id && flow.onlineSource == nil && flow.draft.mutopia == nil
                && !fm.fileExists(atPath: discarded.path) && fm.fileExists(atPath: original.path),
            "explicit replacement drops only the uncommitted PDF")
        flow.clear(m)
        flow.browseMutopia()
        flow.importMutopia(piece, .pdf, m)
        try await finish()
        let onQuit = flow.source!
        m.shutdown()
        check(!fm.fileExists(atPath: onQuit.path), "remove temporary PDF at shutdown")
        let again = Studio()
        again.audio.disabled = true
        again.startSession(dataAt: root, hardware: false)
        check(
            again.imported.count == 5 && again.imported.filter { $0.mutopia == piece.credit }.count == 4,
            "reopen without network")
        let retained = again.imported.first { $0.id == reviewed.id }
        check(
            retained?.confirmedReviews == reviewed.confirmedReviews && retained?.mutopia == piece.credit
                && retained?.tempo == 83 && retained?.playOrder == reviewed.playOrder
                && FileManager.default.fileExists(atPath: again.sourceURL(reviewed)!.path),
            "offline reopen retains the reviewed PDF, credit and settings")
        again.navigate(.score)
        again.choose(again.library.firstIndex { $0.id == reviewed.id }!)
        again.changeHands(.left)
        again.selectRange(1)
        again.intake.requestEdit(again.lesson, again, at: 1)
        check(
            again.intake.existing && again.intake.selected?.hand == .left
                && again.intake.draft.mutopia == piece.credit && again.intake.onlineSource == nil,
            "in-place proofreading of the retained PDF follows the practice hand without downloading")
        again.intake.draft.title = "Left-hand study"
        again.intake.save(again)
        check(
            again.lesson.title == "Left-hand study" && again.lesson.id == reviewed.id && again.imported.count == 5
                && again.hands == .left && again.loopBar == 1 && again.lesson.mutopia == piece.credit
                && again.lesson.confirmedReviews == reviewed.confirmedReviews,
            "in-place save keeps attribution, confirmation history and the selected range")
        again.shutdown()
        print(
            "PASS Mutopia search, pagination, cancellation, MIDI and PDF review, draft replacement, credits and cleanup"
        )
    }
}
