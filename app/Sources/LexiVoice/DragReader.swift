import AppKit
import LexiVoiceCore

/// "Read on drag": while LexiVoice is on, selecting text in any app with the mouse (drag, double or
/// triple click) reads that selection aloud. Only the selection is read, and only after the user made it.
@MainActor
final class DragReader {
    var isEnabled: () -> Bool = { false }
    var onSelection: (String, SelectionReader.Selection) -> Void = { _, _ in }

    private var monitors: [Any] = []
    private var downAt: CGPoint = .zero
    private var trigger = SelectionTrigger()
    private var pending: Task<Void, Never>?

    func start() {
        guard monitors.isEmpty else { return }
        // Global monitors see events sent to other apps only, so clicks in LexiVoice's own windows are ignored.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] e in
            let p = NSEvent.mouseLocation
            MainActor.assumeIsolated { self?.downAt = p }
            _ = e
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] e in
            let p = NSEvent.mouseLocation
            let clicks = e.clickCount
            MainActor.assumeIsolated { self?.mouseUp(at: p, clickCount: clicks) }
        }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func mouseUp(at p: CGPoint, clickCount: Int) {
        guard isEnabled(), trigger.gesture(down: downAt, up: p, clickCount: clickCount) != .none else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            // Let the app finish updating its selection (and a triple click arrive after a double).
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, let self else { return }
            // Accessibility only: never simulate ⌘C on every drag (it would touch the clipboard).
            guard let sel = await SelectionReader.current(allowCopyFallback: false) else { return }
            guard let text = self.trigger.accept(sel.text, bundleID: sel.source.bundleID) else { return }
            self.onSelection(text, sel)
        }
    }
}
