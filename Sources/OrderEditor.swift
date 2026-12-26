import SwiftUI

/// Used in both the import draft and the saved score. The popover owns a
/// scratch value, so closing it or pressing Escape never changes the order.
struct OrderControl: View {
    let lesson: Lesson
    var compact = false
    var draft = false
    var focusBar: ((Int) -> Void)?
    let apply: (PlayOrder?) throws -> Void
    @State private var open = false
    var body: some View {
        let active = lesson.playOrder != nil
        let count = lesson.navigation?.count ?? 0
        let label = active ? "自定顺序" : count == 0 ? "播放顺序" : "顺序 · \(count)"
        Action(compact ? "" : label, active ? "arrow.triangle.branch" : "list.number", active ? 3 : 0, small: true) {
            open = true
        }
        .accessibilityLabel(label)
        .help("播放顺序 · " + (lesson.playOrder?.label ?? "按谱从头到尾") + " · 检查反复和跳转")
        .popover(isPresented: $open) {
            OrderForm(lesson: lesson, draft: draft, focusBar: focusBar, apply: apply, close: { open = false })
        }
    }
}

struct OrderForm: View {
    let lesson: Lesson
    var draft: Bool
    var focusBar: ((Int) -> Void)?
    let apply: (PlayOrder?) throws -> Void
    let close: () -> Void
    @State private var input = ""
    @State private var error = ""
    @State private var suggestion: PlayOrder?
    @State private var custom = false
    private var preview: PlayOrder? { try? PlayOrder(text: input, bars: lesson.bars) }
    private func set(_ value: PlayOrder?) {
        custom = value != nil
        input = value?.label ?? ""
        error = ""
    }
    private func accept() {
        do {
            let order = custom ? try PlayOrder(text: input, bars: lesson.bars).checked(for: lesson) : nil
            try apply(order)
            close()
        } catch { self.error = error.localizedDescription }
    }
    var body: some View {
        let marks = lesson.navigation ?? []
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("播放顺序").font(.system(size: 18, weight: .bold))
                Spacer()
                Text("原谱 \(lesson.bars) 小节").foregroundStyle(Ink.muted).font(numeral(12, .semibold))
            }
            Picker("播放顺序", selection: $custom) {
                Text("从头到尾").tag(false)
                Text("自定小节").tag(true)
            }
            .labelsHidden().pickerStyle(.segmented)
            if !marks.isEmpty {
                HStack {
                    Text("识别到的反复与跳转").font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    if let suggestion {
                        Button("填入建议顺序") { set(suggestion) }.buttonStyle(.link)
                    } else {
                        Text("请手动核对").foregroundStyle(Ink.ochre)
                    }
                }
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                            HStack(spacing: 10) {
                                Text("第 \(mark.bar) 小节").font(numeral(12, .medium))
                                    .frame(width: 80, alignment: .leading)
                                Text(mark.label).foregroundStyle(Ink.text)
                                Spacer(minLength: 3)
                                if let focusBar {
                                    Button("查看") {
                                        close()
                                        focusBar(mark.bar)
                                    }
                                    .buttonStyle(.link)
                                }
                            }
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(Ink.bg, in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }
                .frame(height: min(122, 31 * Double(marks.count)))
            }
            if custom {
                VStack(alignment: .leading, spacing: 7) {
                    TextField("例如 1–8, 1–6, 9–16", text: $input, axis: .vertical)
                        .font(numeral(14, .medium)).textFieldStyle(.plain)
                        .lineLimit(1...3).padding(10)
                        .background(Ink.bg, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Ink.edge))
                        .onChange(of: input) { _, _ in error = "" }
                    if let preview {
                        Text("按输入顺序播放，共 \(preview.count) 小节").foregroundStyle(Ink.brand)
                    } else {
                        Text("用逗号分开，可以重复同一小节或一整段。").foregroundStyle(Ink.muted)
                    }
                }
            } else {
                Text("按原谱逐小节演奏，忽略反复和跳转。").foregroundStyle(Ink.muted)
            }
            if !error.isEmpty { Text(error).foregroundStyle(Ink.coral).fixedSize(horizontal: false, vertical: true) }
            FineLine()
            Text("仅用于全曲示范和 MIDI 导出。选段、跟练和单小节试听仍按原谱。")
                .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("取消", action: close).buttonStyle(.plain)
                Spacer()
                Action(draft ? "应用到校对稿" : "保存顺序", "checkmark", 1, small: true, action: accept)
            }
        }
        .padding(20).frame(width: 390).foregroundStyle(Ink.text).font(.system(size: 13))
        .onAppear {
            set(lesson.playOrder)
            suggestion = lesson.suggestedOrder
        }
    }
}
