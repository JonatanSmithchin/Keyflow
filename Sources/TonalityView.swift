import SwiftUI

private enum TonalitySource: String {
    case score = "全曲"
    case passage = "练习选段"
    case take = "本次演奏"
}

private func barLabel(_ range: ClosedRange<Int>) -> String {
    range.count == 1 ? "第 \(range.lowerBound) 小节" : "第 \(range.lowerBound)–\(range.upperBound) 小节"
}

private struct TonalityInput: Hashable {
    let id: String?
    let revision: UUID
    let range: ClosedRange<Int>?
    let take: UUID?
}

private struct TonalityResults {
    let index: ScoreTonality?
    let score: TonalMap?
    let passage: TonalMap?
    let take: Tonality?
    var sources: [TonalitySource] {
        var choices = [TonalitySource]()
        if score != nil { choices.append(.score) }
        if passage != nil { choices.append(.passage) }
        if take != nil { choices.append(.take) }
        return choices
    }
}

struct TonalityPanel: View {
    @ObservedObject var m: Studio
    let fromReport: Bool

    var body: some View {
        // Starting or stopping a replay must not discard the selected region.
        let hasTake = fromReport || m.mode == .review || (m.playing && m.playbackSource == .review)
        let input = TonalityInput(
            id: m.page == .score ? m.lesson.id : nil, revision: m.scoreRevision,
            range: m.page == .score ? m.startBar...m.endBar : nil,
            take: hasTake ? m.hits.first?.id : nil)
        TonalityReader(m: m, fromReport: fromReport, input: input).id(input)
    }
}

private struct TonalityReader: View {
    @ObservedObject var m: Studio
    let fromReport: Bool
    let input: TonalityInput
    @State private var results: TonalityResults?
    @State private var source: TonalitySource?

