import SwiftUI

struct RowDemoButton: View {
    @ObservedObject var m: Studio
    let index: Int
    @State private var hover = false

    var body: some View {
        if m.canDemoRow, let bars = m.barsForRow(index) {
            let active = m.rowDemo?.bars == bars
            let title = active ? "停止本行示范" : "只听这一行"
            Button {
                m.toggleRowDemo(index)
            } label: {
                Image(systemName: active ? "stop.fill" : "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .offset(x: active ? 0 : 1)
                    .foregroundStyle(active || hover ? .white : Ink.brand)
                    .frame(width: 26, height: 26)
                    .background(active || hover ? Ink.brand : Ink.soft, in: Circle())
                    .frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(Pressed()).onHover { hover = $0 }
            .help("\(title) · 第 \(bars.label) 小节")
            .accessibilityLabel("\(title)，第 \(bars.label) 小节")
        }
    }
}

struct ScorePages: View {
    @ObservedObject var m: Studio
    var body: some View {
        GeometryReader { geo in
            let rows = max(1, Int(ceil(Double(m.lesson.bars) / Double(m.measuresPerRow))))
            let visible = m.rowsOnScreen(total: rows, automatic: Int(geo.size.height / (m.labels ? 116.0 : 106.0)))
            let height = min(252.0, Double(geo.size.height) / Double(visible))
            let line = (m.nowBar - 1) / m.measuresPerRow
            let top = m.viewportTop(line: line, rows: rows, visible: visible)
            let base = Array(repeating: height, count: visible)
            let heights =
                m.readingScore && m.enlargeCurrentRow
                ? ReadingLayout.enlarging(base, at: line - top, limit: 252, minimum: m.labels ? 102 : 96)
                : base
            VStack(spacing: 0) {
                ForEach(top..<(top + visible), id: \.self) { i in
                    let first = i * m.measuresPerRow
                    let count = min(m.measuresPerRow, m.lesson.bars - first)
                    GrandStaff(m: m, beginBar: first, count: count).padding(.leading, 42)
                        .padding(.trailing, rows > visible ? 31 : 12)
                        .frame(height: heights[i - top])
                        .overlay(alignment: .leading) { RowDemoButton(m: m, index: i).padding(.leading, 6) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .trailing) {
                if rows > visible {
                    VStack(spacing: 5) {
                        nav("chevron.up", enabled: top > 0) { m.manualTop = top - 1 }
                        GeometryReader { bar in
                            let per = bar.size.height / Double(rows)
                            Capsule().fill(Ink.edge.opacity(0.6)).frame(width: 4)
                                .overlay(alignment: .top) {
                                    Capsule().fill(Ink.light).frame(width: 4, height: per * Double(visible))
                                        .offset(y: per * Double(top))
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { d in
                                            m.manualTop = cap(
                                                Int(d.location.y / max(per, 0.5)) - visible / 2, 0, rows - visible)
                                        })
                        }
                        .frame(width: 24)
                        nav("chevron.down", enabled: top + visible < rows) { m.manualTop = top + 1 }
                    }
                    .padding(.vertical, 8).padding(.trailing, 4)
                }
            }
            .onAppear { m.setViewport(visible) }
            .onChange(of: visible) { _, size in m.setViewport(size) }
            .onChange(of: line) { _, _ in if m.playing || m.live { m.manualTop = nil } }
            .onChange(of: m.scrollRequest) { _, _ in m.manualTop = nil }
            .onChange(of: m.measuresPerRow) { _, _ in m.manualTop = nil }
        }
    }
    func nav(_ icon: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold))
                .foregroundStyle(enabled ? Ink.brand : Ink.muted.opacity(0.45))
                .frame(width: 23, height: 24).background(Ink.bg, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(Pressed()).disabled(!enabled)
    }
}
struct RangePanel: View {
    @ObservedObject var m: Studio
    @State var first: Int
    @State var last: Int
    @State private var awaitingEnd = false
    var body: some View {
        let count = m.lesson.bars
        let valid = m.steps.contains {
            $0.beat >= Double((first - 1) * m.lesson.meter) && $0.beat < Double(last * m.lesson.meter)
        }
        HStack {
            Text("第 \(first) 至 \(last) 小节").font(numeral(19))
            Tag(text: "共 \(last-first+1) 小节")
            Spacer()
            Action("全选", "rectangle.stack", 3, small: true) {
                first = 1
                last = count
                awaitingEnd = false
            }
        }
        Text(awaitingEnd ? "点另一个小节作为终点，或直接应用单小节。" : "先点起始小节，再点结束小节。也可以从后往前选。")
            .font(.system(size: 13)).foregroundStyle(Ink.muted)
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 8) {
                ForEach(1...count, id: \.self) { b in
                    let inside = b >= first && b <= last
                    Button {
                        if awaitingEnd {
                            let x = first
                            first = min(x, b)
                            last = max(x, b)
                            awaitingEnd = false
                        } else {
                            first = b
                            last = b
                            awaitingEnd = true
                        }
                    } label: {
                        Text("\(b)").font(numeral(15, .semibold)).frame(maxWidth: .infinity).frame(height: 39)
                            .foregroundStyle(inside ? .white : Ink.text)
                            .background(inside ? Ink.brand : Ink.bg, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(Pressed())
                }
            }
        }
        .frame(height: min(268, CGFloat((count + 7) / 8) * 48))
        HStack {
            SwitchControl(label: "循环示范", value: $m.repeatDemo)
            if !valid { Text("这段没有所选手的音符").foregroundStyle(Ink.coral).font(.caption) }
            Spacer()
            Action("应用范围", "checkmark", 1) {
                if first == 1 && last == count { m.selectRange(nil) } else { m.selectRange(first, last) }
            }
            .disabled(!valid)
        }
    }
}
