import Combine
import Foundation

/// Mutopia's public search form returns one HTML table per piece. Keep its
/// format and URLs at this boundary. Never open the page in an embedded browser.
enum Mutopia {
    static let site = URL(string: "https://www.mutopiaproject.org/")!
    private static let listing = site.appendingPathComponent("cgibin/make-table.cgi")
    private static let aliases = [
        "巴赫": "Bach", "贝多芬": "Beethoven", "莫扎特": "Mozart", "肖邦": "Chopin", "舒伯特": "Schubert",
        "舒曼": "Schumann", "李斯特": "Liszt", "德彪西": "Debussy", "车尔尼": "Czerny", "哈农": "Hanon",
        "海顿": "Haydn", "勃拉姆斯": "Brahms", "亨德尔": "Handel", "门德尔松": "Mendelssohn",
        "致爱丽丝": "WoO 59", "献给爱丽丝": "WoO 59", "月光奏鸣曲": "Moonlight", "夜曲": "Nocturne",
        "波兰舞曲": "Polonaise", "练习曲": "Etude", "小步舞曲": "Minuet",
    ]

    struct Query: Equatable, Sendable {
        var keywords = ""
        var piano = true

        // Mutopia matches "BWV 846" and "K 545" but misses the compact forms.
        // Leave other tokens (e.g. Book2) and punctuation in the title alone.
        var term: String {
            var text = keywords.folding(options: .widthInsensitive, locale: nil)
            for (alias, english) in aliases where text.contains(alias) {
                text = text.replacingOccurrences(of: alias, with: " \(english) ")
            }
            text = text.replacingOccurrences(
                of: #"(?i)\b(BWV|K|WoO|Op)\.?(?=\d)"#, with: "$1 ", options: .regularExpression)
            return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        func url(offset: Int = 0) throws -> URL {
            guard keywords.utf8.count <= 300 else { throw ScoreFailure("关键词太长，请缩短曲名或使用作品号。") }
            var items = [URLQueryItem(name: "searchingfor", value: term)]
            if piano { items.append(.init(name: "Instrument", value: "Piano")) }
            if offset > 0 { items.append(.init(name: "startat", value: String(offset))) }
            var parts = URLComponents(url: listing, resolvingAgainstBaseURL: false)!
            parts.queryItems = items
            // CGI form decoding treats a literal + as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            guard let url = parts.url else { throw ScoreFailure("无法搜索这些关键词，请换个写法。") }
            return url
        }
    }

    enum Format: String, Sendable {
        case midi = "MIDI"
        case pdf = "PDF"

        func accepts(_ url: URL) -> Bool {
            guard isOfficial(url), url.query == nil, url.fragment == nil, url.path.hasPrefix("/ftp/"),
                !url.path.contains("\\"), !url.path.contains("%"), !url.pathComponents.contains(".."),
                !url.pathComponents.contains("."), url.path.rangeOfCharacter(from: .controlCharacters) == nil
            else { return false }
            let ext = url.pathExtension.lowercased()
            return self == .midi ? ["mid", "midi"].contains(ext) : ext == "pdf"
        }
    }

    struct Piece: Identifiable, Sendable {
        let credit: MutopiaCredit
        let midi: URL?
        let pdf: URL?
        var id: Int { credit.id }
        func url(_ format: Format) -> URL? { format == .midi ? midi : pdf }
    }

    struct Page: Sendable {
        let pieces: [Piece]
        let next: Int?
    }

    private static func isOfficial(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == site.host && url.user == nil && url.password == nil && url.port == nil
    }

    private static func number(_ link: String, path: String, key: String) -> Int? {
        guard let url = URL(string: link, relativeTo: listing)?.absoluteURL, isOfficial(url), url.path == path,
            let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == key })?
                .value,
            let id = Int(value), id > 0
        else { return nil }
        return id
    }

