import AppKit

/// Menu-bar sound icon. Mirrors ControlCenter's `SpeakerVolumeImageView`:
/// - muted or volume < 0.001: `speaker.slash.fill`
/// - < 0.333: `speaker.wave.3.fill` at variableValue 0.01
/// - < 0.667: same symbol at 0.34
/// - otherwise: same symbol at 1.0
/// Stage changes cross-fade linearly (0.20s fade-in; old icon fades out after
/// a 0.10s delay), matching the asymmetric opacity transition used by the
/// system view.
private final class StageImageView: NSImageView {
    var stage = 0
}

final class StatusIconView: NSView {
    private static let fadeDuration: TimeInterval = 0.20
    private static let removalDelay: TimeInterval = 0.10

    private var currentStage: Int?
    private var currentImageView: NSImageView?
    private var generation = 0
    private var tintedCache: [String: NSImage] = [:]
    private var renderedIsDark: Bool?

    var onClick: (() -> Void)?
    var onRightClick: (() -> Void)?

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            onRightClick?()
        } else {
            onClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }

    private var isDark: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func baseImage(for stage: Int) -> NSImage? {
        let name: String
        let variable: Double
        switch stage {
        case 0:
            name = "speaker.slash.fill"
            variable = 0
        case 1:
            name = "speaker.wave.3.fill"
            variable = 0.01
        case 2:
            name = "speaker.wave.3.fill"
            variable = 0.34
        default:
            name = "speaker.wave.3.fill"
            variable = 1.0
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        return NSImage(systemSymbolName: name,
                       variableValue: CGFloat(variable),
                       accessibilityDescription: "声音")?
            .withSymbolConfiguration(configuration)
    }

    private func tintedImage(for stage: Int) -> NSImage? {
        let key = "\(stage)-\(isDark ? "dark" : "light")"
        if let cached = tintedCache[key] { return cached }
        guard let base = baseImage(for: stage) else { return nil }
        let size = base.size
        let image = NSImage(size: size)
        image.lockFocus()
        base.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
        (isDark ? NSColor.white : NSColor.black).set()
        NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
        image.unlockFocus()
        tintedCache[key] = image
        return image
    }

    private func makeImageView(stage: Int) -> NSImageView? {
        guard let image = tintedImage(for: stage) else { return nil }
        let imageView = StageImageView(frame: bounds)
        imageView.stage = stage
        imageView.autoresizingMask = [.width, .height]
        imageView.image = image
        imageView.imageScaling = .scaleNone
        imageView.imageAlignment = .alignCenter
        imageView.wantsLayer = true
        return imageView
    }

    func setStage(_ stage: Int, animated: Bool = true) {
        guard currentStage != stage else { return }
        let oldView = currentImageView
        for view in subviews where view !== oldView {
            view.removeFromSuperview()
        }
        currentStage = stage
        generation &+= 1
        let currentGeneration = generation

        guard let newView = makeImageView(stage: stage) else {
            oldView?.removeFromSuperview()
            currentImageView = nil
            return
        }
        currentImageView = newView

        guard animated, let oldView, oldView.superview === self else {
            oldView?.removeFromSuperview()
            newView.alphaValue = 1
            addSubview(newView)
            return
        }

        newView.alphaValue = 0
        addSubview(newView)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .linear)
            newView.animator().alphaValue = 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.removalDelay) { [weak self, weak oldView] in
            guard let self, let oldView, self.generation == currentGeneration, oldView.superview === self else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = Self.fadeDuration
                context.timingFunction = CAMediaTimingFunction(name: .linear)
                oldView.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak oldView] in
                guard let self, self.generation == currentGeneration else { return }
                oldView?.removeFromSuperview()
            })
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // NSStatusItem cycles appearances on its replicants while updating the
        // status-bar window. Do not add/remove subviews here: changing the view
        // hierarchy invalidates the status bar again and creates an endless
        // _updateReplicants loop. Just retint the existing image views in place.
        let dark = isDark
        guard renderedIsDark != dark else { return }
        renderedIsDark = dark
        for case let imageView as StageImageView in subviews {
            imageView.image = tintedImage(for: imageView.stage)
        }
    }
}
