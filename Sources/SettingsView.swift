import AppKit

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class GroupBoxView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.withAlphaComponent(0.5).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

final class SettingsView: NSView {
    private struct Structure: Equatable {
        let permissionWarning: Bool
        let launchApproval: Bool
        let subdevices: [SubDeviceInfo]
        let errorText: String?
        let controlledName: String?
        let activeOutputName: String
        let showSwitchToMulti: Bool
    }

    private let model: VolumeModel
    private let scrollView = NSScrollView()
    private let documentView = FlippedDocumentView()
    private let stack = NSStackView()
    private var signature: Structure?

    private var keyToggle: NSSwitch?
    private var launchToggle: NSSwitch?
    private var balanceSliders: [String: NSSlider] = [:]
    private var balancePercents: [String: NSTextField] = [:]

    init(model: VolumeModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 420, height: 600))
        autoresizingMask = [.width, .height]

        scrollView.frame = bounds
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        addSubview(scrollView)

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        let clipView = scrollView.contentView
        NSLayoutConstraint.activate([
            documentView.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            documentView.topAnchor.constraint(equalTo: clipView.topAnchor),
            documentView.widthAnchor.constraint(equalTo: clipView.widthAnchor),
        ])

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -16),
        ])

        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func currentStructure() -> Structure {
        Structure(permissionWarning: model.volumeKeysEnabled && !model.keyTapRunning,
                  launchApproval: model.launchAtLoginNeedsApproval,
                  subdevices: model.subdevices,
                  errorText: model.lastError,
                  controlledName: model.controlled?.name,
                  activeOutputName: model.activeOutput?.name ?? model.currentDefaultName,
                  showSwitchToMulti: !model.activeOutputIsMultiOutput && model.controlled != nil)
    }

    func refresh() {
        let next = currentStructure()
        if next != signature {
            signature = next
            rebuild()
        }
        updateValues()
    }

    private func updateValues() {
        keyToggle?.state = model.volumeKeysEnabled ? .on : .off
        launchToggle?.state = model.launchAtLogin ? .on : .off
        for (uid, slider) in balanceSliders {
            let value = model.level(for: uid)
            slider.doubleValue = value
            balancePercents[uid]?.stringValue = "\(Int((value * 100).rounded()))%"
        }
    }

    // MARK: - Building

    private func rebuild() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        keyToggle = nil
        launchToggle = nil
        balanceSliders.removeAll()
        balancePercents.removeAll()

        addSection(title: "音量键", rows: keyRows())
        addSection(title: "启动", rows: launchRows())
        addSection(title: "设备平衡", rows: balanceRows())
        addSection(title: "设备", rows: deviceRows())
        if let error = model.lastError {
            addSection(title: nil, rows: [caption(error, color: .systemRed)])
        }
        layoutSubtreeIfNeeded()
    }

    private func addSection(title: String?, rows: [NSView]) {
        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 6
        section.translatesAutoresizingMaskIntoConstraints = false

        if let title {
            let header = makeLabel(title, font: .systemFont(ofSize: 11, weight: .medium), color: .secondaryLabelColor)
            section.addArrangedSubview(header)
        }

        let box = GroupBoxView()
        box.translatesAutoresizingMaskIntoConstraints = false
        section.addArrangedSubview(box)

        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 10
        inner.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(inner)

        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalTo: section.widthAnchor),
            inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
            inner.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
            inner.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
        ])

        for row in rows {
            inner.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
        }

        stack.addArrangedSubview(section)
        section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: Rows

    private func keyRows() -> [NSView] {
        var rows: [NSView] = []
        let (toggleRow, toggle) = makeToggleRow(title: "接管音量键",
                                                isOn: model.volumeKeysEnabled,
                                                action: #selector(keyToggleChanged(_:)))
        keyToggle = toggle
        rows.append(toggleRow)

        if model.volumeKeysEnabled && !model.keyTapRunning {
            rows.append(makePermissionWarningRow())
        }

        rows.append(caption("音量键 · 静音键，按住 ⇧⌥ 可用更小的步进微调。"))
        return rows
    }

    private func makePermissionWarningRow() -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        if let image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil) {
            icon.image = image
            icon.contentTintColor = .systemOrange
            icon.imageScaling = .scaleProportionallyDown
        }
        row.addSubview(icon)

        let label = makeLabel("需要“辅助功能”权限才能接管音量键。", font: .systemFont(ofSize: 12), color: .labelColor, wrapping: true)
        label.preferredMaxLayoutWidth = 268
        row.addSubview(label)

        let button = NSButton(title: "去授权…", target: self, action: #selector(requestAccessibility(_:)))
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        button.attributedTitle = NSAttributedString(string: "去授权…", attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.controlAccentColor,
        ])
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        row.addSubview(button)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            icon.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            label.topAnchor.constraint(equalTo: row.topAnchor),
            label.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -8),
            button.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            button.centerYAnchor.constraint(equalTo: label.centerYAnchor),
        ])
        return row
    }

    private func launchRows() -> [NSView] {
        var rows: [NSView] = []
        let (toggleRow, toggle) = makeToggleRow(title: "登录时自动启动",
                                                isOn: model.launchAtLogin,
                                                action: #selector(launchToggleChanged(_:)))
        launchToggle = toggle
        rows.append(toggleRow)
        if model.launchAtLoginNeedsApproval {
            rows.append(caption("请在 系统设置 → 通用 → 登录项 中允许 MultiVol。", color: .systemOrange))
        }
        return rows
    }

    private func balanceRows() -> [NSView] {
        var rows: [NSView] = []
        if model.subdevices.isEmpty {
            rows.append(makeLabel("未找到多输出设备", font: .systemFont(ofSize: 13), color: .secondaryLabelColor))
            return rows
        }
        for device in model.subdevices {
            if device.controllable {
                rows.append(makeBalanceRow(device))
            } else {
                rows.append(makeUncontrollableBalanceRow(device))
            }
        }
        rows.append(caption("主面板的声音滑块会按此比例同步调节所有子设备。"))
        return rows
    }

    private func makeBalanceRow(_ device: SubDeviceInfo) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let name = makeLabel(device.name, font: .systemFont(ofSize: 13), color: .labelColor, truncates: true)
        let percent = makeLabel("0%", font: .monospacedDigitSystemFont(ofSize: 13, weight: .regular), color: .secondaryLabelColor)
        let slider = NSSlider(value: model.level(for: device.id), minValue: 0, maxValue: 1,
                              target: self, action: #selector(balanceSliderChanged(_:)))
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.isContinuous = true
        slider.controlSize = .small
        slider.identifier = NSUserInterfaceItemIdentifier(device.id)

        row.addSubview(name)
        row.addSubview(percent)
        row.addSubview(slider)

        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        percent.setContentHuggingPriority(.required, for: .horizontal)
        percent.setContentCompressionResistancePriority(.required, for: .horizontal)

        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            name.topAnchor.constraint(equalTo: row.topAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: percent.leadingAnchor, constant: -8),
            percent.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            percent.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            slider.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            slider.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            slider.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 4),
            slider.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ])

        balanceSliders[device.id] = slider
        balancePercents[device.id] = percent
        return row
    }

    private func makeUncontrollableBalanceRow(_ device: SubDeviceInfo) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let name = makeLabel(device.name, font: .systemFont(ofSize: 13), color: .labelColor, truncates: true)
        let status = makeLabel("不可调", font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        row.addSubview(name)
        row.addSubview(status)

        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setContentHuggingPriority(.required, for: .horizontal)
        status.setContentCompressionResistancePriority(.required, for: .horizontal)

        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            name.topAnchor.constraint(equalTo: row.topAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: status.leadingAnchor, constant: -8),
            status.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            status.centerYAnchor.constraint(equalTo: name.centerYAnchor),
        ])

        if let note = device.note {
            let noteLabel = makeLabel(note, font: .systemFont(ofSize: 11), color: .secondaryLabelColor, wrapping: true)
            noteLabel.preferredMaxLayoutWidth = 360
            row.addSubview(noteLabel)
            NSLayoutConstraint.activate([
                noteLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                noteLabel.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                noteLabel.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 4),
                noteLabel.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            ])
        } else {
            name.bottomAnchor.constraint(equalTo: row.bottomAnchor).isActive = true
        }
        return row
    }

    private func deviceRows() -> [NSView] {
        var rows: [NSView] = []
        rows.append(makeInfoRow(title: "多输出设备", value: model.controlled?.name ?? "未找到"))
        rows.append(makeInfoRow(title: "系统输出", value: model.activeOutput?.name ?? model.currentDefaultName))

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let midi = NSButton(title: "打开音频 MIDI 设置…", target: self, action: #selector(openAudioMIDI(_:)))
        midi.bezelStyle = .rounded
        buttons.addArrangedSubview(midi)

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        buttons.addArrangedSubview(spacer)

        if !model.activeOutputIsMultiOutput, model.controlled != nil {
            let switchButton = NSButton(title: "切换到多输出设备", target: self, action: #selector(switchToControlled(_:)))
            switchButton.bezelStyle = .rounded
            buttons.addArrangedSubview(switchButton)
        }
        rows.append(buttons)
        return rows
    }

    // MARK: Row factories

    private func makeLabel(_ text: String, font: NSFont, color: NSColor, wrapping: Bool = false, truncates: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = font
        label.textColor = color
        label.invalidateIntrinsicContentSize()
        if wrapping {
            label.maximumNumberOfLines = 0
            label.lineBreakMode = .byWordWrapping
            label.usesSingleLineMode = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        } else {
            label.maximumNumberOfLines = 1
            label.lineBreakMode = truncates ? .byTruncatingTail : .byClipping
            label.usesSingleLineMode = true
        }
        return label
    }

    private func caption(_ text: String, color: NSColor = .secondaryLabelColor) -> NSTextField {
        let label = makeLabel(text, font: .systemFont(ofSize: 11), color: color, wrapping: true)
        label.preferredMaxLayoutWidth = 360
        return label
    }

    private func makeToggleRow(title: String, isOn: Bool, action: Selector) -> (NSView, NSSwitch) {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let label = makeLabel(title, font: .systemFont(ofSize: 13), color: .labelColor)
        let toggle = NSSwitch()
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.state = isOn ? .on : .off
        toggle.target = self
        toggle.action = action
        row.addSubview(label)
        row.addSubview(toggle)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            label.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            toggle.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            toggle.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -8),
            row.heightAnchor.constraint(equalToConstant: 22),
        ])
        return (row, toggle)
    }

    private func makeInfoRow(title: String, value: String) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let left = makeLabel(title, font: .systemFont(ofSize: 13), color: .labelColor)
        let right = makeLabel(value, font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
        row.addSubview(left)
        row.addSubview(right)
        left.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        right.setContentHuggingPriority(.required, for: .horizontal)
        right.setContentCompressionResistancePriority(.required, for: .horizontal)
        right.alignment = .right
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            left.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            right.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            right.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -8),
            row.heightAnchor.constraint(equalToConstant: 20),
        ])
        return row
    }

    // MARK: Actions

    @objc private func keyToggleChanged(_ sender: NSSwitch) {
        model.volumeKeysEnabled = sender.state == .on
    }

    @objc private func launchToggleChanged(_ sender: NSSwitch) {
        model.setLaunchAtLogin(sender.state == .on)
    }

    @objc private func balanceSliderChanged(_ sender: NSSlider) {
        guard let uid = sender.identifier?.rawValue else { return }
        model.setLevel(for: uid, sender.doubleValue)
    }

    @objc private func requestAccessibility(_ sender: Any?) {
        model.requestAccessibilityPrompt()
        model.openAccessibilitySettings()
    }

    @objc private func openAudioMIDI(_ sender: Any?) {
        model.openAudioMIDISetup()
    }

    @objc private func switchToControlled(_ sender: Any?) {
        model.switchToControlledOutput()
    }
}
