import AppKit

/// First SF Symbol that exists on this system.
func availableSymbol(_ candidates: [String], fallback: String) -> String {
    for name in candidates where NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
        return name
    }
    return fallback
}

/// Exact AX frame for a view, in the top-left-origin screen coordinates used by AX.
/// NSControl/NSTextField default frames include a 1pt alignment-ring expansion.
func exactAccessibilityFrame(for view: NSView) -> NSRect? {
    guard let window = view.window else { return nil }
    let inWindow = view.convert(view.bounds, to: nil)
    return window.convertToScreen(inWindow)
}

/// AppKit replica of ControlCenter's private `CapsuleSlider`.
/// Geometry and resources come from the reverse-engineering notes in
/// `docs/系统逆向分析.md`: 40pt total height around a 22pt capsule, white fill
/// capsule inset by 1pt, 40pt knob image (20pt circle plus baked shadow).
final class CapsuleSliderView: NSControl {
    var onValueChanged: ((Double) -> Void)?
    var onEditingChanged: ((Bool) -> Void)?

    var sliderLabel: String = "音量"
    var sliderIdentifier: String?

    var symbolName: String? {
        didSet {
            guard oldValue != symbolName else { return }
            needsDisplay = true
        }
    }

    private(set) var value: Double = 0
    private(set) var isDragging = false

    let metrics: CapsuleSliderMetrics

    private var tintedIconCache: [String: NSImage] = [:]

    private static let knobImage = CapsuleSliderView.loadAsset("slider-knob", size: NSSize(width: 40, height: 40))
    private static let knobPressedImage = CapsuleSliderView.loadAsset("slider-knob-pressed", size: NSSize(width: 40, height: 40))

    init(metrics: CapsuleSliderMetrics = .soundPanel,
         label: String,
         symbolName: String? = nil,
         accessibilityID: String? = nil) {
        self.metrics = metrics
        self.sliderLabel = label
        self.symbolName = symbolName
        self.sliderIdentifier = accessibilityID
        super.init(frame: NSRect(x: 0, y: 0, width: 270, height: metrics.totalHeight))
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(label)
        if let accessibilityID { setAccessibilityIdentifier(accessibilityID) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    func setValue(_ newValue: Double) {
        let clamped = min(max(newValue, 0), 1)
        guard abs(clamped - value) > 0.00001 else { return }
        value = clamped
        needsDisplay = true
    }

    private static func loadAsset(_ name: String, size: NSSize) -> NSImage? {
        var url = Bundle.main.url(forResource: name, withExtension: "png")
        if url == nil {
            let dev = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Desktop/Unison/Sources/Assets/\(name).png")
            if FileManager.default.fileExists(atPath: dev.path) { url = dev }
        }
        guard let url, let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data) else { return nil }
        rep.size = size
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    private var isDarkAppearance: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tintedIconCache.removeAll()
        needsDisplay = true
    }

    private func tintedIcon(named name: String) -> NSImage? {
        let key = "\(name)-\(isDarkAppearance ? "dark" : "light")"
        if let cached = tintedIconCache[key] { return cached }
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        let color = isDarkAppearance ? NSColor(white: 0.50, alpha: 1) : NSColor(white: 0.72, alpha: 1)
        let size = base.size
        let tinted = NSImage(size: size)
        tinted.lockFocus()
        base.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
        color.set()
        NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
        tinted.unlockFocus()
        tintedIconCache[key] = tinted
        return tinted
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        let width = bounds.width
        let capsuleHeight = metrics.capsuleHeight
        let capsuleTop = metrics.capsuleTop
        let capsuleRect = CGRect(x: 0, y: capsuleTop, width: width, height: capsuleHeight)
        let showsKnob = isEnabled && Self.knobImage != nil

        if showsKnob {
            NSColor.labelColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: capsuleRect, xRadius: capsuleHeight / 2, yRadius: capsuleHeight / 2).fill()

            let fillRect = capsuleRect.insetBy(dx: 1, dy: 1)
            let clipRight = max(metrics.knobCenterX(value: value, width: width), 1)
            context.saveGraphicsState()
            NSBezierPath(rect: CGRect(x: 1, y: fillRect.minY,
                                      width: max(clipRight - 1, 0), height: fillRect.height)).addClip()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: fillRect, xRadius: fillRect.height / 2, yRadius: fillRect.height / 2).fill()
            context.restoreGraphicsState()

            if !isDarkAppearance {
                let outlineRect = capsuleRect.insetBy(dx: 0.5, dy: 0.5)
                let outline = NSBezierPath(roundedRect: outlineRect, xRadius: outlineRect.height / 2, yRadius: outlineRect.height / 2)
                outline.lineWidth = 1
                NSColor.black.withAlphaComponent(26.0 / 255.0).setStroke()
                outline.stroke()
            }
        } else {
            // Disabled appearance from ControlCenter's slider-fill-disabled /
            // slider-track-outline-disabled assets:
            // light: white 128/255 fill + 1pt black 13/255 outline;
            // dark: white 77/255 fill, no outline.
            let dark = isDarkAppearance
            NSColor.white.withAlphaComponent((dark ? 77.0 : 128.0) / 255.0).setFill()
            NSBezierPath(roundedRect: capsuleRect, xRadius: capsuleHeight / 2, yRadius: capsuleHeight / 2).fill()
            if !dark {
                let outlineRect = capsuleRect.insetBy(dx: 0.5, dy: 0.5)
                let outline = NSBezierPath(roundedRect: outlineRect, xRadius: outlineRect.height / 2, yRadius: outlineRect.height / 2)
                outline.lineWidth = 1
                NSColor.black.withAlphaComponent(13.0 / 255.0).setStroke()
                outline.stroke()
            }
        }

        if let symbolName, let icon = tintedIcon(named: symbolName) {
            let iconSize = icon.size
            icon.draw(in: CGRect(x: 6,
                                 y: metrics.totalHeight / 2 - iconSize.height / 2,
                                 width: iconSize.width,
                                 height: iconSize.height),
                      from: .zero, operation: .sourceOver, fraction: 1)
        }

        if showsKnob {
            let knob = (isDragging && Self.knobPressedImage != nil) ? Self.knobPressedImage : Self.knobImage
            knob?.draw(in: metrics.knobRect(value: value, width: width),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isDragging = true
        onEditingChanged?(true)
        updateValue(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled, isDragging else { return }
        updateValue(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        needsDisplay = true
        onEditingChanged?(false)
    }

    private func updateValue(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let newValue = metrics.value(forX: point.x, width: bounds.width)
        value = newValue
        needsDisplay = true
        onValueChanged?(newValue)
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityFrame() -> NSRect {
        exactAccessibilityFrame(for: self) ?? super.accessibilityFrame()
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { sliderLabel }
    override func accessibilityValue() -> Any? { NSNumber(value: value) }
    override func accessibilityMinValue() -> Any? { NSNumber(value: 0.0) }
    override func accessibilityMaxValue() -> Any? { NSNumber(value: 1.0) }

    override func accessibilityPerformIncrement() -> Bool {
        guard isEnabled else { return false }
        value = min(value + 0.05, 1)
        needsDisplay = true
        onValueChanged?(value)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard isEnabled else { return false }
        value = max(value - 0.05, 0)
        needsDisplay = true
        onValueChanged?(value)
        return true
    }
}