    var body: some View {
        Group {
            if let results {
                let choices = results.sources
                let initial: TonalitySource =
                    fromReport && results.take != nil ? .take : results.passage != nil ? .passage : .score
                let current = source ?? initial
                let map = current == .passage ? results.passage : results.score
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        if choices.count > 1 {
                            Segment(titles: choices.map(\.rawValue), current: choices.firstIndex(of: current) ?? 0) {
                                source = choices[$0]
                            }
                        } else {
                            Tag(text: current.rawValue)
                        }
                        if current == .take {
                            Text(m.hits.first?.acoustic == true ? "麦克风估算 · 单音" : "实弹音高")
                            Spacer()
                        } else if let index = results.index, let map {
                            Text(barLabel(map.bars) + " · 全部声部")
                            Spacer(minLength: 0)
                            SignatureLine(score: index, range: map.bars)
                        }
                    }
                    .lineLimit(1).font(.system(size: 13)).foregroundStyle(Ink.muted).frame(height: 35)
                    if current == .take, let analysis = results.take {
                        TonalityDetail(m: m, analysis: analysis, range: nil, region: nil)
                        Text("按实弹音高和持键时长估计，保留错音，忽略踏板和 Mac 发声移调。单手练习的结果可能与全曲不同。")
                            .font(.system(size: 12)).foregroundStyle(Ink.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let map {
                        TonalOverview(m: m, map: map).id(current)
                    }
                }
            } else {
                ProgressView("正在分析调性…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            // Freeze the score and take on entry. Never run the decoder in
            // body, on a MIDI event, or for each tick of the playback clock.
            let lesson = input.id == nil ? nil : m.lesson
            let notes = lesson == nil ? nil : m.performanceNotes
            let hits = input.take == nil ? [] : m.hits
            let range = input.range
            let value =
                await Task.detached(priority: .userInitiated) {
                    let index = lesson.map { ScoreTonality($0, notes: notes) }
                    let score = index.map { $0.presentation(in: $0.bars) }
                    let passage = range.flatMap { $0 == score?.bars ? nil : index?.presentation(in: $0) }
                    return TonalityResults(
                        index: index, score: score, passage: passage,
                        take: hits.isEmpty ? nil : Tonality.performance(hits))
                }
                .value
            if !Task.isCancelled { results = value }
        }
    }
}

private struct SignatureLine: View {
    let score: ScoreTonality
    let range: ClosedRange<Int>
    private func name(_ fifths: Int) -> String {
        fifths == 0 ? "无升降" : "\(abs(fifths)) 个" + (fifths > 0 ? "升号" : "降号")
    }
    private func position(_ change: KeyChange) -> String {
        let beat = change.offset ?? 0
        let place = beat > 0 ? "第 " + (beat + 1).formatted(.number.precision(.fractionLength(0...2))) + " 拍" : ""
        return "第 \(change.bar) 小节" + place + " → " + name(change.fifths)
    }
    var body: some View {
        let changes = score.changes.filter {
            range.contains($0.bar) && ($0.bar > range.lowerBound || ($0.offset ?? 0) > 0)
        }
        HStack(spacing: 12) {
            Text("起始调号  " + name(score.signature(at: range.lowerBound)))
            if !changes.isEmpty {
                Menu("调号变化 \(changes.count) 处") {
                    ForEach(changes.indices, id: \.self) { i in Text(position(changes[i])) }
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
        }
        .font(.system(size: 12)).help("谱面的调号可供大调和关系小调共用，实际转调也可能没有换调号。")
    }
}

private func regionColor(_ region: TonalRegion) -> Color {
    guard let key = region.key else { return Ink.muted }
    return key.minor ? Ink.brand : Ink.green
}

private struct TonalOverview: View {
    @ObservedObject var m: Studio
    let map: TonalMap
    @State private var selected: TonalRegion?

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    TonalityDetail(
                        m: m, analysis: selected?.analysis ?? map.overview,
                        range: selected?.bars ?? map.bars, region: selected)
                    let flags = m.lesson.checkBars.filter { (selected?.bars ?? map.bars).contains($0) }.count
                    if map.regions.isEmpty {
                        Text("调号不变也可能转调。可在五线谱选取乐句，再回到这里查看选段主调。")
                            .font(.system(size: 13)).foregroundStyle(Ink.muted)
                    }
                    if flags > 0 {
                        Label("此范围有 \(flags) 个小节待核对，识谱偏差可能影响判断。", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Ink.ochre).font(.system(size: 12))
                    } else if !map.regions.isEmpty {
                        Text("根据当前范围内的音高、时值、低音走向与调号估计。")
                            .font(.system(size: 12)).foregroundStyle(Ink.muted)
                    }
                }
                if !map.regions.isEmpty {
                    FineLine(vertical: true)
                    navigation.frame(width: min(480, max(278, geo.size.width * 0.37)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
    }

    private var navigation: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("按调号分段").font(.system(size: 16, weight: .semibold))
                    Spacer(minLength: 0)
                    if selected != nil {
                        Button("看整体") { selected = nil }.buttonStyle(.link).font(.system(size: 13))
                    }
                }
                .frame(height: 28)
                TonalStrip(
                    map: map, selected: selected?.id,
                    current: m.live || m.playing || m.freeStep != nil ? m.nowBar : nil
                ) {
                    region in
                    selected = region
                    proxy.scrollTo(region.id, anchor: .center)
                }
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(map.regions) { region in
                            let active = selected?.id == region.id
                            Button {
                                selected = active ? nil : region
                            } label: {
                                HStack(spacing: 9) {
                                    Capsule().fill(regionColor(region)).frame(width: 4, height: 27)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(barLabel(region.bars)).font(.system(size: 11)).foregroundStyle(Ink.muted)
                                        Text(region.key?.name ?? region.analysis.strength.rawValue)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(active ? Ink.brand : Ink.text)
                                    }
                                    Spacer(minLength: 2)
                                    if region.id != map.bars.lowerBound { Tag(text: "换调号", color: Ink.green) }
                                    if region.analysis.strength == .tentative {
                                        Text("待确认").font(.system(size: 11)).foregroundStyle(Ink.ochre)
                                    }
                                    Image(systemName: active ? "checkmark" : "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(active ? Ink.brand : Ink.muted)
                                }
                                .padding(.horizontal, 11).frame(height: 49)
                                .background(active ? Ink.soft : Ink.bg, in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(active ? Ink.brand : .clear))
                            }
                            .buttonStyle(Pressed()).accessibilityAddTraits(active ? .isSelected : [])
                            .id(region.id)
                        }
                    }
                    .padding(.trailing, 3)
                }
                Text("换调号不一定转调 · 点选分段查看")
                    .font(.system(size: 12)).foregroundStyle(Ink.muted)
            }
        }
    }
}

/// The strip is proportional to written length. The list below supplies a
/// full-size keyboard-accessible target even for very short ranges.
private struct TonalStrip: View {
    let map: TonalMap
    let selected: Int?
    let current: Int?
    let select: (TonalRegion) -> Void

