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

    private var statusIconView: StatusIconView?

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
            button.setAccessibilityLabel("Unison 音量")
            // NSStatusBarButton collapses to zero height without an image/title.
            // Keep an empty 22×22 image as a size placeholder and draw the live
            // animated icon in the subview below.
            let placeholder = NSImage(size: NSSize(width: 22, height: 22))
            placeholder.isTemplate = true
            button.image = placeholder
            let icon = StatusIconView(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
            icon.autoresizingMask = [.width, .height]
            icon.onClick = { [weak self] in self?.panelController.toggle() }
            icon.onRightClick = { [weak self] in self?.showContextMenu() }
            button.addSubview(icon)
            statusIconView = icon
        }
        statusItem = item
        refreshStatusItem()
    }

    private func refreshStatusItem() {
        guard statusItem?.button != nil else { return }
        let level = model.activeSliderValue
        // Same thresholds as ControlCenter's SpeakerVolumeImageView:
        // < 0.001 slash; < 0.333 one wave; < 0.667 two waves; otherwise three.
        let stage: Int
        if level < 0.001 {
            stage = 0
        } else if level < 0.333 {
            stage = 1
        } else if level < 0.667 {
            stage = 2
        } else {
            stage = 3
        }
        statusIconView?.setStage(stage, animated: true)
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
        let quit = NSMenuItem(title: "退出 Unison", action: #selector(quitApp(_:)), keyEquivalent: "q")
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
        if trusted { panelController?.accessibilityChanged(trusted: true) }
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
