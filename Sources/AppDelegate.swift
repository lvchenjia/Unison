import AppKit
import ApplicationServices
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = VolumeModel()
    private let keyTap = VolumeKeyTap()

    private var statusItem: NSStatusItem!
    private var panel: MenuPanel!
    private var hostingView: NSHostingView<PopoverView>!
    private var settingsWindow: NSWindow?
    private var hud: HUDWindow!

    private var modelObserver: AnyCancellable?
    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        hud = HUDWindow()
        setupStatusItem()
        setupPanel()

        model.onStateChange = { [weak self] in self?.refreshStatusItem() }
        model.onShowHUD = { [weak self] level, muted in self?.hud.show(level: level, muted: muted) }
        keyTap.onKey = { [weak self] key, down, modifiers in
            self?.model.handleMediaKey(key, down: down, modifiers: modifiers) ?? false
        }

        pollPermission()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.pollPermission() }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer

        if model.volumeKeysEnabled && !AXIsProcessTrusted() && !model.didAutoPrompt {
            model.didAutoPrompt = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, !AXIsProcessTrusted() else { return }
                self.model.requestAccessibilityPrompt()
            }
        }

        refreshStatusItem()

        // Debug hook: allow opening the panel without clicking the status item.
        let wantsPanel = ProcessInfo.processInfo.arguments.contains("--show-panel")
            || ProcessInfo.processInfo.environment["MULTIVOL_SHOW_PANEL"] == "1"
        if wantsPanel {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.showPanel()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        keyTap.stop()
        hud.hideImmediately()
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        panel?.orderOut(nil)
        settingsWindow?.close()
    }

    // MARK: - Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel("MultiVol 音量")
        }
        statusItem = item
        refreshStatusItem()
    }

    private func refreshStatusItem() {
        guard let button = statusItem?.button else { return }
        // Control Center's sound menu-bar item: a variable-value
        // speaker.wave.3.fill symbol. Inactive waves stay visible in light gray;
        // waves up to the current volume are drawn solid (thresholds 0 / 0.4 / 0.7).
        let level = model.activeSliderValue
        let image: NSImage?
        if level <= 0.0001 {
            image = NSImage(systemSymbolName: "speaker.slash.fill",
                            variableValue: 0,
                            accessibilityDescription: "声音")
        } else {
            image = NSImage(systemSymbolName: "speaker.wave.3.fill",
                            variableValue: CGFloat(level),
                            accessibilityDescription: "声音")
        }
        image?.isTemplate = true
        button.image = image

        if let output = model.activeOutput {
            let percent = Int((level * 100).rounded())
            button.toolTip = "MultiVol · \(output.name) · \(percent)%"
        } else {
            button.toolTip = "MultiVol · 声音"
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) ?? false)
        if isRightClick {
            showContextMenu()
        } else {
            togglePanel()
        }
    }

    // MARK: - Right-click menu (app settings)

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        let settings = NSMenuItem(title: "设置…", action: #selector(openSettingsWindow(_:)), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 MultiVol", action: #selector(quitApp(_:)), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    private func showContextMenu() {
        guard let button = statusItem.button else { return }
        hidePanel()
        defer { statusItem.menu = nil }
        statusItem.menu = makeContextMenu()
        button.performClick(nil)
    }

    @objc private func quitApp(_ sender: Any?) {
        NSApp.terminate(nil)
    }

    // MARK: - Settings window

    @objc private func openSettingsWindow(_ sender: Any?) {
        hidePanel()
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: model))
            hosting.sizingOptions = [.preferredContentSize]
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered,
                                  defer: false)
            window.title = "MultiVol 设置"
            window.isReleasedWhenClosed = false
            window.contentViewController = hosting
            window.center()
            window.setFrameAutosaveName("MultiVolSettingsWindow")
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Arrow-less menu panel

    private func setupPanel() {
        let initial = NSRect(x: 0, y: 0, width: 298, height: 264)

        let effect = NSVisualEffectView(frame: initial)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 5
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]

        let hosting = NSHostingView(rootView: PopoverView(model: model))
        hosting.frame = initial
        hosting.autoresizingMask = [.width, .height]
        hostingView = hosting

        let container = NSView(frame: initial)
        container.wantsLayer = true
        container.addSubview(effect)
        container.addSubview(hosting)

        let panel = MenuPanel(contentRect: initial)
        panel.contentView = container
        self.panel = panel

        // SwiftUI content can change height (device list changes, errors, ...).
        modelObserver = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizePanelToFit() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.resizePanelToFit()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, self.panel.isVisible else { return event } // Esc
            self.hidePanel()
            return nil
        }

        // Close on any click outside the panel (including other apps' menu bar items).
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.hidePanel()
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            let statusWindow = self.statusItem.button?.window
            if event.window !== self.panel && event.window !== statusWindow {
                self.hidePanel()
            }
            return event
        }

        // Hide when the app loses focus, like a system menu.
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                               object: NSApp,
                                                               queue: .main) { [weak self] _ in
            self?.hidePanel()
        }
    }

    /// Keeps the panel sized to the SwiftUI content, anchored at its top-right
    /// corner so it grows downward.
    private func resizePanelToFit() {
        guard let hostingView, let container = panel?.contentView else { return }
        hostingView.layoutSubtreeIfNeeded()
        let fit = hostingView.fittingSize
        guard fit.width > 1, fit.height > 1 else { return }
        let size = NSSize(width: ceil(fit.width), height: ceil(fit.height))
        let old = panel.frame
        if abs(old.width - size.width) < 0.5 && abs(old.height - size.height) < 0.5 { return }
        let newFrame = NSRect(x: old.maxX - size.width,
                              y: old.maxY - size.height,
                              width: size.width,
                              height: size.height)
        panel.setFrame(newFrame, display: true)
        container.frame = NSRect(origin: .zero, size: size)
        hostingView.frame = NSRect(origin: .zero, size: size)
        if panel.isVisible { positionPanel() }
    }

    private func positionPanel() {
        guard let button = statusItem.button, let buttonWindow = button.window else { return }
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let size = panel.frame.size
        let screen = buttonWindow.screen ?? NSScreen.main
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = screen?.visibleFrame ?? frame
        var x = buttonRect.maxX - size.width
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        // Flush against the bottom edge of the menu bar (no gap below the icon).
        let menuBarHeight = max(0, frame.maxY - visible.maxY)
        let fallbackTop = frame.maxY - (menuBarHeight > 1 ? menuBarHeight : 24)
        let top = min(buttonRect.minY, fallbackTop)
        panel.setFrameOrigin(NSPoint(x: x, y: top - size.height))
    }

    private func togglePanel() {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        resizePanelToFit()
        positionPanel()
        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    private func hidePanel() {
        panel.orderOut(nil)
    }

    // MARK: - Accessibility permission

    private func pollPermission() {
        let trusted = AXIsProcessTrusted()
        if trusted && !keyTap.isRunning {
            _ = keyTap.start()
        } else if !trusted && keyTap.isRunning {
            keyTap.stop()
        }
        model.updatePermission(trusted: trusted, tapRunning: keyTap.isRunning)
    }
}