    var body: some View {
        GeometryReader { geo in
            let step = geo.size.width / Double(map.bars.count)
            Canvas { context, size in
                for region in map.regions {
                    let x = Double(region.id - map.bars.lowerBound) * step
                    let width = Double(region.bars.count) * step
                    let opacity = selected == nil || selected == region.id ? 1.0 : 0.45
                    let color = regionColor(region).opacity(opacity)
                    context.box(
                        CGRect(x: x, y: 0, width: max(width * 0.85, width - 1.5), height: size.height), color, 2)
                    if width >= 22, let key = region.key {
                        context.label(
                            key.scale[0] + (key.minor ? "m" : ""), x: x + width / 2, y: size.height / 2,
                            size: width < 35 ? 10 : 12, color: .white, weight: .semibold)
                    }
                }
                if let current, map.bars.contains(current) {
                    let x = (Double(current - map.bars.lowerBound) + 0.5) * step
                    context.line(x, 1, x, size.height - 1, Ink.text, 4)
                    context.line(x, 1, x, size.height - 1, .white, 2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
            .onTapGesture { point in
                guard step > 0 else { return }
                let bar = min(map.bars.upperBound, map.bars.lowerBound + Int(point.x / step))
                if let region = map.regions.first(where: { $0.bars.contains(bar) }) { select(region) }
            }
            .accessibilityHidden(true)
        }
        .frame(height: 29)
    }
}

private struct TonalityDetail: View {
    @ObservedObject var m: Studio
    let analysis: Tonality
    let range: ClosedRange<Int>?
    let region: TonalRegion?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    if let region {
                        Text(barLabel(region.bars)).fontWeight(.medium)
                        Spacer(minLength: 0)
                        practice(region.bars)
                    } else {
                        Text(range == nil ? "演奏调性" : (range == 1...m.lesson.bars ? "全曲主调" : "选段主调"))
                            .fontWeight(.medium).foregroundStyle(Ink.muted)
                        Spacer()
                    }
                }
                .frame(height: region == nil ? 18 : 32)
                if let key = analysis.key {
                    let scale = key.scale
                    HStack(spacing: 9) {
                        Text(key.name).font(.system(size: 25, weight: .bold))
                        Tag(
                            text: analysis.strength.rawValue,
                            color: analysis.strength == .clear ? Ink.green : Ink.ochre)
                        Spacer(minLength: 0)
                        if analysis.strength == .tentative, let other = analysis.candidates.dropFirst().first {
                            Text("另一个可能是 " + other.name)
                        } else {
                            Text("关系调  " + key.relative.name)
                        }
                    }
                    HStack(spacing: 7) {
                        Text(key.minor ? "自然小调" : "自然大调").foregroundStyle(Ink.muted).fixedSize()
                        ForEach(scale.indices, id: \.self) { i in
                            Text(scale[i]).font(numeral(16, .semibold))
                                .foregroundStyle(i == 0 ? Ink.brand : Ink.text).frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    Text(analysis.strength.rawValue).font(.system(size: 20, weight: .bold))
                    Text(
                        analysis.strength == .insufficient
                            ? "至少需要 4 组起音和 4 种不同的音。试试更长的乐句。"
                            : "几种调性很接近，或音高分布较均匀。试试有明确收尾的乐句。"
                    )
                    .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    if let key = analysis.key {
                        let scale = key.scale
                        Text("主和弦").foregroundStyle(Ink.muted)
                        Text([scale[0], scale[2], scale[4]].joined(separator: " · ")).font(numeral(15, .semibold))
                    }
                    if let range, m.panel != .takeTonality {
                        HarmonyButton(m: m, range: range, analysis: analysis)
                    }
                    Spacer(minLength: 0)
                    if let last = analysis.lastBass, let key = analysis.key {
                        Text("末组最低音").foregroundStyle(Ink.muted)
                        Text(key.labels[last]).font(numeral(14, .semibold))
                    }
                }
                .frame(height: 32)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Ink.soft, in: RoundedRectangle(cornerRadius: 13))
            TonalHistogram(result: analysis)
        }
    }

    private func practice(_ bars: ClosedRange<Int>) -> some View {
        let valid =
            m.stepIndex(at: Double((bars.lowerBound - 1) * m.lesson.meter))
            < m.stepIndex(at: Double(bars.upperBound * m.lesson.meter))
        return Action(valid ? "练这段" : "所选手休止", "repeat", 1, small: true) {
            m.style = .staff
            m.selectRange(bars.lowerBound, bars.upperBound)
        }
        .disabled(!valid || m.live || m.playing || m.mic.armed)
        .help("在五线谱中练习" + barLabel(bars))
    }
}

private struct TonalHistogram: View {
    let result: Tonality

    var body: some View {
        let labels = result.key?.labels ?? names
        let total = result.durations.reduce(0, +)
        let peak = result.durations.max() ?? 0
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("各音时值占比").font(.system(size: 14, weight: .semibold))
                Text("合并八度 · \(result.attacks) 次起音 · \(result.distinct) 种音")
                    .font(.system(size: 12)).foregroundStyle(Ink.muted)
                Spacer()
                if let key = result.key {
                    Text("主音 " + key.scale[0]).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.brand)
                }
            }
            GeometryReader { geo in
                let height = min(200, max(30, geo.size.height - 44))
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(0..<12, id: \.self) { pc in
                        let value = result.durations[pc]
                        let tonic = pc == result.key?.tonic
                        let percent = total > 0 ? 100 * value / total : 0
                        VStack(spacing: 5) {
                            Text(
                                value > 0
                                    ? (percent < 0.1
                                        ? "<0.1%"
                                        : (percent / 100).formatted(.percent.precision(.fractionLength(0...1))))
                                    : ""
                            )
                            .font(numeral(11, .medium)).foregroundStyle(tonic ? Ink.brand : Ink.muted).lineLimit(1)
                            .minimumScaleFactor(0.7)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(value == 0 ? Ink.edge : tonic ? Ink.brand : Ink.light)
                                .frame(
                                    width: min(32, geo.size.width / 19),
                                    height: peak > 0 ? max(2, height * value / peak) : 2)
                            Text(labels[pc]).font(numeral(13, tonic ? .bold : .medium))
                                .foregroundStyle(tonic ? Ink.brand : Ink.text)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel((tonic ? "主音 " : "") + labels[pc])
                        .accessibilityValue(String(format: "%.1f%%", percent))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }
}
