import AppKit

/// Hosts the AppKit settings view. The window and view are released on close.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: VolumeModel
    private var window: NSWindow?
    private var settingsView: SettingsView?

    init(model: VolumeModel) {
        self.model = model
    }

    func show() {
        if window == nil {
            let view = SettingsView(model: model)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 640),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered,
                                  defer: false)
            window.title = "MultiVol 设置"
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.delegate = self
            self.window = window
            self.settingsView = view
            view.layoutSubtreeIfNeeded()
            let height = view.preferredHeight
            window.setContentSize(NSSize(width: 420, height: height))
            window.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)
        // The autosaved frame can override the requested height on first show;
        // apply the content height after ordering front.
        resizeToFitContent()
    }

    func refresh() {
        settingsView?.refresh()
        resizeToFitContent()
    }

    private func resizeToFitContent() {
        guard let window, let view = settingsView else { return }
        let screenHeight = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let targetHeight = min(view.preferredHeight, max(240, screenHeight - 60))
        if abs(window.contentLayoutRect.height - targetHeight) > 0.5 {
            let top = window.frame.maxY
            window.setContentSize(NSSize(width: 420, height: targetHeight))
            window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
            view.frame = NSRect(x: 0, y: 0, width: 420, height: targetHeight)
        }
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        settingsView = nil
    }
}
