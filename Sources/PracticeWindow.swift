import AppKit
import QuartzCore
import SwiftUI

@MainActor final class PracticeWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let studio: Studio
    private var transitionSize: NSSize?

    init(studio: Studio) {
        self.studio = studio
        let visible = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        let w = min(1290, max(968, visible.width * 0.9))
        let h = min(860, max(665, visible.height * 0.92))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: w, height: h),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        super.init()
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.title = "键间 · Keyflow"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 950, height: 650)
        window.delegate = self
        studio.micInForeground = { [weak window] in NSApp.isActive && window?.isKeyWindow == true }
        window.backgroundColor = .white
        let host = NSHostingView(rootView: Room(m: studio))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        window.contentView = host
    }

    // AppKit captures the destination of its full-screen transition during
    // the resize. Waiting for the next SwiftUI pass can leave the previous
    // frame at the lower-left corner of the expanded window.
    func windowWillEnterFullScreen(_ notification: Notification) { beginTransition() }
    func windowWillExitFullScreen(_ notification: Notification) { beginTransition() }
    func windowDidResize(_ notification: Notification) { renderTransitionSize() }
    func windowDidEnterFullScreen(_ notification: Notification) { endTransition() }
    func windowDidExitFullScreen(_ notification: Notification) { endTransition() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { endTransition() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { endTransition() }

    private func beginTransition() {
        transitionSize = window.contentView?.bounds.size
    }

    private func renderTransitionSize() {
        guard let previous = transitionSize, let host = window.contentView, host.bounds.size != previous else {
            return
        }
        transitionSize = host.bounds.size
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        CATransaction.flush()
    }

    private func endTransition() {
        renderTransitionSize()
        transitionSize = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        if studio.harmonyActive { studio.clearHarmonyInput() }
        studio.lostMicFocus()
        for p in studio.held.subtracting(studio.playedOnMIDI).union(studio.freeLocalKeys) { studio.keyUp(p) }
    }
}
