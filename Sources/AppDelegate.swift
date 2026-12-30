import AppKit
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = VolumeModel()
    private let keyTap = VolumeKeyTap()

    private var statusItem: NSStatusItem!
    private var panelController: SoundPanelController!
    private var settingsController: SettingsWindowController!

    private var hud: HUDWindow?
    private var hudIdleWork: DispatchWorkItem?

    private var permissionTimer: Timer?
    private var activationObserver: NSObjectProtocol?

    private var cachedStatusImages: [Int: NSImage] = [:]
    private var lastStatusIconKey = -1
    private var lastToolTip: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()
        panelController = SoundPanelController(model: model, statusItem: statusItem)
        settingsController = SettingsWindowController(model: model)

        model.onStateChange = { [weak self] in self?.modelDidChange() }
        model.onShowHUD = { [weak self] level, muted in self?.showHUD(level: level, muted: muted) }
        keyTap.onKey = { [weak self] key, down, modifiers in
            self?.model.handleMediaKey(key, down: down, modifiers: modifiers) ?? false
        }

        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                   object: NSApp,
                                                                   queue: .main) { [weak self] _ in
            self?.refreshPermission()
        }

        refreshStatusItem()
        refreshPermission()

        if model.volumeKeysEnabled && !AXIsProcessTrusted() && !model.didAutoPrompt {
            model.didAutoPrompt = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, !AXIsProcessTrusted() else { return }
                self.model.requestAccessibilityPrompt()
            }
        }

        let arguments = ProcessInfo.processInfo.arguments
        let wantsPanel = arguments.contains("--show-panel")
            || ProcessInfo.processInfo.environment["MULTIVOL_SHOW_PANEL"] == "1"
        if wantsPanel {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.panelController.show()
            }
        }
        if arguments.contains("--show-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.settingsController.show()
            }
        }
        if arguments.contains("--show-hud") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.showHUD(level: 0.5625, muted: false)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        permissionTimer = nil
        hudIdleWork?.cancel()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        keyTap.stop()
        hud?.hideImmediately()
        panelController?.hideImmediately()
        settingsController?.close()
    }

    private func modelDidChange() {
        refreshStatusItem()
        panelController?.refresh()
        settingsController?.refresh()
        applyPermission(trusted: model.accessibilityTrusted)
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
        let level = model.activeSliderValue
        let iconKey: Int
        if level <= 0.0001 {
            iconKey = 0
        } else if level < 0.4 {
            iconKey = 1
        } else if level < 0.7 {
            iconKey = 2
        } else {
            iconKey = 3
        }

        if lastStatusIconKey != iconKey {
            let image: NSImage?
            if iconKey == 0 {
                image = NSImage(systemSymbolName: "speaker.slash.fill",
                                variableValue: 0,
                                accessibilityDescription: "声音")
            } else {
                let variable: Double
                switch iconKey {
                case 1: variable = 0.2
                case 2: variable = 0.5
                default: variable = 0.8
                }
                image = cachedStatusImages[iconKey] ?? {
                    let created = NSImage(systemSymbolName: "speaker.wave.3.fill",
                                          variableValue: CGFloat(variable),
                                          accessibilityDescription: "声音")
                    created?.isTemplate = true
                    if let created { cachedStatusImages[iconKey] = created }
                    return created
                }()
            }
            image?.isTemplate = true
            button.image = image
            lastStatusIconKey = iconKey
        }

        let tooltip: String
        if let output = model.activeOutput {
            tooltip = "MultiVol · \(output.name) · \(Int((level * 100).rounded()))%"
        } else {
            tooltip = "MultiVol · 声音"
        }
        if tooltip != lastToolTip {
            button.toolTip = tooltip
            lastToolTip = tooltip
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) ?? false)
        if isRightClick {
            showContextMenu()
        } else {
            panelController.toggle()
        }
    }

    // MARK: - Right-click menu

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
        panelController.hide()
        defer { statusItem.menu = nil }
        statusItem.menu = makeContextMenu()
        button.performClick(nil)
    }

    @objc private func openSettingsWindow(_ sender: Any?) {
        panelController.hide()
        settingsController.show()
    }

    @objc private func quitApp(_ sender: Any?) {
        NSApp.terminate(nil)
    }

    // MARK: - HUD

    private func showHUD(level: Double, muted: Bool) {
        let hud: HUDWindow
        if let existing = self.hud {
            hud = existing
        } else {
            let created = HUDWindow()
            created.onHidden = { [weak self] in self?.scheduleHUDRelease() }
            self.hud = created
            hud = created
        }
        hudIdleWork?.cancel()
        hudIdleWork = nil
        hud.show(level: level, muted: muted)
    }

    private func scheduleHUDRelease() {
        hudIdleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let hud = self.hud, !hud.isShowing else { return }
            self.hud = nil
        }
        hudIdleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
    }

    // MARK: - Accessibility permission

    private func refreshPermission() {
        applyPermission(trusted: AXIsProcessTrusted())
    }

    private func applyPermission(trusted: Bool) {
        let shouldRun = model.volumeKeysEnabled && trusted
        if shouldRun && !keyTap.isRunning {
            _ = keyTap.start()
        } else if !shouldRun && keyTap.isRunning {
            keyTap.stop()
        }
        model.updatePermission(trusted: trusted, tapRunning: keyTap.isRunning)
        syncPermissionTimer(trusted: trusted)
    }

    private func syncPermissionTimer(trusted: Bool) {
        let needsPolling = model.volumeKeysEnabled && !trusted
        if needsPolling {
            if permissionTimer == nil {
                let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                    self?.refreshPermission()
                }
                timer.tolerance = 0.25
                RunLoop.main.add(timer, forMode: .common)
                permissionTimer = timer
            }
        } else {
            permissionTimer?.invalidate()
            permissionTimer = nil
        }
    }
}
