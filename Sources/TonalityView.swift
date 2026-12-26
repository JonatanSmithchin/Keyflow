import SwiftUI

private enum TonalitySource: String {
    case score = "全曲"
    case passage = "练习选段"
    case take = "本次演奏"
}

private struct TonalityResults {
    let score: ScoreTonality?
    let selection: ClosedRange<Int>?
    let take: Tonality?

    var sources: [TonalitySource] {
        var result = [TonalitySource]()
        if let score {
            result.append(.score)
            if let selection, selection != score.bars { result.append(.passage) }
        }
        if take != nil { result.append(.take) }
        return result
    }
}

private func barLabel(_ range: ClosedRange<Int>) -> String {
    range.count == 1 ? "第 \(range.lowerBound) 小节" : "第 \(range.lowerBound)–\(range.upperBound) 小节"
}

struct TonalityPanel: View {
    @ObservedObject var m: Studio
    let fromReport: Bool
    @State private var results: TonalityResults?
    @State private var source: TonalitySource?
    @State private var passage: ClosedRange<Int>?

    var body: some View {
        Group {
            if let results {
                let choices = results.sources
                let initial: TonalitySource =
                    fromReport && results.take != nil
                    ? .take
                    : choices.contains(.passage) ? .passage : .score
                let current = source ?? initial
                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 12) {
                        if choices.count > 1 {
                            Segment(titles: choices.map(\.rawValue), current: choices.firstIndex(of: current) ?? 0) {
                                source = choices[$0]
                                passage = nil
                            }
                        } else {
                            Tag(text: passage == nil ? current.rawValue : "分段")
                        }
                        Spacer()
                        if current == .take {
                            Text(m.hits.first?.acoustic == true ? "麦克风估算 · 单音" : "实弹音高")
                        } else {
                            Text(m.lesson.title).fontWeight(.semibold).truncationMode(.middle)
                            if let score = results.score {
                                let range = passage ?? (current == .passage ? results.selection : nil) ?? score.bars
                                Text(barLabel(range) + " · 全部声部").fixedSize()
                            }
                        }
                    }
                    .lineLimit(1).font(.system(size: 13)).foregroundStyle(Ink.muted)
                    if current == .take, let result = results.take {
                        TonalityDetail(result: result, performed: true)
                        Text("按实弹音高和持键时长估计，保留错音，忽略踏板和 Mac 发声移调。单手练习的结果可能与全曲不同。")
                            .font(.system(size: 12)).foregroundStyle(Ink.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let score = results.score {
                        scoreView(score, within: current == .passage ? results.selection ?? score.bars : score.bars)
                    }
                }
            } else {
                ProgressView("正在分析调性…").frame(maxWidth: .infinity, minHeight: 240)
            }
        }
        .task {
            // Snapshot on entry, off the performance clock. Closing the panel
            // discards the index, including when a score is later corrected.
            let lesson = m.page == .score ? m.lesson : nil
            let notes = lesson == nil ? nil : m.performanceNotes
            let selection = lesson == nil ? nil : m.startBar...m.endBar
            let hits = m.mode == .review ? m.hits : []
            let value =
                await Task.detached(priority: .userInitiated) {
                    TonalityResults(
                        score: lesson.map { ScoreTonality($0, notes: notes) }, selection: selection,
                        take: hits.isEmpty ? nil : Tonality.performance(hits))
                }
                .value
            if !Task.isCancelled { results = value }
        }
    }

