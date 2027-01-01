import AppKit
import CoreAudio

// MARK: - Small drawing helpers

private final class SeparatorView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // 1pt tall divider. Plain separatorColor (10% black) looked too faint on
        // the popover material; use the previous 16% primary tone.
        NSColor.labelColor.withAlphaComponent(0.16).setFill()
        bounds.fill()
    }
}

private class ExactTextField: NSTextField {
    override func accessibilityFrame() -> NSRect {
        exactAccessibilityFrame(for: self) ?? super.accessibilityFrame()
    }
}

private final class HeadingTextField: ExactTextField {
    override func accessibilityRole() -> NSAccessibility.Role? {
        NSAccessibility.Role(rawValue: "AXHeading")
    }
}

/// Footer button for "声音设置…". It keeps the text at the standard x=14
/// leading position while giving the hover/click target a compact pill around
/// the label (9pt horizontal and 4pt vertical padding), not only the glyph box
/// and not a full row. The AX frame stays the text-only 80×16 button box.
private final class TextButtonView: NSView {
    static let horizontalInset: CGFloat = 9
    static let verticalInset: CGFloat = 4
    static let contentHeight: CGFloat = 16

    var action: (() -> Void)?
    private let title: String
    private let attributes: [NSAttributedString.Key: Any]
    private let textSize: NSSize
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(title: String, font: NSFont, action: (() -> Void)?) {
        self.title = title
        self.action = action
        self.attributes = [.font: font, .foregroundColor: NSColor.labelColor]
        self.textSize = (title as NSString).size(withAttributes: attributes)
        let width = ceil(textSize.width) + Self.horizontalInset * 2
        let height = Self.contentHeight + Self.verticalInset * 2
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        wantsLayer = true
        layer?.cornerRadius = 4.5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }

    private func updateHoverColor(animated: Bool) {
        let color: NSColor = isHovered ? NSColor.labelColor.withAlphaComponent(0.13) : .clear
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.1)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        layer?.backgroundColor = color.cgColor
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHoverColor(animated: false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateHoverColor(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateHoverColor(animated: true)
    }

    override func draw(_ dirtyRect: NSRect) {
        let x = Self.horizontalInset
        let y = Self.verticalInset + (Self.contentHeight - textSize.height) / 2
        (title as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
    }

    private var textRect: NSRect {
        let y = Self.verticalInset + (Self.contentHeight - textSize.height) / 2
        return NSRect(x: Self.horizontalInset, y: y,
                      width: ceil(textSize.width), height: Self.contentHeight)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let point = convert(event.locationInWindow, from: nil)
        var inside = bounds.contains(point)
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            let current = convert(next.locationInWindow, from: nil)
            inside = bounds.contains(current)
            if next.type == .leftMouseUp { break }
        }
        if inside { action?() }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { title }
    override func accessibilityFrame() -> NSRect {
        guard let window else { return super.accessibilityFrame() }
        return window.convertToScreen(convert(textRect, to: nil))
    }
    override func accessibilityPerformPress() -> Bool {
        action?()
        return true
    }
}

// MARK: - Output row

final class OutputDeviceRowView: NSView {
    let device: OutputDeviceInfo
    private let action: () -> Void
    private var isActive: Bool
    private var isHovered = false
    private var trackingArea: NSTrackingArea?
    private var tintedIcon: NSImage?

    private let symbolName: String

    init(device: OutputDeviceInfo, isActive: Bool, action: @escaping () -> Void) {
        self.device = device
        self.isActive = isActive
        self.action = action
        if device.isBuiltIn {
            self.symbolName = availableSymbol(["macmini.fill", "macmini", "laptopcomputer"], fallback: "speaker.wave.2.fill")
        } else {
            self.symbolName = availableSymbol(["speaker.wave.2.fill", "speaker.wave.3.fill"], fallback: "speaker.fill")
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 4.5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.toggle)
        setAccessibilityLabel(device.name)
        setAccessibilityIdentifier("sound-device-\(device.name)")
        rebuildIcon()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }

    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        rebuildIcon()
        needsDisplay = true
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    private var isDarkAppearance: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func rebuildIcon() {
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)) else {
            tintedIcon = nil
            return
        }
        let color: NSColor = isActive ? .white : NSColor.labelColor.withAlphaComponent(0.82)
        let size = base.size
        let image = NSImage(size: size)
        image.lockFocus()
        base.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
        color.set()
        NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
        image.unlockFocus()
        tintedIcon = image
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        rebuildIcon()
        updateHoverColor(animated: false)
        needsDisplay = true
    }

