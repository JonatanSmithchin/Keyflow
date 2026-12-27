import Foundation

enum HarmonyBook: String, CaseIterable {
    case orem, tchaikovsky

    var title: String { self == .orem ? "初学者和声教材" : "实用和声学指南" }
    var author: String { self == .orem ? "奥雷姆" : "柴可夫斯基" }
    var englishTitle: String {
        self == .orem ? "Harmony Book for Beginners" : "Guide to the Practical Study of Harmony"
    }
    var edition: String { self == .orem ? "1916 年英文版" : "1900 年英译版" }
    var filename: String { self == .orem ? "Orem-1916.pdf" : "Tchaikovsky-1900.pdf" }
    var pageCount: Int { self == .orem ? 152 : 134 }
    var url: URL? { Bundle.main.url(forResource: filename, withExtension: nil, subdirectory: "HarmonyBooks") }
    var source: URL {
        let page =
            self == .orem
            ? "Harmony_Book_for_Beginners_(Orem,_Preston_Ware)"
            : "Guide_to_the_Practical_Study_of_Harmony,_TH_255_(Tchaikovsky,_Pyotr)"
        return URL(string: "https://imslp.org/wiki/" + page)!
    }
}

extension HarmonyBook {
    // The introductions and chapter numbers refer to these particular editions.
    // In the second book the printed XIX starts on p. 68 (the OCR reads 58).
    var chapters: [String] {
        switch self {
        case .orem:
            return [
                "声音与键盘", "音高和音级", "音阶", "大调音阶续篇", "音程", "音程的性质", "音程的变化与转位",
                "三和弦", "四声部的普通和弦", "和弦的连接", "为旋律配和声", "为旋律配和声续篇", "第一转位",
                "用转位配和声", "音级名称与第二转位", "第二转位续篇", "终止式", "旋律与终止式",
                "小调音阶", "小调和声", "小调和声续篇", "数字低音", "数字低音续篇", "旋律与低音数字",
                "灵活运用和弦与转位", "第二转位的其他用法", "属七和弦", "属七和弦的转位", "属七和弦与模进", "旋律写作",
            ]
        case .tchaikovsky:
            return [
                "音程与和弦", "大调的三和弦", "大调三和弦的连接", "无共同音的连接", "偏离常规的连接",
                "和声模进", "小调和声", "开放排列", "三和弦的转位", "减与增三和弦的转位",
                "属和弦", "自由声部进行", "九和弦", "小七与减七音程的和弦", "不协和和弦的连接",
                "模进中的和弦", "小调中的模进和弦", "为指定旋律配和声", "直接转调", "暂时转调",
                "含转调的旋律配和声", "减七和弦的等音变化", "持续低音", "延留音", "先现音", "经过音",
                "含增五度的和弦", "增六和弦", "辅助音", "严格声部写作", "声部进行的发展", "和声织体",
                "自由前奏曲", "和声规则的例外", "终止式",
            ]
        }
    }

    var chapterPages: [Int] {
        switch self {
        case .orem:
            return [
                7, 8, 9, 12, 16, 19, 22, 27, 31, 35, 39, 44, 47, 53, 55, 58, 63, 68, 72, 78, 89, 94, 98,
                103, 106, 113, 121, 127, 134, 140,
            ]
        case .tchaikovsky:
            return [
                7, 11, 12, 15, 17, 20, 21, 25, 26, 30, 33, 38, 40, 41, 44, 47, 52, 54, 63, 68, 72, 75,
                77, 82, 91, 94, 100, 106, 111, 116, 126, 130, 134, 135, 136,
            ]
        }
    }
    var firstChapter: Int { self == .orem ? 1 : 0 }
    var chapterCount: Int { chapters.count + firstChapter - 1 }
    var lessons: [HarmonyUnit] { HarmonyUnit.allCases.filter { $0.book == self } }
    func chapterName(_ number: Int) -> String { chapters[number - firstChapter] }
    func chapterLabel(_ number: Int) -> String {
        if number == 0 { return "导言" }
        let roman =
            ["", "X", "XX", "XXX"][number / 10]
            + ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX"][number % 10]
        return "第 " + roman + " 章"
    }
}