    static func parse(_ data: Data, offset: Int = 0) throws -> Page {
        let failure = ScoreFailure("无法读取 Mutopia 的搜索结果。请稍后重试，或在官网查看曲谱。")
        // The site's HTML5 <meta charset> alone is not recognized by the
        // system HTML reader on some macOS versions. Mark the UTF-8 stream.
        let bom = Data([0xef, 0xbb, 0xbf])
        guard data.count <= 1024 * 1024, let html = String(data: data, encoding: .utf8),
            !html.localizedCaseInsensitiveContains("<!ENTITY"),
            let document = try? XMLDocument(
                data: data.starts(with: bom) ? data : bom + data,
                options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
        else { throw failure }
        let tables = try document.nodes(
            forXPath: "//table[contains(concat(' ',normalize-space(@class),' '),' result-table ')]")
        var pieces = [Piece]()
        var seen = Set<Int>()
        for table in tables {
            let cells = try table.nodes(forXPath: ".//tr/td")
                .map { node in
                    String(
                        (node.stringValue ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                            .prefix(500))
                }
            let links = try table.nodes(forXPath: ".//a/@href").compactMap(\.stringValue)
            guard cells.count >= 11, !cells[0].isEmpty,
                let id = links.compactMap({ number($0, path: "/cgibin/piece-info.cgi", key: "id") }).first,
                seen.insert(id).inserted
            else { continue }
            let credit = MutopiaCredit(
                id: id, title: cells[0],
                composer: cells[1]
                    .replacingOccurrences(of: #"^by |\s+\([^()]*\d[^()]*\)$"#, with: "", options: .regularExpression),
                opus: cells[2], instruments: cells[4].replacingOccurrences(of: "for ", with: "", options: .anchored),
                edition: cells[8] == "Unknown" ? "" : cells[8], license: cells[9])
            let urls = links.compactMap { URL(string: $0, relativeTo: listing)?.absoluteURL }
            let pdfs = urls.filter(Format.pdf.accepts)
            pieces.append(
                Piece(
                    credit: credit, midi: urls.first(where: Format.midi.accepts),
                    pdf: pdfs.first { $0.lastPathComponent.lowercased().hasSuffix("-a4.pdf") } ?? pdfs.first))
        }
        if pieces.isEmpty {
            let alerts = try document.nodes(forXPath: "//*[@role='alert']")
            guard tables.isEmpty,
                alerts.contains(where: { $0.stringValue?.localizedCaseInsensitiveContains("no matches") == true })
            else { throw failure }
        }
        // Rebuild the next request with the user's original form values. Do
        // not follow an arbitrary link or lose punctuation in the search text.
        let next = try document.nodes(forXPath: "//a[contains(@href,'startat=')]/@href")
            .compactMap { number($0.stringValue ?? "", path: listing.path, key: "startat") }
            .filter { $0 > offset }.min()
        return Page(pieces: pieces, next: next)
    }
}

/// The catalogue does not require a login, cookies, persistent cache or redirects.
struct MutopiaClient: Sendable {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config)
    }()
    private let session: URLSession
    init(session: URLSession = MutopiaClient.sharedSession) { self.session = session }

    private func get(_ url: URL, limit: Int) async throws -> Data {
        let tooLarge = ScoreFailure("Mutopia 返回的文件过大，请在官网查看这份乐谱。")
        do {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(from: url, delegate: NoRedirect())
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, http.url == url, http.statusCode == 200 else {
                throw ScoreFailure("Mutopia 暂时无法提供该内容。请稍后重试，或打开官网查看。")
            }
            guard response.expectedContentLength <= limit else { throw tooLarge }
            var body = Data()
            if response.expectedContentLength > 0 { body.reserveCapacity(Int(response.expectedContentLength)) }
            for try await byte in bytes {
                guard body.count < limit else { throw tooLarge }
                if body.count.isMultiple(of: 16_384) { try Task.checkCancellation() }
                body.append(byte)
            }
            try Task.checkCancellation()
            return body
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            if error.code == .timedOut { throw ScoreFailure("连接 Mutopia 超时，请稍后重试。") }
            throw ScoreFailure("无法连接 Mutopia，请检查网络后重试。")
        }
    }

    func search(_ query: Mutopia.Query, offset: Int = 0) async throws -> Mutopia.Page {
        let data = try await get(query.url(offset: offset), limit: 1024 * 1024)
        return try Mutopia.parse(data, offset: offset)
    }

    func download(_ piece: Mutopia.Piece, format: Mutopia.Format) async throws -> MutopiaFile {
        guard let url = piece.url(format), format.accepts(url) else {
            throw ScoreFailure("此曲没有可直接导入的 \(format.rawValue)，请在官网查看其他版本。")
        }
        let data = try await get(url, limit: ScoreCodec.limit)
        guard data.starts(with: (format == .midi ? "MThd" : "%PDF-").utf8) else {
            throw ScoreFailure("下载内容不是有效的 \(format.rawValue)，请重试或选择其他格式。")
        }
        return try MutopiaFile(data, credit: piece.credit, format: format)
    }
}

/// Own exactly one generated file, never a user-selected URL. The owner stays
/// alive while proofreading, even when the panel is temporarily closed.
final class MutopiaFile: Sendable {
    let url: URL
    let credit: MutopiaCredit

