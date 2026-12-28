import SwiftUI

struct Bookshelf: View {
    @ObservedObject var m: Studio
    private var book: StudyBook { m.bookSelection }
    private var unit: HarmonyUnit? { book.harmony.map(m.bookLesson) }

    var body: some View {
        Group {
            if let page = m.bookPage {
                let url = book.harmony?.url ?? m.booksDirectory?.appendingPathComponent(Czerny599.filename)
                StudyReader(book: book, url: url, page: page, unit: unit, shelf: m) { m.bookPage = nil }
            } else {
                GeometryReader { g in
                    let small = g.size.width < 1040 || g.size.height < 660
                    HStack(spacing: small ? 12 : 18) {
                        sidebar(small).frame(width: small ? 234 : 270)
                        VStack(spacing: 0) {
                            title(small)
                            FineLine()
                            if let unit {
                                chapters(unit).id(book)
                            } else {
                                Studies(m: m, small: small)
                            }
                        }
                        .whitePanel(radius: 16)
                    }
                    .frame(maxWidth: 1260, maxHeight: 850)
                    .frame(width: g.size.width, height: g.size.height)
                }
            }
        }
        .alert("未能打开练习", isPresented: Binding(get: { m.bookProblem != nil }, set: { if !$0 { m.bookProblem = nil } }))
        {
            Button("好") { m.bookProblem = nil }
        } message: {
            Text(m.bookProblem ?? "")
        }
    }

    private func sidebar(_ small: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("我的图书").font(.system(size: 19, weight: .bold))
                .padding(.leading, 10).padding(.vertical, small ? 8 : 12)
            ForEach(StudyBook.allCases) { item in
                let selected = item == book
                Button {
                    m.bookSelection = item
                } label: {
                    HStack(spacing: small ? 11 : 14) {
                        BookCover(book: item).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.title).font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(selected ? Ink.brand : Ink.text)
                            Text(item.author).font(.system(size: 12)).foregroundStyle(Ink.muted)
                            Text(item.harmony.map { "和声 · \($0.lessons.count) 课" } ?? "钢琴 · 100 首")
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(small ? 10 : 13)
                    .background(selected ? Ink.soft : .clear, in: RoundedRectangle(cornerRadius: 11))
                }
                .buttonStyle(Pressed()).accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 4)
            FineLine()
            Action("返回" + m.page.rawValue, "arrow.uturn.backward", 4, small: true) { m.leaveStudy() }
                .help("Esc")
        }
        .padding(12).whitePanel(radius: 16)
    }

    private func title(_ small: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 7) {
                Text(book == .czerny ? "车尔尼 599 · 钢琴初步教程" : book.title)
                    .font(.system(size: small ? 21 : 25, weight: .bold))
                Text("\(book.author)   ·   \(book.edition)   ·   \(book.pageCount) 页")
                    .foregroundStyle(Ink.muted).font(.system(size: 13))
            }
            .lineLimit(1).minimumScaleFactor(0.88)
            Spacer(minLength: 0)
            Action("读原书", "book", 3, small: small) { m.bookPage = unit?.pdfPage ?? Czerny599.page(m.bookNumber) }
            if let unit {
                Action("进入课堂", "pianokeys", 1, small: small) { m.openBookLesson(unit) }
            } else {
                Action("练习第 \(m.bookNumber) 首", "pianokeys", 1, small: small) { m.practiceExercise(m.bookNumber) }
            }
        }
        .padding(.horizontal, small ? 18 : 26).frame(height: small ? 81 : 100)
    }

    private func chapters(_ current: HarmonyUnit) -> some View {
        let volume = current.book
        return ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(volume.firstChapter...volume.chapterCount, id: \.self) { chapter in
                        HStack(spacing: 8) {
                            Text(volume.chapterLabel(chapter)).foregroundStyle(Ink.muted)
                            Text(volume.chapterName(chapter))
                        }
                        .font(.system(size: 14, weight: .semibold)).padding(.top, 11).padding(.leading, 9)
                        ForEach(volume.lessons.filter { $0.chapter == chapter }) { lesson in
                            let selected = current == lesson
                            Button {
                                m.openBookLesson(lesson)
                            } label: {
                                HStack {
                                    Image(systemName: selected ? "bookmark.fill" : "pianokeys")
                                        .frame(width: 21).foregroundStyle(selected ? Ink.brand : Ink.muted)
                                    Text(lesson.title).lineLimit(1)
                                    Spacer()
                                    Text("p. \(lesson.printPage)").font(numeral(13, .medium))
                                        .foregroundStyle(Ink.muted)
                                    Image(systemName: "chevron.right").font(.caption)
                                }
                                .padding(.horizontal, 11).frame(height: 39)
                                .foregroundStyle(selected ? Ink.brand : Ink.text)
                                .background(selected ? Ink.soft : Ink.bg, in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(Pressed()).id(lesson.id)
                        }
                    }
                }
                .padding(.horizontal, 19).padding(.bottom, 24)
            }
            .onAppear {
                if current != volume.lessons.first { scroll.scrollTo(current.id, anchor: .center) }
            }
        }
    }
}

