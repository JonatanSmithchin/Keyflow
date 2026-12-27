import SwiftUI

/// The original chapter order drives the list, navigation and PDF reader.
struct HarmonyClassroom: View {
    @ObservedObject var m: Studio
    @ObservedObject private var player: HarmonyPlayer
    @State private var exploring = false
    @State private var step = 0
    @State private var response = HarmonyResponse()
    @State private var revealed = false

    init(m: Studio) {
        self.m = m
        self.player = m.harmonyPlayer
    }

    private var unit: HarmonyUnit { m.harmonyUnit }
    private var book: HarmonyBook { unit.book }
    private var direction: Int { m.harmonyHardFirst ? -1 : 1 }

    var body: some View {
        if exploring {
            HarmonyStudy(m: m, key: HarmonyExercise.cMajor) {
                m.clearHarmonyInput()
                exploring = false
            }
        } else {
            GeometryReader { geo in
                let compact = geo.size.height < 655 || geo.size.width < 1030
                HStack(spacing: compact ? 12 : 18) {
                    contents(compact).frame(width: compact ? 224 : 259)
                    if m.harmonyReading {
                        HarmonyReader(unit: unit) { m.harmonyReading = false }.id(unit.id)
                    } else {
                        lesson(compact)
                    }
                }
                .font(.system(size: 14))
                .frame(maxWidth: 1250, maxHeight: 810)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    private func select(_ lesson: HarmonyUnit, step index: Int = 0) {
        m.selectHarmonyLesson(lesson)
        m.harmonyReview = false
        response = HarmonyResponse()
        revealed = false
        step = index
    }

    private func review(_ show: Bool, at index: Int) {
        m.clearHarmonyInput()
        response = HarmonyResponse()
        step = index
        revealed = false
        m.harmonyReview = show
    }

    private func contents(_ compact: Bool) -> some View {
        let lessons = book.lessons
        let chapters = Array(book.firstChapter...book.chapterCount)
        let ordered = m.harmonyHardFirst ? Array(chapters.reversed()) : chapters
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("跟书学").font(.system(size: 18, weight: .bold))
                Spacer()
                Menu {
                    ForEach([false, true], id: \.self) { reverse in
                        Button {
                            if reverse != m.harmonyHardFirst {
                                m.harmonyHardFirst = reverse
                                select(reverse ? HarmonyUnit.allCases.last! : .first)
                            }
                        } label: {
                            let name = reverse ? "从难到易（倒序）" : "原书顺序"
                            if reverse == m.harmonyHardFirst {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                } label: {
                    Text(m.harmonyHardFirst ? "倒序学习" : "原书顺序").font(.system(size: 13, weight: .medium))
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            .padding(.horizontal, 6).frame(height: compact ? 33 : 41)
            ForEach(HarmonyBook.allCases, id: \.self) { item in
                bookButton(item, compact)
            }
            FineLine().padding(.top, 8)
            HStack {
                Menu {
                    ForEach(ordered, id: \.self) { number in
                        Button(book.chapterLabel(number) + "  " + book.chapterName(number)) {
                            let group = lessons.filter { $0.chapter == number }
                            if let target = m.harmonyHardFirst ? group.last : group.first { select(target) }
                        }
                    }
                } label: {
                    Label("跳至章节", systemImage: "list.bullet")
                }
                .menuStyle(.borderlessButton).fixedSize()
                Spacer()
                Text("\(book.chapterCount) 章 · \(lessons.count) 课").foregroundStyle(Ink.muted)
            }
            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 7).frame(height: 34)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(ordered, id: \.self) { number in
                            let group = lessons.filter { $0.chapter == number }
                            Text(book.chapterLabel(number) + "   " + book.chapterName(number))
                                .lineLimit(1).minimumScaleFactor(0.85)
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
                                .padding(.leading, 7).padding(.top, 9).padding(.bottom, 3)
                            ForEach(m.harmonyHardFirst ? Array(group.reversed()) : group) { lesson in
                                lessonButton(lesson, compact).id(lesson.id)
                            }
                        }
                    }
                    .padding(.trailing, 5)
                }
                .onChange(of: unit.id, initial: true) { _, id in
                    // The new book's chapter rows must finish layout before scrolling.
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
                }
            }
            FineLine().padding(.bottom, 9)
            HStack(spacing: 5) {
                Action("自由对比", "slider.horizontal.3", 3, small: true) {
                    m.clearHarmonyInput()
                    m.harmonyReading = false
                    response = HarmonyResponse()
                    exploring = true
                }
                .help("自由切换大调、共同音、和弦进行、排列和转位")
                Spacer(minLength: 0)
                Action("返回", "arrow.uturn.backward", 4, small: true) { m.leaveHarmony() }
                    .help("返回" + m.page.rawValue)
            }
        }
        .padding(compact ? 10 : 14).whitePanel(radius: 16)
    }

    private func bookButton(_ item: HarmonyBook, _ compact: Bool) -> some View {
        let active = book == item
        return Button {
            if active {
                m.selectHarmonyLesson(unit, read: !m.harmonyReading)
            } else if let target = m.harmonyHardFirst ? item.lessons.last : item.lessons.first {
                select(target)
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: active ? "book.fill" : "book.closed").font(.system(size: 17))
                    .foregroundStyle(active ? Ink.brand : Ink.muted).frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.system(size: 14, weight: .bold))
                    Text((item == .orem ? "入门" : "进阶") + " · " + item.author)
                        .font(.system(size: 12)).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 0)
                if active { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
            }
            .foregroundStyle(active ? Ink.brand : Ink.text).padding(.horizontal, 7).frame(height: compact ? 49 : 56)
            .background(active ? Ink.soft : .clear, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(Pressed()).help(active ? (m.harmonyReading ? "回到练琴" : "打开英文原书") : "切换至" + item.title)
    }

    private func lessonButton(_ lesson: HarmonyUnit, _ compact: Bool) -> some View {
        let active = lesson == unit
        return Button {
            select(lesson)
        } label: {
            HStack(spacing: 5) {
                Text(lesson.title).font(.system(size: 14, weight: active ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.88)
                Spacer(minLength: 0)
                Text("p.\(lesson.printPage)").font(numeral(11, .medium))
                    .foregroundStyle(active ? Ink.brand : Ink.muted)
            }
            .foregroundStyle(active ? Ink.brand : Ink.text)
            .padding(.horizontal, 8).frame(height: compact ? 33 : 37)
            .background(active ? Ink.soft : .clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(Pressed()).accessibilityAddTraits(active ? .isSelected : []).help(lesson.title)
    }

    private func lesson(_ compact: Bool) -> some View {
        let index = cap(player.index ?? step, 0, unit.steps.count - 1)
        let cue = unit.steps[index]
        return VStack(alignment: .leading, spacing: compact ? 9 : 14) {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        book.author + "   /   " + book.chapterLabel(unit.chapter) + "  "
                            + book.chapterName(unit.chapter)
                    )
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.muted)
                    Text(unit.title).font(.system(size: compact ? 22 : 26, weight: .bold))
                }
                .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 2)
                Action(
                    m.harmonyReview ? "跟弹" : "自测", m.harmonyReview ? "pianokeys" : "questionmark.circle", 0,
                    small: true
                ) {
                    review(!m.harmonyReview, at: index)
                }
                .fixedSize()
                Action("读原书 · 第 \(unit.printPage) 页", "book", 3, small: true) {
                    step = index
                    m.selectHarmonyLesson(unit, read: true)
                }
                .fixedSize().help("打开英文教材 · PDF 第 \(unit.pdfPage) 页")
            }
            if m.harmonyReview {
                reviewContent(compact)
            } else {
                Text(unit.principle).font(.system(size: compact ? 14 : 16)).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                stepsBar(index, compact)
                VStack(alignment: .leading, spacing: 5) {
                    Text(cue.instruction).font(.system(size: compact ? 15 : 17, weight: .semibold))
                    Text(cue.explanation).font(.system(size: compact ? 14 : 15)).foregroundStyle(Ink.muted)
                }
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: compact ? 62 : 76, alignment: .leading)
            }
            instrument(cue, index, compact)
            if let issue = player.error { Text(issue).foregroundStyle(Ink.coral).font(.system(size: 12)) }
            controls(index, compact)
        }
        .padding(compact ? 16 : 24).whitePanel(radius: 16)
    }

    private func stepsBar(_ index: Int, _ compact: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(unit.steps.indices, id: \.self) { i in
                let part = unit.steps[i]
                let active = index == i
                Button {
                    select(unit, step: i)
                    player.play(part.frames, on: m)
                } label: {
                    VStack(spacing: 4) {
                        Text(part.title).font(.system(size: compact ? 15 : 17, weight: .semibold))
                        Text(part.summary).font(numeral(compact ? 13 : 14, .medium))
                            .foregroundStyle(active ? .white.opacity(0.94) : Ink.muted)
                    }
                    .lineLimit(1).minimumScaleFactor(0.74).foregroundStyle(active ? .white : Ink.text)
                    .padding(.horizontal, 3)
                    .frame(maxWidth: .infinity).frame(height: compact ? 55 : 67)
                    .background(active ? Ink.brand : Ink.bg, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(Pressed()).accessibilityAddTraits(active ? .isSelected : [])
                .help("选中并试听" + part.title + "  " + part.spellings.joined(separator: " "))
            }
        }
    }

    private func reviewContent(_ compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 11 : 16) {
            FineLine()
            Text(unit.question).font(.system(size: compact ? 17 : 19, weight: .semibold))
            Action(revealed ? "收起解析" : "看解析", revealed ? "chevron.up" : "chevron.down", 3, small: true) {
                revealed.toggle()
            }
            if revealed { Text(unit.answer).foregroundStyle(Ink.text) }
            FineLine()
            Label("自己试一试", systemImage: "pianokeys").fontWeight(.semibold).foregroundStyle(Ink.brand)
            Text(unit.assignment)
        }
        .font(.system(size: compact ? 14 : 16)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: compact ? 195 : 235, alignment: .topLeading)
    }

    private func instrument(_ cue: HarmonyCue, _ index: Int, _ compact: Bool) -> some View {
        let previous = index > 0 ? unit.steps[index - 1] : nil
        let last = previous?.run == false ? (previous?.pitches ?? []) : []
        let current = cue.frames[cap(response.cursor, 0, cue.frames.count - 1)].pitches
        let pitches = m.harmonyReview ? [] : player.current?.pitches ?? current
        // Do not draw a moving voice through a key the learner is asked to keep.
        let motion =
            !cue.run && pitches.count >= 2 && last.count == pitches.count && last != pitches
            && last.filter(pitches.contains).allSatisfy { last.firstIndex(of: $0) == pitches.firstIndex(of: $0) }
        let keys = pitches.map(keyName)
        let labels = m.harmonyReview ? [:] : cue.labels
        let playing = m.testKeys.sorted().map { labels[$0] ?? pitchName($0) }
        return VStack(spacing: 8) {
            HStack {
                if !playing.isEmpty {
                    Text("正在弹  " + playing.joined(separator: "  ")).foregroundStyle(Ink.text)
                } else if m.harmonyReview {
                    Text("自由试弹").foregroundStyle(Ink.muted)
                } else if cue.run {
                    let at = player.current?.runOffset ?? response.cursor
                    Text(
                        "依次弹奏    \(at + 1) / \(cue.pitches.count)     " + (pitches.first.flatMap { labels[$0] } ?? "")
                    )
                    .foregroundStyle(Ink.muted)
                } else {
                    Text(motion ? "○ 松开     ● 新按     ＝ 保留" : pitches.count > 1 ? "同时按下亮起的琴键" : "对照亮起的琴键试弹")
                        .foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 4)
                if !m.harmonyReview {
                    if response.matched && player.index == nil {
                        Label("已弹出", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.green)
                    } else if m.connected == nil && !keys.contains("") {
                        Label("电脑键盘   " + keys.joined(separator: "  +  "), systemImage: "keyboard")
                            .foregroundStyle(Ink.muted)
                    } else if let pitch = pitches.first, cue.run {
                        Text("下一音  " + (labels[pitch] ?? pitchName(pitch))).foregroundStyle(Ink.muted)
                    } else if pitches.count >= 4 {
                        Text("蓝色为低音").foregroundStyle(Ink.muted)
                    }
                }
            }
            .lineLimit(1).font(.system(size: 13, weight: .medium))
            HarmonyKeyboard(
                key: HarmonyExercise.cMajor, from: last, to: pitches, showMotion: motion,
                m: m, expanded: m.connected == nil, reserveGuide: false,
                include: unit.keys, spellings: labels
            )
            .frame(minHeight: compact ? 115 : 155)
            .onChange(of: m.testKeys) { before, played in
                guard player.index == nil && !m.harmonyReview else { return }
                response.follow(cue, previous: before, played: played)
            }
        }
    }

    private func controls(_ index: Int, _ compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 9) {
            if player.index != nil {
                Action(player.paused ? "继续" : "暂停", player.paused ? "play.fill" : "pause.fill", 3) {
                    player.togglePause()
                }
                Action("停止", "stop.fill") { player.stop() }
            } else if m.harmonyReview {
                Action("回到跟弹", "pianokeys", 3) { review(false, at: index) }
            } else {
                Action("听这一步", "speaker.wave.2", 3) {
                    response = HarmonyResponse()
                    player.play(unit.steps[index].frames, on: m)
                }
                Action("听示范", "play.fill") {
                    response = HarmonyResponse()
                    player.play(unit.steps.flatMap(\.frames), on: m)
                }
            }
            Spacer(minLength: 2)
            if index > 0 && !m.harmonyReview {
                Action("上一步", "chevron.left", 4) { select(unit, step: index - 1) }
            } else if let previous = unit.neighbor(-direction) {
                Action("上一课", "chevron.left", 4) { select(previous) }
            }
            if m.harmonyReview {
                if let next = unit.neighbor(direction) {
                    Action(next.book == book ? "下一课" : "下一本", "arrow.right", 1) { select(next) }
                } else {
                    Action("再练一次", "arrow.counterclockwise", 1) { select(unit) }
                }
            } else if index + 1 < unit.steps.count {
                Action("下一步", "chevron.right", 1) { select(unit, step: index + 1) }
            } else {
                Action("去自测", "arrow.right", 1) { review(true, at: index) }
            }
        }
    }
}