    @ViewBuilder private func scoreView(_ index: ScoreTonality, within bounds: ClosedRange<Int>) -> some View {
        let range = passage ?? bounds
        let windows = index.passages(in: bounds)
        TonalityDetail(result: index.analyze(range), performed: false)
        SignatureLine(score: index, range: range)
        if windows.count > 1 {
            FineLine()
            HStack(spacing: 10) {
                Text("分段估计").font(.system(size: 14, weight: .semibold))
                Text("共 \(windows.count) 段，每段最多 4 小节。局部变化不一定是转调。").font(.system(size: 12)).foregroundStyle(Ink.muted)
                Spacer()
                if let passage {
                    Action("看整体", "arrow.uturn.backward", 4, small: true) { self.passage = nil }
                    let valid =
                        m.stepIndex(at: Double((passage.lowerBound - 1) * index.meter))
                        < m.stepIndex(at: Double(passage.upperBound * index.meter))
                    Action(valid ? "练这段" : "所选手休止", "repeat", 1, small: true) {
                        m.selectRange(passage.lowerBound, passage.upperBound)
                    }
                    .disabled(!valid)
                } else {
                    Text(windows.count > 8 ? "滚动浏览 · 点选查看" : "点选查看详情").font(.system(size: 12))
                        .foregroundStyle(Ink.muted)
                }
            }
            .frame(height: 28)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(windows, id: \.self) { window in
                        let result = index.analyze(window)
                        let selected = passage == window
                        Button {
                            passage = selected ? nil : window
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(barLabel(window)).font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Ink.muted)
                                HStack(spacing: 4) {
                                    Text(result.key?.name ?? result.strength.rawValue)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(selected ? Ink.brand : Ink.text)
                                    if result.strength == .tentative {
                                        Text("待确认").font(.system(size: 11)).foregroundStyle(Ink.ochre)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
                            .frame(height: 54)
                            .background(selected ? Ink.soft : Ink.bg, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Ink.brand : .clear))
                        }
                        .buttonStyle(Pressed()).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .frame(height: windows.count <= 4 ? 54 : 116)
            .id(bounds)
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
        HStack(spacing: 10) {
            Label("起始调号  " + name(score.signature(at: range.lowerBound)), systemImage: "music.note.list")
                .fontWeight(.medium)
            if let first = changes.first {
                Text(position(first))
                if changes.count > 1 {
                    Menu("共 \(changes.count) 处变化") {
                        ForEach(changes.indices, id: \.self) { i in Text(position(changes[i])) }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }
            Spacer()
            Text("根据时值分布和首尾低音估计，调号辅助音名拼写。")
        }
        .font(.system(size: 12)).foregroundStyle(Ink.muted)
    }
}

private struct TonalityDetail: View {
    let result: Tonality
    let performed: Bool

    var body: some View {
        HStack(spacing: 22) {
            if let key = result.key {
                let scale = key.scale
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Text(key.name).font(.system(size: 26, weight: .bold))
                        Tag(text: result.strength.rawValue, color: result.strength == .clear ? Ink.green : Ink.ochre)
                    }
                    if result.strength == .tentative, let alternative = result.candidates.dropFirst().first {
                        Text("另一个可能是 " + alternative.name)
                    } else {
                        Text("关系调  " + key.relative.name)
                    }
                }
                .frame(width: 210, alignment: .leading)
                FineLine(vertical: true).frame(height: 55)
                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: 14) {
                        Text(key.minor ? "自然小调" : "自然大调").foregroundStyle(Ink.muted)
                        ForEach(scale.indices, id: \.self) { i in
                            Text(scale[i]).font(numeral(17, .semibold))
                                .foregroundStyle(i == 0 ? Ink.brand : Ink.text).frame(minWidth: 30)
                        }
                    }
                    HStack(spacing: 14) {
                        Text("主和弦").foregroundStyle(Ink.muted)
                        Text([scale[0], scale[2], scale[4]].joined(separator: "   ·   ")).font(numeral(15, .semibold))
                        if let last = result.lastBass {
                            Text("末组最低音").foregroundStyle(Ink.muted).padding(.leading, 16)
                            Text(key.labels[last]).font(numeral(15, .semibold))
                        }
                    }
                }
            } else {
                Image(systemName: "music.quarternote.3").font(.system(size: 26)).foregroundStyle(Ink.brand)
                VStack(alignment: .leading, spacing: 8) {
                    Text(result.strength.rawValue).font(.system(size: 19, weight: .bold))
                    Text(
                        result.strength == .insufficient
                            ? "至少需要 4 组起音和 4 种不同的音（合并八度）。" + (performed ? "试着再弹一个完整乐句。" : "可以扩大选段再看。")
                            : "几种调性很接近，或音高分布较均匀。试试单独分析有明确收尾的乐句。"
                    )
                    .foregroundStyle(Ink.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13)).padding(.horizontal, 20).frame(height: 100)
        .background(Ink.soft, in: RoundedRectangle(cornerRadius: 14))
        TonalHistogram(result: result)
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
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<12, id: \.self) { pc in
                    let value = result.durations[pc]
                    let tonic = pc == result.key?.tonic
                    let percent = total > 0 ? 100 * value / total : 0
                    VStack(spacing: 5) {
                        Text(
                            value > 0
                                ? (percent < 0.1
                                    ? "<0.1%" : (percent / 100).formatted(.percent.precision(.fractionLength(0...1))))
                                : ""
                        )
                        .font(numeral(11, .medium)).foregroundStyle(tonic ? Ink.brand : Ink.muted)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(value == 0 ? Ink.edge : tonic ? Ink.brand : Ink.light)
                            .frame(width: 27, height: peak > 0 ? max(2, 48 * value / peak) : 2)
                        Text(labels[pc]).font(numeral(13, tonic ? .bold : .medium))
                            .foregroundStyle(tonic ? Ink.brand : Ink.text)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel((tonic ? "主音 " : "") + labels[pc])
                    .accessibilityValue(String(format: "%.1f%%", percent))
                }
            }
        }
    }
}
