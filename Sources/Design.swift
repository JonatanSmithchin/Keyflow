import SwiftUI

extension Color {
    init(hex: UInt32, _ a: Double = 1) {
        self.init(
            .sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255, opacity: a)
    }
}
enum Ink {
    static let bg = Color(hex: 0xF2F3F9)
    static let text = Color(hex: 0x1D2338)
    static let muted = Color(hex: 0x69708B)
    static let edge = Color(hex: 0xE2E4EF)
    static let brand = Color(hex: 0x614CE9)
    static let soft = Color(hex: 0xEFEDFF)
    static let surface = Color(hex: 0x21263E)
    static let dim = Color(hex: 0xACB4D3)
    static let light = Color(hex: 0xBAAFFF)
    static let mint = Color(hex: 0x6AE1C4)
    static let early = Color(hex: 0xFFB16E)
    static let late = Color(hex: 0xFF8195)
    static let green = Color(hex: 0x007A6C)
    static let coral = Color(hex: 0xBD425A)
    static let ochre = Color(hex: 0xA45713)
    static func dot(_ h: Hit, light: Bool = false) -> Color {
        if h.pitchMiss { return light ? coral : late }
        if h.error == nil { return light ? brand : Self.light }
        return h.kind < 0 ? (light ? ochre : early) : h.kind > 0 ? (light ? coral : late) : (light ? green : mint)
    }
}
func numeral(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
    .system(size: size, weight: weight, design: .rounded).monospacedDigit()
}
struct Logo: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(hex: 0x866CFF), Ink.brand], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
            HStack(alignment: .bottom, spacing: 3.3) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(.white).frame(width: 4.3, height: [13, 22, 16][i]).offset(y: [-3, 0, -1][i])
                }
            }
            .rotationEffect(.degrees(13))
            Circle().fill(Ink.mint).frame(width: 5, height: 5).offset(x: 10, y: -10)
        }
        .frame(width: 36, height: 36)
    }
}
struct Pressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.73 : 1)
    }
}
struct Action: View {
    var label: String
    var icon: String
    var theme = 0
    var compact = false
    var action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    init(_ label: String, _ icon: String = "", _ theme: Int = 0, small: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.icon = icon
        self.theme = theme
        self.compact = small
        self.action = action
    }
    var body: some View {
        let fill: Color =
            theme == 1 ? Ink.brand : theme == 2 ? Ink.coral : theme == 3 ? Ink.soft : theme == 4 ? .clear : .white
        let fg: Color = theme == 1 || theme == 2 ? .white : theme == 3 ? Ink.brand : Ink.text
        Button(action: action) {
            HStack(spacing: 7) {
                if !icon.isEmpty { Image(systemName: icon).font(.system(size: compact ? 12 : 14, weight: .semibold)) }
                if !label.isEmpty {
                    Text(label).font(.system(size: compact ? 13 : 14, weight: .semibold)).lineLimit(1)
                }
            }
            .padding(.horizontal, label.isEmpty ? 0 : compact ? 12 : 16)
            .frame(width: label.isEmpty ? (compact ? 32 : 39) : nil, height: compact ? 32 : 39)
            .background(RoundedRectangle(cornerRadius: compact ? 8 : 11).fill(fill))
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 8 : 11)
                    .stroke(theme == 0 ? Ink.edge : Color.clear, lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 8 : 11)
                    .fill(hover ? (theme == 1 ? .white.opacity(0.12) : Ink.brand.opacity(0.055)) : .clear)
            )
            .foregroundStyle(fg).opacity(enabled ? 1 : 0.5)
            .shadow(color: theme == 1 ? Ink.brand.opacity(0.18) : .clear, radius: 5, y: 3)
        }
        .buttonStyle(Pressed()).onHover { hover = $0 }
    }
}
struct FineLine: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(Ink.edge).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}
struct Tag: View {
    let text: String
    var color = Ink.brand
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(color).background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
    }
}
struct Segment: View {
    let titles: [String]
    let current: Int
    var compact = false
    var set: (Int) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(titles.indices, id: \.self) { i in
                Button {
                    set(i)
                } label: {
                    Text(titles[i]).font(.system(size: 13, weight: .semibold)).fixedSize()
                        .foregroundStyle(current == i ? Ink.brand : Ink.muted)
                        .frame(minWidth: compact ? 30 : 37).padding(.horizontal, compact ? 5 : 10).frame(height: 29)
                        .background(
                            RoundedRectangle(cornerRadius: 7).fill(current == i ? .white : Color.clear)
                                .shadow(color: .black.opacity(current == i ? 0.09 : 0), radius: 2, y: 1))
                }
                .buttonStyle(Pressed())
            }
        }
        .padding(3).background(Ink.bg, in: RoundedRectangle(cornerRadius: 10))
    }
}
struct Metric: View {
    let value, unit, caption: String
    var color = Ink.text
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(caption).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(value).font(numeral(27)).foregroundStyle(color)
                Text(unit).font(numeral(13, .medium)).foregroundStyle(Ink.muted)
            }
        }
        .fixedSize()
    }
}
extension View {
    func whitePanel(radius: CGFloat = 17) -> some View {
        background(Color.white, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Ink.edge, lineWidth: 1))
            .shadow(color: Ink.surface.opacity(0.035), radius: 9, y: 5)
    }
}
extension GraphicsContext {
    func label(
        _ string: String, x: CGFloat, y: CGFloat, size: CGFloat = 12, color: Color = Ink.dim,
        weight: Font.Weight = .medium, anchor: UnitPoint = .center, rounded: Bool = true
    ) {
        let text = Text(string)
            .font(.system(size: size, weight: weight, design: rounded ? .rounded : .default).monospacedDigit())
            .foregroundColor(color)
        draw(text, at: CGPoint(x: x, y: y), anchor: anchor)
    }
    func line(
        _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ c: Color, _ w: CGFloat = 1, dash: [CGFloat] = []
    ) {
        var path = Path()
        path.move(to: .init(x: x1, y: y1))
        path.addLine(to: .init(x: x2, y: y2))
        stroke(path, with: .color(c), style: StrokeStyle(lineWidth: w, lineCap: .round, dash: dash))
    }
    func box(_ rect: CGRect, _ color: Color, _ r: CGFloat = 0) {
        fill(Path(roundedRect: rect, cornerRadius: r), with: .color(color))
    }
    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
        fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
    }
}

struct SwitchControl: View {
    var label: String
    @Binding var value: Bool
    var body: some View {
        Button {
            value.toggle()
        } label: {
            HStack(spacing: 7) {
                Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.text)
                Capsule().fill(value ? Ink.brand : Color(hex: 0xD7DAE6)).frame(width: 32, height: 19)
                    .overlay(Circle().fill(.white).frame(width: 15, height: 15).offset(x: value ? 6.5 : -6.5))
            }
        }
        .buttonStyle(Pressed()).accessibilityValue(value ? "开启" : "关闭")
    }
}
struct LevelBar: View {
    var value: Double
    var body: some View {
        GeometryReader { geo in
            Capsule().fill(Ink.edge)
                .overlay(alignment: .leading) {
                    Capsule().fill(Ink.brand).frame(width: geo.size.width * cap(value, 0, 1))
                }
        }
        .frame(height: 6)
    }
}
