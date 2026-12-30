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
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered,
                                  defer: false)
            window.title = "MultiVol 设置"
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("MultiVolSettingsWindow")
            self.window = window
            self.settingsView = view
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)
    }

    func refresh() {
        settingsView?.refresh()
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        settingsView = nil
    }
}
