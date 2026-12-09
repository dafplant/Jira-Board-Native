import AppKit
import SwiftUI

/// Opens issue windows as native tabs of the window the request came from.
/// `openWindow` can't say "as a tab", so the opener notes its window here and the
/// new issue window joins it as a tab once it appears (see `TabJoiner`).
@MainActor
enum IssueTabs {
    private static var pending: (host: NSWindow, at: Date)?

    static func open(_ key: String, with openWindow: OpenWindowAction) {
        if let host = NSApp.keyWindow { pending = (host, .now) }
        openWindow(id: "issue", value: key)
    }

    /// Opens the backlog as a tab of the current window (the board, usually).
    static func openBacklog(with openWindow: OpenWindowAction) {
        if let host = NSApp.keyWindow { pending = (host, .now) }
        openWindow(id: "backlog")
    }

    /// Called by a newly shown issue or backlog window. Only a request from the last second counts:
    /// `openWindow` brings an already open window forward instead of making a new one.
    fileprivate static func join(_ window: NSWindow) {
        defer { pending = nil }
        guard let (host, at) = pending, Date.now.timeIntervalSince(at) < 1,
              host !== window, host.isVisible, window.tabbedWindows?.contains(host) != true else { return }
        host.addTabbedWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)
    }
}

/// Put in an issue window's view tree so the window can join a pending tab request.
struct TabJoiner: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { IssueTabs.join(window) }
        }
    }
}
