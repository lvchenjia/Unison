import AppKit

/// Replica of the macOS system volume HUD drawn by OSDUIHelper.app:
/// a 200×200 frosted tile at window level 2005, centered horizontally and
/// 140 pt above the bottom of the screen.
///
/// Recovered from OSDUIHelper (Swift classes OSDMeterViewLight/Dark,
/// BSUIMeterBlocks, BSUIMeterBlockLight/Dark, constants METER_BLOCKS,
/// BLOCK_WIDTH, BLOCK_HEIGHT, BLOCK_GAP_X/Y, CORNER_RADIUS):
/// - background = NSVisualEffectView as window contentView, behind-window
///   blending, active state, private material 26, stretchable 40×40 mask with
///   18 pt corner radius and 18 pt cap insets;
/// - speaker glyph = OSDUIHelper's own Volume.pdf / Mute.pdf (170×170 pt)
///   drawn centered at (15, 15);
/// - level bar = 16 cells of 10×8 pt, 20 pt from left/right/bottom:
///   cells up to the current level are 1 pt outlined boxes, the remainder
///   is a solid bar (solid ends with a 1 pt trailing edge at x = 181).
/// Timing measured from the real OSD: 1.05 s hold, then a linear 0.68 s fade.
final class HUDWindow: NSPanel {
    static let panelSize = NSSize(width: 200, height: 200)

    private let hudView = HUDView(frame: NSRect(origin: .zero, size: HUDWindow.panelSize))
    private var hideWork: DispatchWorkItem?
    private var isHUDVisible = false
    private var generation = 0

    /// Called after the fade-out has finished and the window has been ordered out.
    var onHidden: (() -> Void)?

    var isShowing: Bool { isHUDVisible }

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: Self.panelSize),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: 2005) // same CGWindow layer as OSDUIHelper
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        animationBehavior = .none
        contentView = hudView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(level: Double, muted: Bool) {
        hudView.update(level: level, muted: muted)
        position()
        generation &+= 1
        hideWork?.cancel()
        if !isHUDVisible {
            isHUDVisible = true
            orderFrontRegardless()
        }
        // The system HUD appears without a fade-in; also cancels an in-flight fade.
        if alphaValue != 1 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                animator().alphaValue = 1
            }
        }
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.05, execute: work)
    }

    func hideImmediately() {
        hideWork?.cancel()
        hideWork = nil
        isHUDVisible = false
        orderOut(nil)
    }

    private func hide() {
        guard isHUDVisible else { return }
        let currentGeneration = generation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.68
            context.timingFunction = CAMediaTimingFunction(name: .linear)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self,
                  self.isHUDVisible,
                  self.generation == currentGeneration else { return }
            self.isHUDVisible = false
            self.orderOut(nil)
            self.onHidden?()
        })
    }

    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return }
        let frame = screen.frame
        let size = self.frame.size
        setFrameOrigin(NSPoint(x: frame.midX - size.width / 2,
                               y: frame.minY + 140))
    }
}

final class HUDView: NSVisualEffectView {
    private let gauge = HUDGaugeView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        // Recovered from OSDUIHelper's OSDWindowController: the window's content
        // view is an NSVisualEffectView with behind-window blending, active state
        // and the private HUD material (rawValue 26), clipped by a stretchable
        // 40×40 rounded mask (radius 18, 18 pt cap insets).
        blendingMode = .behindWindow
        state = .active
        material = NSVisualEffectView.Material(rawValue: 26) ?? .hudWindow
        let mask = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        mask.resizingMode = .stretch
        maskImage = mask

        gauge.frame = bounds
        gauge.autoresizingMask = [.width, .height]
        addSubview(gauge)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(level: Double, muted: Bool) {
        gauge.update(level: level, muted: muted)
    }
}

final class HUDGaugeView: NSView {
    private var level: Double = 0
    private var muted = false

    private let volumeImage: NSImage? = HUDGaugeView.loadImage("Volume")
    private let muteImage: NSImage? = HUDGaugeView.loadImage("Mute")
    private var tintedCache: [String: NSImage] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func loadImage(_ name: String) -> NSImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: "pdf"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        // Fallback for the offscreen harness outside an app bundle.
        let systemURL = URL(fileURLWithPath: "/System/Library/CoreServices/OSDUIHelper.app/Contents/Resources/\(name).pdf")
        return NSImage(contentsOf: systemURL)
    }

    func update(level: Double, muted: Bool) {
        self.level = min(max(level, 0), 1)
        self.muted = muted || level <= 0.0001
        needsDisplay = true
    }

    // MARK: Appearance

    private var isDark: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tintedCache.removeAll()
        needsDisplay = true
    }

    private var contentColor: NSColor {
        isDark
            ? NSColor(srgbRed: 0.91, green: 0.905, blue: 0.91, alpha: 1)
            : NSColor(srgbRed: 70.0 / 255.0, green: 66.0 / 255.0, blue: 67.0 / 255.0, alpha: 1)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let width = bounds.width
        let height = bounds.height

        // System speaker glyph: 170×170 pt PDF centered in the tile (origin 15, 15).
        let useMute = muted && muteImage != nil
        if let base = useMute ? muteImage : volumeImage {
            let key = "\(useMute ? "mute" : "volume")-\(isDark ? "dark" : "light")"
            let tinted: NSImage
            if let cached = tintedCache[key] {
                tinted = cached
            } else {
                let image = tintedImage(base, color: contentColor)
                tintedCache[key] = image
                tinted = image
            }
            tinted.draw(in: NSRect(x: (width - 170) / 2, y: (height - 170) / 2, width: 170, height: 170),
                        from: .zero, operation: .sourceOver, fraction: 1)
        }

        // Level bar: 16 cells, 10 pt pitch, 8 pt tall, 20 pt from left/right/bottom.
        // Cells up to the current level are 1 pt outlined boxes; the rest is solid.
        let color = contentColor
        color.setFill()
        let cellCount = 16
        let pitch: CGFloat = 10
        let cellHeight: CGFloat = 8
        let barX = (width - CGFloat(cellCount) * pitch) / 2
        let barY: CGFloat = 20
        let clamped = muted ? 0 : min(max(level, 0), 1)
        let outlined = min(max(Int((clamped * Double(cellCount)).rounded()), 0), cellCount)

        if outlined > 0 {
            let gridWidth = CGFloat(outlined) * pitch
            // Top and bottom 1 pt lines of the outlined part.
            NSRect(x: barX, y: barY + cellHeight - 1, width: gridWidth, height: 1).fill()
            NSRect(x: barX, y: barY, width: gridWidth, height: 1).fill()
            // 1 pt vertical separators.
            for index in 0..<outlined {
                NSRect(x: barX + CGFloat(index) * pitch, y: barY, width: 1, height: cellHeight).fill()
            }
        }

        // Solid remainder (includes the final 1 pt right edge).
        let solidStart = barX + CGFloat(outlined) * pitch
        let solidEnd = barX + CGFloat(cellCount) * pitch + 1
        if solidEnd > solidStart {
            NSRect(x: solidStart, y: barY, width: solidEnd - solidStart, height: cellHeight).fill()
        }
    }

    private func tintedImage(_ image: NSImage, color: NSColor) -> NSImage {
        let size = image.size
        let result = NSImage(size: size)
        result.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
        color.set()
        NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
        result.unlockFocus()
        return result
    }
}
