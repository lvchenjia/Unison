import AppKit

/// Borderless, arrow-less replacement for NSPopover: a rounded panel that
/// drops down flush below the menu bar item, like Control Center panels.
final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        // .stationary keeps the panel in place during Exposé / Show Desktop
        // (the hot-corner desktop preview) instead of being moved offscreen.
        collectionBehavior = [.stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        isMovableByWindowBackground = false
        animationBehavior = .utilityWindow
        isReleasedWhenClosed = false
    }
}
