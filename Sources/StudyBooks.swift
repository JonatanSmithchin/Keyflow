import Foundation

enum StudyBook: String, CaseIterable, Identifiable {
    case czerny, orem, tchaikovsky

    var id: String { rawValue }
    var harmony: HarmonyBook? { HarmonyBook(rawValue: rawValue) }
    static func volume(_ book: HarmonyBook) -> StudyBook {
        switch book {
        case .orem: return .orem
        case .tchaikovsky: return .tchaikovsky
        }
    }
    var title: String { harmony?.title ?? "车尔尼 599" }
    var author: String { harmony?.author ?? "卡尔·车尔尼" }
    var edition: String { harmony?.edition ?? "1893 年 Schirmer 版" }
    var englishTitle: String { harmony?.englishTitle ?? "Practical Method for Beginners, Op. 599" }
    var pageCount: Int { harmony?.pageCount ?? 56 }
    var source: URL {
        harmony?.source
            ?? URL(
                string: "https://imslp.org/wiki/Erster_Wiener_Lehrmeister_im_Pianoforte-Spiel,_Op.599_(Czerny,_Carl)")!
    }
}

extension HarmonyBook {
    /// Several short lessons may share one page. Between lessons, use the
    /// most recent starting page. Front matter has no linked lesson.
    func lessons(onPage page: Int) -> [HarmonyUnit] {
        let units = lessons
        guard let start = units.map(\.pdfPage).filter({ $0 <= page }).max() else { return [] }
        return units.filter { $0.pdfPage == start }
    }
}

/// Physical PDF pages in the 1893 Buonamici edition. More than one study can
/// start on a page, and the final line of a study may be on the following page.
enum Czerny599 {
    static let filename = "Czerny-599-1893.pdf"
    static let numbers = 1...100
    static let sections: [(start: Int, title: String)] = [
        (1, "初识音符"), (11, "五指练习与手型"), (19, "一个八度内的白键"), (27, "跨越八度的白键"),
        (32, "低音谱号"), (36, "升降记号"), (39, "其他简单调性"), (43, "休止符与其他记号"),
        (58, "手指的灵活与敏捷"), (71, "旋律与装饰音"), (81, "倚音与其他装饰音"),
    ]
    private static let pages = [
        3, 3, 4, 4, 4, 5, 5, 5, 5, 5, 6, 6, 7, 7, 8, 8, 9, 10, 11, 11,
        12, 12, 12, 13, 13, 14, 14, 14, 15, 16, 16, 17, 17, 18, 18, 18, 19, 19, 20, 20,
        21, 21, 22, 22, 23, 24, 24, 25, 25, 26, 26, 27, 27, 27, 28, 28, 29, 30, 30, 31,
        32, 33, 34, 34, 35, 36, 36, 37, 38, 38, 39, 40, 40, 41, 41, 42, 42, 43, 43, 44,
        45, 46, 46, 47, 48, 48, 49, 50, 50, 51, 51, 52, 52, 53, 53, 54, 54, 55, 56, 56,
    ]
    static func page(_ n: Int) -> Int { pages[cap(n, numbers.lowerBound, numbers.upperBound) - 1] }
    static func studies(on page: Int) -> [Int] {
        let continuations: Set<Int> = [16, 23, 28, 36, 44, 56, 59, 64, 67, 70, 83, 86, 93, 97]
        return numbers.filter { n in
            self.page(n) == page || (continuations.contains(n) && self.page(n) + 1 == page)
        }
    }
    static func topic(_ n: Int) -> String { sections.last { $0.start <= n }?.title ?? "" }
    static func title(_ n: Int) -> String { "车尔尼 599 · 第 \(n) 首" }
    static func section(_ index: Int) -> Range<Int> {
        sections[index].start..<(index + 1 < sections.count ? sections[index + 1].start : numbers.upperBound + 1)
    }
    private static let prefix = "B2CF0599-1893-499F-A9E1-"
    static func id(_ n: Int) -> String { prefix + String(format: "%012d", n) }
    static func number(_ id: String) -> Int? {
        guard id.hasPrefix(prefix), let n = Int(id.dropFirst(prefix.count)), numbers.contains(n),
            id == self.id(n)
        else { return nil }
        return n
    }

    static func load(_ n: Int, from root: URL?) throws -> Lesson {
        guard numbers.contains(n), let root else { throw ScoreFailure("找不到这首练习。") }
        let url = root.appendingPathComponent(String(format: "Czerny599/%03d.json", n))
        guard let data = try? Data(contentsOf: url),
            let score = try? JSONDecoder().decode(Lesson.self, from: data),
            score.id == id(n), score.sane, score.originalName == filename, score.sourceFirst == page(n),
            score.systems?.first?.page == page(n)
        else { throw ScoreFailure("无法读取《车尔尼 599》第 \(n) 首，请检查应用内的图书资源。") }
        return score
    }
}

@MainActor extension Studio {
    var currentExercise: Int? {
        page == .score ? Czerny599.number(lesson.id) : nil
    }

    func readExercise(_ n: Int) {
        guard canStudy, Czerny599.numbers.contains(n), panel == nil || panel == .lessons else { return }
        panel = nil
        browseBooks()
        guard browsingBooks else { return }
        bookSelection = .czerny
        bookPage = Czerny599.page(n)
    }

    func bookLesson(_ book: HarmonyBook) -> HarmonyUnit {
        if harmonyUnit.book == book { return harmonyUnit }
        return book.lessons.first { $0.id == bookLessons[book.rawValue] } ?? book.lessons[0]
    }

    func openBookLesson(_ unit: HarmonyUnit) {
        studyHarmony()
        guard studyingHarmony else { return }
        selectHarmonyLesson(unit)
    }

    /// Opening an exercise for the first time uses the same editable copy as
    /// an imported score. A later visit never overwrites changes, even if the
    /// existing file couldn't be loaded at startup.
    func practiceExercise(_ n: Int) {
        guard canStudy, panel == nil, !practiceArmed, !playing, Czerny599.numbers.contains(n) else { return }
        let id = Czerny599.id(n)
        let keepPracticeView = currentExercise != nil
        do {
            if let index = library.firstIndex(where: { $0.id == id }) {
                let same = page == .score && lesson.id == id
                leaveStudy()
                if !same {
                    page = .score
                    choose(index)
                    if !keepPracticeView { style = originalURL == nil ? .staff : .original }
                }
            } else {
                if let url = folder?.appendingPathComponent("Scores/\(id).json"),
                    FileManager.default.fileExists(atPath: url.path)
                {
                    throw ScoreFailure("这首的本地乐谱无法读取，已保留原文件。请先检查曲库目录。")
                }
                let score = try Czerny599.load(n, from: booksDirectory)
                try storeScore(score, source: nil, keepPracticeView: keepPracticeView)
            }
            bookSelection = .czerny
            bookNumber = n
            bookProblem = nil
            persist()
        } catch {
            bookProblem = error.localizedDescription
            if !browsingBooks { show(error.localizedDescription) }
        }
    }
}
