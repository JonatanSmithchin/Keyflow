import SwiftUI

extension Studio {
    fileprivate var visibleKeys: Set<Int> { held.union(lit).union(freeKeys) }
}

struct KeyMap {
    let size: CGSize
    let whites: [Int]
    let blacks: [Int]
    let width: Double
    init(_ size: CGSize, _ full: Bool) {
        self.init(size, full ? 36...96 : 48...77)
    }
    init(_ size: CGSize, _ range: ClosedRange<Int>) {
        self.size = size
        whites = range.filter { !isBlack($0) }
        blacks = range.filter { isBlack($0) }
        width = size.width / Double(whites.count)
    }
    func rect(_ p: Int) -> CGRect {
        let n = whites.filter { $0 < p }.count
        if isBlack(p) {
            return CGRect(
                x: Double(n) * width - width * 0.292, y: 0, width: width * 0.584, height: size.height * 0.607)
        }
        return CGRect(x: Double(n) * width + 0.7, y: 0, width: width - 1.4, height: size.height)
    }
    func key(_ point: CGPoint) -> Int? {
        blacks.first { rect($0).contains(point) } ?? whites.first { rect($0).contains(point) }
    }
}
struct Keyboard: View {
    @ObservedObject var m: Studio
    @State private var mouse: Int?
    var body: some View {
        GeometryReader { geo in
            let keys = KeyMap(geo.size, m.visibleKeyRange)
            let active = m.visibleKeys
            let following = m.page == .score && (m.practiceArmed || m.live || m.mic.armed)
            let next = Set(following ? m.needed.map(\.pitch) : [])
            let picked = m.freePlay ? nil : m.selected?.pitch
            Canvas { ctx, size in
                ctx.box(CGRect(origin: .zero, size: size), Ink.surface)
                for p in keys.whites + keys.blacks {
                    let r = keys.rect(p)
                    let x = r.midX
                    let black = isBlack(p)
                    let down = active.contains(p)
                    let want = next.contains(p) || picked == p
                    let c = m.handFor(p)
                    let accent = Ink.hand(c)
                    let path = Path(roundedRect: r, cornerRadius: black ? 4 : 5)
                    let top: Color =
                        down
                        ? (black ? Color(hex: 0x4437BC) : Ink.key(c))
                        : black
                            ? Color(hex: 0x171C2C)
                            : want ? (c == .left ? Ink.blueTint : Ink.soft) : Color(hex: 0xEBEDF5)
                    let low: Color =
                        down
                        ? accent
                        : black
                            ? (want ? accent : Color(hex: 0x30354C))
                            : want ? (c == .left ? Color(hex: 0xACE5FA) : Color(hex: 0xD3CCFF)) : .white
                    if black { ctx.box(r.offsetBy(dx: 1.1, dy: 2.6), .black.opacity(0.26), 5) }
                    ctx.fill(
                        path,
                        with: .linearGradient(
                            Gradient(stops: [
                                .init(color: top, location: 0), .init(color: low, location: black ? 0.9 : 0.45),
                                .init(color: low, location: 1),
                            ]), startPoint: .init(x: x, y: 0), endPoint: .init(x: x, y: r.maxY)))
                    if black {
                        ctx.line(r.minX + 3, r.maxY - 4, r.maxX - 3, r.maxY - 4, Color.white.opacity(0.17), 1.4)
                        ctx.line(r.minX + 1.4, r.minY + 4, r.minX + 1.4, r.maxY - 5, .white.opacity(0.08))
                    } else {
                        ctx.line(
                            r.minX + 2, r.maxY - 2, r.maxX - 2, r.maxY - 2, down ? accent : Color(hex: 0xD6D8E4), 3)
                    }
                    let label = m.mic.armed ? "" : keyName(p)
                    let tone: Color = down ? .white : want ? accent : black ? Ink.dim : Ink.muted
                    if !label.isEmpty && (!m.fullKeys || !black) {
                        ctx.label(
                            label, x: x, y: r.maxY - (black ? 15 : 13), size: m.fullKeys ? 10 : 13, color: tone,
                            weight: .semibold)
                    }
                    if (!black && p % 12 == 0) || (want || down) {
                        let y = black ? r.midY - 5 : r.maxY - min(r.height * 0.328, 40)
                        if r.width > 16 {
                            ctx.label(
                                pitchName(p), x: x, y: y, size: min(12, r.width * 0.49),
                                color: down ? .white : want || p == 60 || p == 48 ? accent : Ink.muted, weight: .bold)
                        }
                    }
                    if want && !down && !black {
                        ctx.box(CGRect(x: r.minX + 3, y: r.maxY - 6, width: r.width - 6, height: 4), accent, 2)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard !m.mic.armed else { return }
                        let n = keys.key(v.location)
                        if n != mouse {
                            if let old = mouse { m.keyUp(old) }
                            if let p = n { m.keyDown(p) }
                            mouse = n
                        }
                    }
                    .onEnded { _ in
                        if let p = mouse { m.keyUp(p) }
                        mouse = nil
                    }
            )
            .onDisappear { if let p = mouse { m.keyUp(p) } }
            .accessibilityLabel("屏幕琴键。左手 Z X C V B N M，右手 A S D F G H J K。")
        }
    }
}
struct KeyPanel: View {
    @ObservedObject var m: Studio
    @State private var showingRange = false
    var body: some View {
        let keys = m.visibleKeys
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "pianokeys").font(.system(size: 17, weight: .medium)).foregroundStyle(Ink.brand)
                if m.freePlay { Tag(text: "自由弹奏", color: Ink.green) }
                if !keys.isEmpty || !m.freePlay {
                    Text(keys.isEmpty ? "屏幕琴键" : keys.sorted().map { pitchName($0) }.joined(separator: "  "))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                }
                FineLine(vertical: true).frame(height: 14)
                if m.mic.armed {
                    Label("麦克风单音 · 按空格结束", systemImage: "mic.fill").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Ink.coral)
                } else {
                    HStack(spacing: 7) {
                        Circle().fill(Ink.blue).frame(width: 7, height: 7)
                        Text(m.page == .score ? "左手" : "低音区").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Ink.blue)
                        Text("Z X C V B N M").font(numeral(12, .bold)).tracking(0.7).foregroundStyle(Ink.muted)
                    }
                    HStack(spacing: 7) {
                        Circle().fill(Ink.brand).frame(width: 7, height: 7)
                        Text(m.page == .score ? "右手" : "高音区").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Ink.brand)
                        Text("A S D F G H J K").font(numeral(12, .bold)).tracking(0.7).foregroundStyle(Ink.muted)
                    }
                    .padding(.leading, 8)
                }
                Spacer()
                if m.fullKeys && m.fullKeyRange != 36...96 {
                    Button {
                        showingRange.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text("扩展音域")
                            Image(systemName: "info.circle")
                        }
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.brand)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Ink.soft, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(Pressed()).help("查看超出默认 61 键的音和小节")
                    .popover(isPresented: $showingRange, arrowEdge: .top) {
                        ExtendedNotes(bars: m.extendedBars)
                    }
                }
                if m.connected != nil {
                    if let v = m.lastVelocity {
                        Text("力度 \(v)").font(numeral(12, .semibold)).foregroundStyle(Ink.muted)
                    }
                    Tag(text: m.pedalDown ? "延音开" : "延音关", color: m.pedalDown ? Ink.green : Ink.muted)
                } else if m.page == .pulse {
                    Text("C4 分区 · 仅供参考").font(.system(size: 12)).foregroundStyle(Ink.muted)
                }
                Button {
                    m.fullKeys.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.left.and.right")
                        Text(m.fullKeys ? "放大中音区" : m.fullKeyRange == 36...96 ? "显示全部 61 键" : "显示扩展音域")
                    }
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted).padding(6)
                }
                .buttonStyle(Pressed())
            }
            .padding(.horizontal, 18).frame(height: 40)
            Keyboard(m: m).padding(.horizontal, 5).padding(.bottom, 6).padding(.top, 5)
                .background(Ink.surface, in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 9).padding(.bottom, 9)
        }
        .whitePanel()
    }
}

private struct ExtendedNotes: View {
    let bars: [(bar: Int, notes: String)]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("超出 61 键的音").font(.headline)
            Text("全曲有 \(bars.count) 个小节超出 C2–C7。可以点屏幕琴键补上，或使用覆盖这些音的 MIDI 琴键。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(bars, id: \.bar) { item in
                        HStack(alignment: .firstTextBaseline) {
                            Text("第 \(item.bar) 小节").foregroundStyle(.secondary)
                                .frame(minWidth: 70, alignment: .leading)
                            Text(item.notes).fontWeight(.medium)
                            Spacer(minLength: 0)
                        }
                        .font(.callout)
                    }
                }
            }
            .frame(maxHeight: 190).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(width: 305)
    }
}