    private func updateHoverColor(animated: Bool) {
        let color: NSColor = isHovered ? NSColor.labelColor.withAlphaComponent(0.13) : .clear
        if animated {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.1)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            layer?.backgroundColor = color.cgColor
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.backgroundColor = color.cgColor
            CATransaction.commit()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateHoverColor(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateHoverColor(animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let point = convert(event.locationInWindow, from: nil)
        var inside = bounds.contains(point)
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            let current = convert(next.locationInWindow, from: nil)
            inside = bounds.contains(current)
            if next.type == .leftMouseUp { break }
        }
        if inside { action() }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Row frame is 288pt wide and centered at x=+5 in the panel: 9pt leading
        // padding places the 26pt circle at x=+14, aligned with the title,
        // sliders and "输出" heading (verified against the pre-AppKit panel).
        let circleRect = CGRect(x: 9, y: (bounds.height - 26) / 2, width: 26, height: 26)
        let circle = NSBezierPath(ovalIn: circleRect)
        if isActive {
            NSColor.controlAccentColor.setFill()
        } else {
            NSColor.labelColor.withAlphaComponent(0.13).setFill()
        }
        circle.fill()

        if let icon = tintedIcon {
            let iconSize = icon.size
            let iconRect = CGRect(x: circleRect.midX - iconSize.width / 2,
                                  y: circleRect.midY - iconSize.height / 2,
                                  width: iconSize.width,
                                  height: iconSize.height)
            icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1)
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let textRect = CGRect(x: 43, y: 0, width: max(bounds.width - 43 - 7, 0), height: bounds.height)
        let textSize = (device.name as NSString).size(withAttributes: attributes)
        let drawRect = CGRect(x: textRect.minX,
                              y: (bounds.height - min(textSize.height, bounds.height)) / 2,
                              width: textRect.width,
                              height: min(textSize.height, bounds.height))
        (device.name as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .toggle }
    override func accessibilityLabel() -> String? { device.name }
    override func accessibilityValue() -> Any? { NSNumber(value: isActive ? 1 : 0) }
    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
}

// MARK: - Sound panel content

final class SoundPanelView: NSView {
    private struct Structure: Equatable {
        let showSubdeviceSliders: Bool
        let subdevices: [SubDeviceInfo]
        let outputDevices: [OutputDeviceInfo]
    }

    private let model: VolumeModel
    private(set) var layout: SoundPanelLayout
    private var structure: Structure?

    private var titleLabel: NSTextField!
    private var headingLabel: HeadingTextField!
    private var mainSlider: CapsuleSliderView!
    private var firstSeparator: SeparatorView!
    private var secondSeparator: SeparatorView!
    private var settingsButton: TextButtonView!
    private var subSliders: [String: CapsuleSliderView] = [:]
    private var rows: [(view: OutputDeviceRowView, id: AudioDeviceID)] = []

    var onLayoutChanged: (() -> Void)?

    override var isFlipped: Bool { true }

    init(model: VolumeModel) {
        self.model = model
        let show = model.activeOutputIsMultiOutput && !model.subdevices.isEmpty
        self.layout = SoundPanelLayout(showSubdeviceSliders: show,
                                       subdeviceControllable: model.subdevices.map(\.controllable),
                                       outputCount: model.outputDevices.count)
        super.init(frame: NSRect(x: 0, y: 0, width: layout.width, height: layout.height))
        rebuild(model: model, showSubdeviceSliders: show)
        updateValues(from: model)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(from model: VolumeModel) {
        let show = model.activeOutputIsMultiOutput && !model.subdevices.isEmpty
        let next = Structure(showSubdeviceSliders: show,
                             subdevices: model.subdevices,
                             outputDevices: model.outputDevices)
        let oldHeight = layout.height
        if next != structure {
            structure = next
            layout = SoundPanelLayout(showSubdeviceSliders: show,
                                      subdeviceControllable: model.subdevices.map(\.controllable),
                                      outputCount: model.outputDevices.count)
            rebuild(model: model, showSubdeviceSliders: show)
        }
        updateValues(from: model)
        if layout.height != oldHeight {
            onLayoutChanged?()
        }
    }

    private func updateValues(from model: VolumeModel) {
        mainSlider.setValue(model.activeSliderValue)
        mainSlider.symbolName = model.activeSliderValue <= 0.0001 ? "speaker.slash.fill" : "speaker.wave.3.fill"
        mainSlider.isEnabled = model.activeSliderControllable

        for device in model.subdevices {
            if let slider = subSliders[device.id], !slider.isDragging {
                slider.setValue(model.level(for: device.id))
            }
        }
        for row in rows {
            row.view.setActive(row.id == model.activeOutputID)
        }
    }

    private func rebuild(model: VolumeModel, showSubdeviceSliders: Bool) {
        subviews.forEach { $0.removeFromSuperview() }
        subSliders.removeAll()
        rows.removeAll()

        titleLabel = ExactTextField(labelWithString: "声音")
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byClipping
        titleLabel.sizeToFit()
        titleLabel.frame = NSRect(x: layout.titleFrame.minX,
                                  y: layout.titleFrame.minY,
                                  width: ceil(titleLabel.frame.width),
                                  height: layout.titleFrame.height)
        addSubview(titleLabel)

        let slider = CapsuleSliderView(label: "音量", symbolName: nil, accessibilityID: "controlcenter-volume-slider")
        slider.frame = layout.mainSliderFrame
        slider.onValueChanged = { [weak self] value in
            self?.model.setActiveSliderValue(value)
        }
        slider.onEditingChanged = { [weak self] editing in
            if !editing { self?.model.playSliderFeedback() }
        }
        addSubview(slider)
        mainSlider = slider

        if showSubdeviceSliders {
            for (index, device) in model.subdevices.enumerated() {
                let rowLayout = layout.subdeviceRows[index]
                let label = ExactTextField(labelWithString: device.name)
                label.font = NSFont.systemFont(ofSize: 12)
                label.textColor = .labelColor
                label.lineBreakMode = .byTruncatingMiddle
                label.sizeToFit()
                label.frame = NSRect(x: rowLayout.nameFrame.minX,
                                     y: rowLayout.nameFrame.minY,
                                     width: min(100, ceil(label.frame.width)),
                                     height: rowLayout.nameFrame.height)
                addSubview(label)

                if let sliderFrame = rowLayout.sliderFrame {
                    let subSlider = CapsuleSliderView(label: "\(device.name) 音量", symbolName: nil, accessibilityID: nil)
                    subSlider.frame = sliderFrame
                    let uid = device.id
                    subSlider.onValueChanged = { [weak self] value in
                        self?.model.setLevel(for: uid, value)
                    }
                    subSlider.onEditingChanged = { [weak self] editing in
                        if !editing { self?.model.playSliderFeedback() }
                    }
                    addSubview(subSlider)
                    subSliders[uid] = subSlider
                } else if let noteFrame = rowLayout.noteFrame {
                    let note = ExactTextField(labelWithString: device.note ?? "不可调")
                    note.font = NSFont.systemFont(ofSize: 11)
                    note.textColor = .secondaryLabelColor
                    note.lineBreakMode = .byTruncatingTail
                    note.frame = noteFrame
                    addSubview(note)
                }
            }
        }

        firstSeparator = SeparatorView(frame: layout.firstSeparatorFrame)
        addSubview(firstSeparator)

        headingLabel = HeadingTextField(labelWithString: "输出")
        headingLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        headingLabel.textColor = .labelColor
        headingLabel.lineBreakMode = .byClipping
        headingLabel.sizeToFit()
        headingLabel.frame = NSRect(x: layout.headingFrame.minX,
                                    y: layout.headingFrame.minY,
                                    width: ceil(headingLabel.frame.width),
                                    height: layout.headingFrame.height)
        addSubview(headingLabel)

        for (index, device) in model.outputDevices.enumerated() where index < layout.outputRowFrames.count {
            let id = device.id
            let row = OutputDeviceRowView(device: device,
                                          isActive: id == model.activeOutputID,
                                          action: { [weak self] in self?.model.selectOutput(id) })
            row.frame = layout.outputRowFrames[index]
            addSubview(row)
            rows.append((row, id))
        }

        secondSeparator = SeparatorView(frame: layout.secondSeparatorFrame)
        addSubview(secondSeparator)

        let button = TextButtonView(title: "声音设置…", font: NSFont.systemFont(ofSize: 13)) { [weak self] in
            self?.model.openSystemSoundSettings()
        }
        button.frame.origin = NSPoint(x: layout.settingsButtonFrame.minX - TextButtonView.horizontalInset,
                                      y: layout.settingsButtonFrame.minY - TextButtonView.verticalInset)
        addSubview(button)
        settingsButton = button

        needsLayout = true
    }
}