/// Keep the written note and the sounding key separate. Enharmonic spellings
/// are part of the lesson, even when both examples press the very same key.
struct HarmonyCue {
    let title: String
    let instruction: String
    let explanation: String
    let spellings: [String]
    let pitches: [Int]
    let run: Bool
    fileprivate var index = 0
    var frames: [HarmonyFrame] {
        if run { return pitches.enumerated().map { HarmonyFrame(index: index, pitches: [$1], runOffset: $0) } }
        return [HarmonyFrame(index: index, pitches: pitches)]
    }
    var labels: [Int: String] { Dictionary(zip(pitches, spellings), uniquingKeysWith: { first, _ in first }) }
    var summary: String {
        if run, let first = spellings.first, let last = spellings.last { return first + " → " + last }
        return spellings.joined(separator: "  ")
    }

    init(_ title: String, _ notes: String, _ instruction: String, _ explanation: String, run: Bool = false) {
        self.title = title
        self.run = run
        self.instruction = instruction
        self.explanation = explanation
        spellings = notes.split(separator: " ")
            .map {
                $0.replacingOccurrences(of: "#", with: "♯").replacingOccurrences(of: "b", with: "♭")
            }
        pitches = spellings.compactMap(Self.midi)
    }

    static func midi(_ name: String) -> Int? {
        guard let letter = name.first,
            let tone = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][String(letter)],
            let octave = name.last?.wholeNumberValue
        else { return nil }
        var pitch = 12 * (octave + 1) + tone
        for accidental in name.dropFirst().dropLast() {
            switch accidental {
            case "♯", "#": pitch += 1
            case "♭", "b": pitch -= 1
            default: return nil
            }
        }
        return pitch
    }
}

/// No score and no practice take. Only newly struck keys advance a scale.
struct HarmonyResponse {
    private(set) var cursor = 0
    private(set) var matched = false

    mutating func follow(_ cue: HarmonyCue, previous: Set<Int>, played: Set<Int>) {
        let attacks = played.subtracting(previous)
        if cue.run {
            guard !attacks.isEmpty else { return }
            if matched { self = Self() }
            guard attacks.contains(cue.pitches[cursor]) else { return }
            if cursor == cue.pitches.count - 1 { matched = true } else { cursor += 1 }
        } else if played == Set(cue.pitches) {
            matched = true
        } else if !attacks.isEmpty {
            matched = false
        }
    }
}

struct HarmonyUnit: Identifiable, Equatable {
    let book: HarmonyBook
    let chapter: Int
    let printPage: Int
    let title: String
    let principle: String
    let steps: [HarmonyCue]
    let question: String
    let answer: String
    let assignment: String
    var id: String { "\(book.rawValue)-\(chapter)-\(title)" }
    var pdfPage: Int { printPage + (book == .orem ? 4 : -3) }
    var chapterPDFPage: Int { pdfPage - printPage + book.chapterPages[chapter - book.firstChapter] }
    var keys: [Int] { steps.flatMap(\.pitches) }
    static func == (lhs: HarmonyUnit, rhs: HarmonyUnit) -> Bool { lhs.id == rhs.id }

    init(
        _ book: HarmonyBook, _ chapter: Int, _ page: Int, _ title: String, _ principle: String,
        _ steps: [HarmonyCue], _ question: String, _ answer: String, _ assignment: String
    ) {
        self.book = book
        self.chapter = chapter
        self.printPage = page
        self.title = title
        self.principle = principle
        self.steps = steps.enumerated()
            .map { i, item in
                var cue = item
                cue.index = i
                return cue
            }
        self.question = question
        self.answer = answer
        self.assignment = assignment
    }

    static let allCases = oremEarly + oremLater + tchaikovskyEarly + tchaikovskyLate
    static var first: HarmonyUnit { allCases[0] }
    func neighbor(_ offset: Int) -> HarmonyUnit? {
        guard let index = Self.allCases.firstIndex(of: self),
            Self.allCases.indices.contains(index + offset)
        else { return nil }
        return Self.allCases[index + offset]
    }
}
