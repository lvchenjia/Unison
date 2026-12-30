import AppKit
import SwiftUI

/// Replica of the macOS Control Center "声音" panel:
/// title, volume slider, "输出" device list, and a "声音设置…" row at the bottom.
/// When the multi-output device is selected, one slider per sub-device appears
/// below the master slider (1 + n sliders in total).
struct PopoverView: View {
    @ObservedObject var model: VolumeModel

    private var sliderBinding: Binding<Double> {
        Binding(get: { model.activeSliderValue },
                set: { model.setActiveSliderValue($0) })
    }

    // ControlCenter.app only references speaker.slash.fill and
    // speaker.wave.3.fill for the Sound module (speaker.wave.2.fill is used
    // by the output-device rows).
    private var sliderSymbol: String {
        model.activeSliderValue <= 0.0001 ? "speaker.slash.fill" : "speaker.wave.3.fill"
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.16))
            .frame(height: 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("声音")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.top, 12)
                .padding(.horizontal, 14)

            // Same AX/hit frame as the system slider (270×40 pt around a 22 pt capsule).
            FillSlider(value: sliderBinding,
                       height: 22,
                       hitPadding: 9,
                       symbol: sliderSymbol,
                       symbolSize: 12,
                       symbolLeading: 6,
                       label: "音量",
                       isEnabled: model.activeSliderControllable,
                       accessibilityID: "controlcenter-volume-slider",
                       onEditingChanged: { editing in
                           if !editing { model.playSliderFeedback() }
                       })
                .padding(.horizontal, 14)

            if model.activeOutputIsMultiOutput && !model.subdevices.isEmpty {
                subdeviceSliders
                    .padding(.top, -4)
                    .padding(.horizontal, 14)
            }

            separator
                .padding(.top, 1)
                .padding(.horizontal, 14)

            Text("输出")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.primary)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 8)
                .padding(.horizontal, 14)

            VStack(spacing: 0) {
                ForEach(model.outputDevices) { device in
                    OutputRow(device: device,
                              isActive: device.id == model.activeOutputID,
                              action: { model.selectOutput(device.id) })
                }
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity, alignment: .center)

            separator
                .padding(.top, 5)
                .padding(.horizontal, 5)

            SettingsRow(title: "声音设置…") {
                model.openSystemSoundSettings()
            }
        }
        .frame(width: 298)
    }

    // MARK: - Per-sub-device sliders (only while the multi-output is selected)

    private var subdeviceSliders: some View {
        VStack(spacing: -4) {
            ForEach(Array(model.subdevices.enumerated()), id: \.element.id) { item in
                let device = item.element
                HStack(spacing: 8) {
                    Text(device.name)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: 100, alignment: .leading)

                    if device.controllable {
                        FillSlider(value: Binding(get: { model.level(for: device.id) },
                                                  set: { model.setLevel(for: device.id, $0) }),
                                   height: 22,
                                   hitPadding: 9,
                                   symbol: nil,
                                   label: "\(device.name) 音量",
                                   onEditingChanged: { editing in
                                       if !editing { model.playSliderFeedback() }
                                   })
                    } else {
                        Text(device.note ?? "不可调")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
}

// MARK: - Output device row

private struct OutputRow: View {
    let device: OutputDeviceInfo
    let isActive: Bool
    let action: () -> Void

    @State private var isHovering = false

    private var symbol: String {
        if device.isBuiltIn {
            return availableSymbol(["macmini.fill", "macmini", "laptopcomputer"], fallback: "speaker.wave.2.fill")
        }
        return availableSymbol(["speaker.wave.2.fill", "speaker.wave.3.fill"], fallback: "speaker.fill")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(isActive ? Color.accentColor : Color.primary.opacity(0.13))
                        .frame(width: 26, height: 26)
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isActive ? Color.white : Color.primary.opacity(0.82))
                }
                .frame(width: 26, height: 26)

                Text(device.name)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 0)
            }
            .padding(.leading, 7)
            .padding(.trailing, 7)
            .frame(width: 288, height: 32)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.13 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) { isHovering = hovering }
        }
        // Same AX shape as Control Center: Toggle rows with id "sound-device-<name>".
        .accessibilityRepresentation {
            Toggle(device.name, isOn: Binding(get: { isActive }, set: { newValue in
                if newValue != isActive { action() }
            }))
            .accessibilityIdentifier("sound-device-\(device.name)")
        }
    }
}

// MARK: - Bottom "声音设置…" row (no hover highlight)

private struct SettingsRow: View {
    let title: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            Spacer(minLength: 0)
        }
        .padding(.leading, 14)
        .padding(.trailing, 14)
        .frame(height: 32)
    }
}
