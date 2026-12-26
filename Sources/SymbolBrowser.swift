import SwiftUI

struct SymbolBrowser: View {
    let index: SymbolIndex
    let pick: (SymbolIndex.Entry) -> Void
    @State private var kind: SymbolIndex.Category?
    @State private var filter = ""
    @State private var hand = Hand.both
    var body: some View {
        let selected = kind ?? index.initial
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = (index.entries[selected] ?? [])
            .filter { item in
                (item.hand == nil || hand == .both || hand == item.hand) && item.matches(query)
            }
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 4) {
                ForEach(SymbolIndex.Category.allCases, id: \.self) { entry in
                    let count = index.entries[entry]?.count ?? 0
                    Button {
                        kind = entry
                        filter = ""
                        if entry == .pedal { hand = .both }
                    } label: {
                        HStack(spacing: 5) {
                            Text(entry.rawValue)
                                .font(.system(size: 13, weight: selected == entry ? .semibold : .regular))
                            Spacer(minLength: 2)
                            Text("\(count)").font(numeral(12, .medium))
                        }
                        .padding(.horizontal, 10).frame(height: 30)
                        .foregroundStyle(
                            entry == selected ? Ink.brand : count == 0 ? Ink.muted.opacity(0.72) : Ink.text
                        )
                        .background(entry == selected ? Ink.soft : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12).frame(width: 168)
            FineLine(vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("记号索引").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    if selected != .pedal {
                        Segment(titles: ["双手", "右手", "左手"], current: hand == .both ? 0 : (hand == .right ? 1 : 2)) {
                            hand = $0 == 0 ? .both : $0 == 1 ? .right : .left
                        }
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    TextField("小节号、音名或记号", text: $filter).textFieldStyle(.plain)
                        .font(.system(size: 13)).foregroundStyle(Ink.text)
                    if !filter.isEmpty {
                        Button {
                            filter = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                    }
                    Text("\(visible.count) 项").font(numeral(12, .medium))
                }
                .foregroundStyle(Ink.muted).padding(.horizontal, 10).frame(height: 31)
                .background(Ink.bg, in: RoundedRectangle(cornerRadius: 8))
                if visible.isEmpty {
                    Text((index.entries[selected] ?? []).isEmpty ? "电子谱里没有这类记号" : "没有匹配项，试试其他音名或手别")
                        .foregroundStyle(Ink.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(visible) { item in
                                Button {
                                    pick(item)
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(item.position).font(numeral(12, .medium)).foregroundStyle(Ink.muted)
                                        if let h = item.hand { Tag(text: h.rawValue, color: Ink.hand(h)) }
                                        Text(item.title).font(.system(size: 13, weight: .medium))
                                            .lineLimit(1).minimumScaleFactor(0.84)
                                        Spacer(minLength: 1)
                                        Image(systemName: "chevron.right").font(.system(size: 10))
                                            .foregroundStyle(Ink.muted)
                                    }
                                    .padding(.horizontal, 6).frame(height: 31).contentShape(Rectangle())
                                }
                                .buttonStyle(Pressed())
                            }
                        }
                    }
                    .id(selected.rawValue + query + hand.rawValue)
                }
                Text(selected.hint).font(.system(size: 12)).foregroundStyle(Ink.muted).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
        }
        .foregroundStyle(Ink.text).frame(width: 554, height: 364).background(.white)
    }
}