private struct Studies: View {
    @ObservedObject var m: Studio
    let small: Bool
    @State private var hover: Int?
    private var highlighted: Int { hover ?? m.bookNumber }
    private var recordings: Set<Int> {
        Set(m.saved.compactMap { $0.scoreID.flatMap(Czerny599.number) })
    }

    var body: some View {
        let recorded = recordings
        let gap: CGFloat = small ? 6 : 9
        VStack(spacing: small ? 12 : 18) {
            HStack(spacing: 6) {
                Text("练习目录").font(.system(size: 16, weight: .semibold))
                Text("点编号打开乐谱").font(.system(size: 13)).foregroundStyle(Ink.muted).padding(.leading, 5)
                Spacer()
                Circle().fill(Ink.green).frame(width: 7, height: 7)
                Text("\(recorded.count) 首有练习记录").font(.system(size: 13)).foregroundStyle(Ink.muted)
            }
            SwiftUI.Grid(horizontalSpacing: gap, verticalSpacing: gap) {
                ForEach(0..<10, id: \.self) { row in
                    GridRow {
                        ForEach(1...10, id: \.self) { col in
                            let n = row * 10 + col
                            number(n, recorded.contains(n))
                        }
                    }
                }
            }
            HStack(spacing: 9) {
                Image(systemName: "bookmark.fill").foregroundStyle(Ink.brand)
                Text("第 \(highlighted) 首").fontWeight(.semibold)
                Text(Czerny599.topic(highlighted)).foregroundStyle(Ink.muted)
                Spacer()
                Text("原书第 \(Czerny599.page(highlighted)) 页").foregroundStyle(Ink.muted)
            }
            .frame(height: 24).font(.system(size: 13))
        }
        .padding(.horizontal, small ? 18 : 26).padding(.vertical, small ? 15 : 21)
    }

    private func number(_ n: Int, _ recorded: Bool) -> some View {
        let selected = m.bookNumber == n
        return Button {
            m.practiceExercise(n)
        } label: {
            Text("\(n)").font(numeral(small ? 16 : 18, selected ? .bold : .semibold))
                .foregroundStyle(selected ? .white : hover == n ? Ink.brand : Ink.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    selected ? Ink.brand : hover == n ? Ink.soft : Ink.bg, in: RoundedRectangle(cornerRadius: 9)
                )
                .overlay(alignment: .topTrailing) {
                    if recorded {
                        Circle().fill(selected ? Ink.mint : Ink.green).frame(width: 6, height: 6).padding(5)
                    }
                }
        }
        .buttonStyle(Pressed())
        .onHover { inside in
            if inside { hover = n } else if hover == n { hover = nil }
        }
        .accessibilityLabel("第 \(n) 首 · " + Czerny599.topic(n) + (recorded ? " · 有练习记录" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button("练习第 \(n) 首") { m.practiceExercise(n) }
            Button("查看原书第 \(Czerny599.page(n)) 页") { m.bookPage = Czerny599.page(n) }
        }
    }
}

private struct BookCover: View {
    let book: StudyBook
    private var color: Color {
        switch book {
        case .czerny: return Color(hex: 0x47498C)
        case .orem: return Color(hex: 0x126A64)
        case .tchaikovsky: return Color(hex: 0x984D37)
        }
    }
    var body: some View {
        ZStack {
            LinearGradient(colors: [color, color.opacity(0.83)], startPoint: .bottomTrailing, endPoint: .topLeading)
            Rectangle().stroke(.white.opacity(0.5), lineWidth: 0.75).padding(5).padding(.leading, 3)
            VStack(spacing: 5) {
                Text(book == .czerny ? "OPUS" : "HARMONY").font(.system(size: 6, weight: .semibold, design: .serif))
                    .tracking(0.5)
                if book == .czerny {
                    Text("599").font(.system(size: 19, weight: .bold, design: .serif))
                } else {
                    Image(systemName: book == .orem ? "music.note" : "music.quarternote.3").font(.system(size: 16))
                }
                ForEach(0..<2, id: \.self) { _ in Rectangle().frame(width: 25, height: 0.6) }
            }
            .foregroundStyle(Color(hex: 0xFFEDC7)).offset(x: 2)
        }
        .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.14)).frame(width: 5) }
        .frame(width: 57, height: 78).clipShape(RoundedRectangle(cornerRadius: 4))
        .shadow(color: Ink.text.opacity(0.2), radius: 2, y: 2)
    }
}
