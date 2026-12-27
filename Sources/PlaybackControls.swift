import SwiftUI

private func playbackTime(_ t: Double, fine: Bool) -> String {
    guard fine else { return timeLabel(t) }
    let tenths = Int((max(0, t) * 10).rounded())
    return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
}

/// The full 32-point row accepts clicks and drags. Time and bar labels occupy
/// fixed widths so crossing a minute or a bar never moves the target.
struct SeekTrack: View {
    @ObservedObject var m: Studio
    var compact = false
    @State private var hover: Double?
    private let inset: CGFloat = 8
    private var detail: Bool { compact || m.until < 60 }
    private var readout: CGFloat { detail ? 57 : m.until >= 6000 ? 60 : 48 }
    var body: some View {
        HStack(spacing: compact ? 4 : 8) {
            Text(playbackTime(m.progress, fine: detail)).foregroundStyle(Ink.brand)
                .frame(width: readout, alignment: .trailing)
            GeometryReader { geo in
                let width = max(geo.size.width - 2 * inset, 1)
                let total = max(m.until, 0.001)
                let x = width * cap(m.progress / total, 0, 1)
                let dragging = m.motion.dragging
                let position = dragging ? m.progress : hover
                let hot = position != nil
                let rail: CGFloat = hot ? 8 : 6
                let knob: CGFloat = hot ? 16 : 14
                let at: (CGFloat) -> Double = { cap(($0 - inset) / width, 0, 1) * total }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: 0xD4D7E7)).frame(width: width, height: rail)
                    if let position, !dragging {
                        Capsule().fill(Ink.light.opacity(0.65)).frame(width: width * position / total, height: rail)
                    }
                    Capsule().fill(Ink.brand).frame(width: x, height: rail)
                    if m.barTimes.count > 1 {
                        Canvas { ctx, size in
                            let every = max(1, Int(ceil(Double(m.barTimes.count) * 12 / width)))
                            for i in stride(from: every, to: m.barTimes.count, by: every) {
                                let point = width * m.barTimes[i] / total
                                ctx.line(point, 0, point, rail, .white.opacity(0.87), 1.5)
                            }
                        }
                        .frame(width: width, height: rail).clipShape(Capsule())
                    }
                    Circle().fill(Ink.brand).frame(width: knob, height: knob)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .shadow(color: Ink.brand.opacity(0.24), radius: 2, y: 1)
                        .offset(x: x - knob / 2)
                    if let t = position {
                        let tipWidth = min(width, compact ? 76 : 150)
                        let place = cap(width * t / total, tipWidth / 2, width - tipWidth / 2)
                        let label = compact ? "" : "第 \(m.playbackBar(at: t)) 小节  ·  "
                        Text(label + playbackTime(t, fine: true))
                            .font(numeral(12, .semibold)).foregroundStyle(.white).fixedSize()
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Ink.surface, in: RoundedRectangle(cornerRadius: 7))
                            .shadow(color: Ink.surface.opacity(0.15), radius: 4, y: 2)
                            .frame(width: tipWidth)
                            .offset(x: place - tipWidth / 2, y: m.readingScore && !compact ? 29 : -29)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: width, height: 32, alignment: .leading)
                .padding(.horizontal, inset).contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): hover = at(point.x)
                    case .ended: hover = nil
                    }
                }
                .overlay {
                    SeekPointer(
                        change: { x in m.dragPlayback(to: at(x)) },
                        finish: {
                            m.finishPlaybackDrag()
                            hover = nil
                        }
                    )
                    .accessibilityHidden(true)
                }
            }
            .frame(minWidth: compact ? 72 : 136, maxWidth: .infinity, minHeight: 32, maxHeight: 32)
            Text(playbackTime(m.until, fine: detail)).foregroundStyle(Ink.muted)
                .frame(width: readout, alignment: .leading)
        }
        .font(numeral(compact ? 12 : 14, .semibold)).monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("试听进度")
        .accessibilityValue(
            "第 \(m.playbackBar(at: m.progress)) 小节，\(playbackTime(m.progress, fine: true))，共 \(playbackTime(m.until, fine: true))"
        )
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: m.skipPlayback(1)
            case .decrement: m.skipPlayback(-1)
            @unknown default: break
            }
        }
    }
}

struct PlaybackControls: View {
    @ObservedObject var m: Studio
    var compact = false
    var hideTitle = false
    var stop: () -> Void
    private var playLabel: String { m.paused ? (m.progress >= m.until ? "从头播放" : "继续") : "暂停" }
    private func jumpLabel(_ sign: Int) -> String {
        if m.jumpsByBar { return sign < 0 ? "上一小节" : "下一小节" }
        return (sign < 0 ? "后退 " : "前进 ") + (m.skipSeconds < 1 ? "0.5 秒" : "5 秒")
    }
    private func skip(_ sign: Int) -> some View {
        let label = jumpLabel(sign)
        return Action("", sign < 0 ? "backward.end.fill" : "forward.end.fill", 4, small: true) {
            m.skipPlayback(sign)
        }
        .disabled(sign > 0 && m.jumpsByBar && m.playbackVisit + 1 >= m.barTimes.count)
        .help(label + (sign < 0 ? " · ←" : " · →")).accessibilityLabel(label)
    }
    var body: some View {
        HStack(spacing: compact ? 7 : 10) {
            if !compact && !hideTitle {
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.page == .score ? m.lesson.title : "节奏跟随")
                        .font(.system(size: 18, weight: .bold)).lineLimit(1).truncationMode(.middle)
                    Text(
                        m.mode == .demo
                            ? m.hands.rawValue + (m.rowDemo == nil ? "示范" : "单行示范")
                            : m.example ? "跟拍示例" : "演奏回放"
                    )
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
                }
                .frame(minWidth: 88, maxWidth: 167, alignment: .leading)
            }
            HStack(spacing: 3) {
                if !compact { skip(-1) }
                Action("", m.paused ? "play.fill" : "pause.fill", 1, small: compact) {
                    m.togglePause()
                }
                .help(playLabel + " · 空格").accessibilityLabel(playLabel)
                if !compact { skip(1) }
            }
            SeekTrack(m: m, compact: compact)
            if !compact {
                Text("第 \(m.playbackBar(at: m.progress)) 小节")
                    .font(numeral(13, .semibold)).foregroundStyle(Ink.brand)
                    .frame(width: 86).monospacedDigit()
            }
            Action(compact ? "" : "停止", "stop.fill", compact ? 3 : 0, small: compact, action: stop)
                .help("停止试听 · Esc").accessibilityLabel("停止试听")
        }
    }
}

// A native drag target keeps the mouse captured outside the rail. A window
// configured as movable by its background must never move during scrubbing.
private struct SeekPointer: NSViewRepresentable {
    let change: (CGFloat) -> Void
    let finish: () -> Void
    final class Track: NSView {
        var change: (CGFloat) -> Void = { _ in }
        var finish: () -> Void = {}
        private var tracking = false
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            tracking = true
            mouseDragged(with: event)
        }
        override func mouseDragged(with event: NSEvent) {
            if tracking { change(convert(event.locationInWindow, from: nil).x) }
        }
        override func mouseUp(with event: NSEvent) {
            guard tracking else { return }
            mouseDragged(with: event)
            tracking = false
            finish()
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    }
    func makeNSView(context: Context) -> Track { Track() }
    func updateNSView(_ view: Track, context: Context) {
        view.change = change
        view.finish = finish
    }
}