    init(_ data: Data, credit: MutopiaCredit, format: Mutopia.Format) throws {
        self.credit = credit
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Keyflow-\(UUID().uuidString)")
        url = dir.appendingPathComponent("Mutopia-\(credit.id)")
            .appendingPathExtension(format == .pdf ? "pdf" : "mid")
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw ScoreFailure("无法暂存曲谱，请检查本机剩余空间。")
        }
    }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

/// Search history lives only in the current app session. Editing a criterion
/// invalidates both its pages and any in-flight response.
@MainActor final class MutopiaBrowser: ObservableObject {
    @Published var query = Mutopia.Query() {
        didSet {
            guard oldValue != query else { return }
            cancel()
            pages = []
            problem = ""
        }
    }
    @Published private(set) var pages = [Mutopia.Page]()
    @Published private(set) var activity: String?
    @Published var problem = ""
    private var task: Task<Void, Never>?
    private let client: MutopiaClient

    init(client: MutopiaClient = .init()) { self.client = client }

    func cancel() {
        task?.cancel()
        task = nil
        activity = nil
    }

    func previous() {
        guard pages.count > 1 else { return }
        cancel()
        problem = ""
        pages.removeLast()
    }

    func search(next: Bool = false) {
        guard let offset = next ? pages.last?.next : 0 else { return }
        if !next { pages = [] }
        perform("正在搜索 Mutopia…") { [query, client] in
            try await client.search(query, offset: offset)
        } then: { [weak self] page in
            guard let self else { return }
            // The catalogue can change while a page is on screen.
            if page.pieces.isEmpty, let last = self.pages.popLast() {
                self.pages.append(.init(pieces: last.pieces, next: nil))
            } else {
                self.pages.append(page)
            }
        }
    }

    func download(_ piece: Mutopia.Piece, _ format: Mutopia.Format, then: @escaping (MutopiaFile) -> Void) {
        perform("正在下载 \(format.rawValue) · \(piece.credit.title)") { [client] in
            try await client.download(piece, format: format)
        } then: { file in
            then(file)
        }
    }

    private func perform<T: Sendable>(
        _ status: String, work: @escaping @Sendable () async throws -> T, then: @escaping (T) -> Void
    ) {
        cancel()
        problem = ""
        activity = status
        task = Task { [weak self] in
            do {
                let result = try await work()
                guard let self, !Task.isCancelled else { return }
                self.task = nil
                self.activity = nil
                then(result)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.task = nil
                self.activity = nil
                self.problem = error.localizedDescription
            }
        }
    }
}
