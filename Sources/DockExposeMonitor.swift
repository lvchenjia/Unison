import AppKit
import ApplicationServices

/// Observes the Dock's accessibility notifications for Mission Control,
/// App Exposé and Show Desktop. The notifications arrive when the gesture
/// begins, so a stationary panel can be closed before the overview appears.
final class DockExposeMonitor {
    var onEnterOverlay: (() -> Void)?

    private var observer: AXObserver?
    private let notifications = [
        "AXExposeShowDesktop",
        "AXExposeShowAllWindows",
        "AXExposeShowFrontWindows",
        "AXExposeExit",
    ]

    deinit {
        tearDown()
    }

    /// Requires Accessibility trust. Returns true when the observer is active.
    @discardableResult
    func startIfPossible() -> Bool {
        if observer != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        guard let dock = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.dock"
                || $0.executableURL?.path == "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"
        }), dock.processIdentifier > 0 else {
            return false
        }

        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            let monitor = Unmanaged<DockExposeMonitor>.fromOpaque(refcon).takeUnretainedValue()
            monitor.handle(notification as String)
        }
        guard AXObserverCreate(dock.processIdentifier, callback, &created) == .success,
              let created else {
            return false
        }

        let dockElement = AXUIElementCreateApplication(dock.processIdentifier)
        var subscribed = 0
        for name in notifications {
            let error = AXObserverAddNotification(created, dockElement, name as CFString,
                                                  Unmanaged.passUnretained(self).toOpaque())
            if error == .success { subscribed += 1 }
        }
        guard subscribed > 0 else { return false }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        return true
    }

    func tearDown() {
        guard let observer else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = nil
    }

    private func handle(_ notification: String) {
        switch notification {
        case "AXExposeShowDesktop", "AXExposeShowAllWindows", "AXExposeShowFrontWindows":
            onEnterOverlay?()
        default:
            break
        }
    }
}
