import Combine
import PDFKit
import SwiftUI

/// The lesson points to a physical PDF page, including covers and front matter.
struct HarmonyReader: View {
    let unit: HarmonyUnit
    let onClose: () -> Void
    var body: some View {
        StudyReader(
            book: .volume(unit.book), url: unit.book.url, page: unit.pdfPage,
            unit: unit, onClose: onClose)
    }
}

struct StudyReader: View {
    let book: StudyBook
    let unit: HarmonyUnit?
    let shelf: Studio?
    let onClose: () -> Void
    @StateObject private var reader: BookReader
    @State private var entry: String?
    @FocusState private var enteringPage: Bool

    init(
        book: StudyBook, url: URL?, page: Int, unit: HarmonyUnit? = nil, shelf: Studio? = nil,
        onClose: @escaping () -> Void
    ) {
        self.book = book
        self.unit = unit
        self.shelf = shelf
        self.onClose = onClose
        _reader = StateObject(wrappedValue: BookReader(url: url, pageCount: book.pageCount, page: page))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Action(shelf == nil ? "回到练琴" : "回到图书", "arrow.backward", 3, small: true, action: onClose)
                    .fixedSize().help("返回 · Esc")
                FineLine(vertical: true).frame(height: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title).font(.system(size: 16, weight: .semibold))
                    Text("\(book.author) · \(book.edition)").font(.system(size: 12)).foregroundStyle(Ink.muted)
                }
                .lineLimit(1).help(book.englishTitle)
                Spacer(minLength: 4)
                Link(destination: book.source) {
                    Label("原书来源", systemImage: "arrow.up.right.square")
                }
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.brand).fixedSize()
                .help(book.englishTitle)
                if let shelf {
                    if let unit {
                        let lessons = unit.book.lessons(onPage: reader.current)
                        if lessons.count > 1 {
                            Menu("选择课程") {
                                ForEach(lessons) { lesson in
                                    Button(lesson.title) { shelf.openBookLesson(lesson) }
                                }
                            }
                            .fixedSize()
                        } else {
                            let target = lessons.first ?? unit
                            Action("进入课堂", "pianokeys", 1, small: true) { shelf.openBookLesson(target) }
                                .help(target.title)
                        }
                    } else {
                        let studies = Czerny599.studies(on: reader.current)
                        if studies.count > 1 {
                            Menu("练习本页") {
                                ForEach(studies, id: \.self) { n in
                                    Button("练习第 \(n) 首") { shelf.practiceExercise(n) }
                                }
                            }
                            .fixedSize()
                        } else {
                            let n = studies.first ?? 1
                            Action("练习第 \(n) 首", "pianokeys", 1, small: true) { shelf.practiceExercise(n) }
                        }
                    }
                }
            }
            .padding(.horizontal, 16).frame(height: 56)
            FineLine()
            if reader.document != nil {
                toolbar
                FineLine()
                BookPages(reader: reader).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "book.closed").font(.title).foregroundStyle(Ink.muted)
                    Text("无法打开内置教材").font(.headline)
                    Text("可点右上角「原书来源」查看 \(book.englishTitle)。").foregroundStyle(Ink.muted)
                }
                .multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).whitePanel(radius: 16)
    }

    private var toolbar: some View {
        HStack(spacing: 7) {
            Action("", "chevron.left", 0, small: true) { jump(to: reader.current - 1) }
                .disabled(reader.current <= 1).accessibilityLabel("上一页").help("上一页")
            Text("PDF").foregroundStyle(Ink.muted)
            TextField("页码", text: Binding(get: { entry ?? String(reader.current) }, set: { entry = $0 }))
                .textFieldStyle(.plain).multilineTextAlignment(.center).font(numeral(14, .semibold))
                .frame(width: 47, height: 28).background(Ink.bg, in: RoundedRectangle(cornerRadius: 7))
                .focused($enteringPage)
                .onSubmit {
                    let number = Int((entry ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                    jump(to: number ?? reader.current)
                }
                .onChange(of: enteringPage) { _, active in if !active { entry = nil } }
                .accessibilityLabel("PDF 页码").help("输入 PDF 页码，按回车跳转")
            Text("/ \(reader.count)").font(numeral(13, .medium)).foregroundStyle(Ink.muted)
            Action("", "chevron.right", 0, small: true) { jump(to: reader.current + 1) }
                .disabled(reader.current >= reader.count).accessibilityLabel("下一页").help("下一页")
            Action(unit.map { "本课 p.\($0.printPage)" } ?? "第 \(reader.start) 页", "bookmark", 3, small: true) {
                jump(to: reader.start)
            }
            .help("回到 PDF 第 \(reader.start) 页")
            Menu {
                if let unit {
                    Button("本章开头") { jump(to: unit.chapterPDFPage) }
                    if book == .orem {
                        Button("序言") { jump(to: 7) }
                        Button("如何使用本书") { jump(to: 8) }
                    }
                    Button("原书目录") { jump(to: book == .orem ? 9 : 2) }
                } else {
                    Button("封面") { jump(to: 1) }
                    ForEach(Czerny599.sections.indices, id: \.self) { index in
                        let section = Czerny599.sections[index]
                        Button("\(section.start) · \(section.title)") { jump(to: Czerny599.page(section.start)) }
                    }
                }
            } label: {
                Label("目录", systemImage: "list.bullet")
            }
            .menuStyle(.borderlessButton).fixedSize()
            Spacer(minLength: 2)
            Action("", "minus.magnifyingglass", 4, small: true) { reader.zoom(inward: false) }
                .accessibilityLabel("缩小").help("缩小")
            Text("\(reader.percent)%").font(numeral(13, .medium)).frame(width: 50)
            Action("", "plus.magnifyingglass", 4, small: true) { reader.zoom(inward: true) }
                .accessibilityLabel("放大").help("放大")
            Action("适宽", "arrow.left.and.right", 0, small: true) { reader.fitWidth() }
                .help("按阅读区宽度缩放")
        }
        .lineLimit(1).font(.system(size: 13)).padding(.horizontal, 16).frame(height: 46)
    }

    private func jump(to number: Int) {
        enteringPage = false
        entry = nil
        reader.jump(to: number)
    }
}

@MainActor private final class BookReader: ObservableObject {
    let document: PDFDocument?
    let count: Int
    let start: Int
    @Published private(set) var current: Int
    @Published private(set) var percent = 100
    private weak var view: PDFView?
    private var changes: AnyCancellable?

    init(url: URL?, pageCount: Int, page: Int) {
        let pdf = url.flatMap { PDFDocument(url: $0) }
        let valid = pdf.flatMap { !$0.isLocked && $0.pageCount > 0 ? $0 : nil }
        let count = max(1, valid?.pageCount ?? pageCount)
        let first = cap(page, 1, count)
        self.document = valid
        self.count = count
        start = first
        current = first
    }

    func attach(_ view: PDFView) {
        self.view = view
        let center = NotificationCenter.default
        changes = center.publisher(for: .PDFViewPageChanged, object: view)
            .merge(with: center.publisher(for: .PDFViewScaleChanged, object: view))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.readPosition() }
    }

    private func readPosition() {
        guard let view, let document, let page = view.currentPage else { return }
        let index = document.index(for: page)
        if (0..<count).contains(index), current != index + 1 { current = index + 1 }
        guard view.scaleFactor.isFinite, view.scaleFactor > 0 else { return }
        let scale = Int((view.scaleFactor * 100).rounded())
        if scale != percent { percent = scale }
    }

    func jump(to number: Int) {
        let destination = cap(number, 1, count)
        guard let view, let page = document?.page(at: destination - 1) else { return }
        view.go(to: page)
        current = destination
    }

    func zoom(inward: Bool) {
        guard let view else { return }
        view.autoScales = false
        if inward { view.zoomIn(nil) } else { view.zoomOut(nil) }
    }

    func fitWidth() { view?.autoScales = true }
}

private struct BookPages: NSViewRepresentable {
    let reader: BookReader

    final class Surface: PDFView {
        var firstPage: PDFPage?

        override func layout() {
            super.layout()
            // The first SwiftUI layout can have zero bounds. Navigate only once,
            // after PDFKit has a real viewport, including in offscreen previews.
            guard let firstPage, bounds.width > 1, bounds.height > 1 else { return }
            self.firstPage = nil
            go(to: firstPage)
        }
    }

    func makeNSView(context: Context) -> Surface {
        let view = Surface(frame: .zero)
        reader.attach(view)
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = NSColor(Ink.bg)
        view.document = reader.document
        view.autoScales = true
        view.firstPage = reader.document?.page(at: reader.current - 1)
        return view
    }

    // PDFKit owns scrolling, selection and zoom. MIDI and playback redraws must
    // never send the reader back to the beginning of a lesson.
    func updateNSView(_ view: Surface, context: Context) {}
}
