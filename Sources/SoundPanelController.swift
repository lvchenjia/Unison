import AppKit

/// Owns the sound panel window. The panel and its view hierarchy are created on
/// first use and released after a short idle period to keep the steady-state
/// footprint small.
final class SoundPanelController {
    private let model: VolumeModel
    private weak var statusItem: NSStatusItem?

    private var panel: MenuPanel?
    private var effect: NSVisualEffectView?
    private var content: SoundPanelView?
    private var releaseWork: DispatchWorkItem?
    private var hideGeneration = 0
    private var isHiding = false

    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private let dockExposeMonitor = DockExposeMonitor()

    private static let releaseDelay: TimeInterval = 15

    init(model: VolumeModel, statusItem: NSStatusItem?) {
        self.model = model
        self.statusItem = statusItem
        installMonitors()
        // Exposé / Show Desktop: system menus are removed immediately rather than
        // fading, because the overview animation already covers the transition.
        dockExposeMonitor.onEnterOverlay = { [weak self] in self?.hideImmediately() }
        _ = dockExposeMonitor.startIfPossible()
    }

    deinit {
        releaseWork?.cancel()
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        panel?.orderOut(nil)
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// Called when Accessibility trust becomes available; Dock AX notifications
    /// can only be subscribed after that.
    func accessibilityChanged(trusted: Bool) {
        if trusted { _ = dockExposeMonitor.startIfPossible() }
    }

    // MARK: - Monitors

    private func installMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, self.isVisible else { return event }
            self.hide()
            return nil
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.hide()
        }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible else { return event }
            let statusWindow = self.statusItem?.button?.window
            if event.window !== panel && event.window !== statusWindow {
                self.hide()
            }
            return event
        }

        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                               object: NSApp,
                                                               queue: .main) { [weak self] _ in
            self?.hide()
        }
    }

    // MARK: - Panel lifecycle

    private func ensurePanel() {
        guard panel == nil else { return }

        let showSubdeviceSliders = model.activeOutputIsMultiOutput && !model.subdevices.isEmpty
        let layout = SoundPanelLayout(showSubdeviceSliders: showSubdeviceSliders,
                                      subdeviceControllable: model.subdevices.map(\.controllable),
                                      outputCount: model.outputDevices.count)
        let initial = NSRect(x: 0, y: 0, width: layout.width, height: layout.height)

        let effect = NSVisualEffectView(frame: initial)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        // Clip both the backdrop material and the content with a stretchable
        // rounded mask; layer.cornerRadius on an NSVisualEffectView does not
        // clip the behind-window material reliably.
        let mask = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: 5, left: 5, bottom: 5, right: 5)
        mask.resizingMode = .stretch
        effect.maskImage = mask

        let content = SoundPanelView(model: model)
        content.frame = initial
        content.autoresizingMask = [.width, .height]
        content.onLayoutChanged = { [weak self] in
            self?.resizeToContent()
        }
        effect.addSubview(content)

        let panel = MenuPanel(contentRect: initial)
        panel.contentView = effect
        self.panel = panel
        self.effect = effect
        self.content = content
    }

    private func scheduleRelease() {
        releaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel, !panel.isVisible else { return }
            panel.orderOut(nil)
            panel.contentView = nil
            self.panel = nil
            self.effect = nil
            self.content = nil
        }
        releaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.releaseDelay, execute: work)
    }

    private func resizeToContent() {
        guard let panel, let content else { return }
        let size = NSSize(width: content.layout.width, height: content.layout.height)
        let old = panel.frame
        if abs(old.width - size.width) < 0.5 && abs(old.height - size.height) < 0.5 { return }
        let newFrame = NSRect(x: old.maxX - size.width, y: old.maxY - size.height,
                              width: size.width, height: size.height)
        panel.setFrame(newFrame, display: true)
        effect?.frame = NSRect(origin: .zero, size: size)
        content.frame = NSRect(origin: .zero, size: size)
        if panel.isVisible { position() }
    }

    private func position() {
        guard let panel, let button = statusItem?.button, let buttonWindow = button.window else { return }
        let size = panel.frame.size
        let screen = buttonWindow.screen ?? NSScreen.main
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = screen?.visibleFrame ?? frame
        // Prefer aligning the panel's leading edge with the menu-bar item's
        // clickable region and opening to the right. If it does not fit, align
        // the panel's trailing edge with the clickable region's trailing edge
        // so it opens to the left (two clean anchor modes, no arbitrary clamp).
        let clickable = buttonWindow.frame
        var x = clickable.minX
        if x + size.width > visible.maxX - 8 {
            x = clickable.maxX - size.width
        }
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        // Flush against the bottom edge of the menu bar (no gap below the icon).
        let menuBarHeight = max(0, frame.maxY - visible.maxY)
        let top = menuBarHeight > 1 ? visible.maxY : min(clickable.minY, frame.maxY)
        panel.setFrameOrigin(NSPoint(x: x, y: top - size.height))
    }

    // MARK: - Public API

    func refresh() {
        guard let content, let panel else { return }
        content.update(from: model)
        let target = NSSize(width: content.layout.width, height: content.layout.height)
        if abs(panel.frame.width - target.width) > 0.5 || abs(panel.frame.height - target.height) > 0.5 {
            resizeToContent()
        }
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        _ = dockExposeMonitor.startIfPossible()
        ensurePanel()
        guard let panel, let content else { return }
        releaseWork?.cancel()
        hideGeneration &+= 1
        isHiding = false
        content.update(from: model)

        let target = NSSize(width: content.layout.width, height: content.layout.height)
        if abs(panel.frame.width - target.width) > 0.5 || abs(panel.frame.height - target.height) > 0.5 {
            let old = panel.frame
            panel.setFrame(NSRect(x: old.maxX - target.width, y: old.maxY - target.height,
                                  width: target.width, height: target.height), display: true)
            effect?.frame = NSRect(origin: .zero, size: target)
            content.frame = NSRect(origin: .zero, size: target)
        }

        position()
        NSApp.activate(ignoringOtherApps: true)
        if panel.isVisible {
            // Re-shown while the fade-out is still in flight: cancel it without blinking.
            panel.alphaValue = 1
            panel.makeKey()
            return
        }
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    func hide() {
        guard let panel, panel.isVisible, !isHiding else { return }
        isHiding = true
        hideGeneration &+= 1
        let generation = hideGeneration
        releaseWork?.cancel()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.hideGeneration == generation else { return }
            self.isHiding = false
            panel.orderOut(nil)
            self.scheduleRelease()
        })
    }

    func hideImmediately() {
        hideGeneration &+= 1
        isHiding = false
        releaseWork?.cancel()
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        scheduleRelease()
    }
}
