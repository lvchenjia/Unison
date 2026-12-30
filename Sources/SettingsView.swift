import SwiftUI

/// Settings window opened from the "声音设置…" row at the bottom of the panel.
struct SettingsView: View {
    @ObservedObject var model: VolumeModel

    var body: some View {
        Form {
            Section {
                Toggle("接管音量键", isOn: $model.volumeKeysEnabled)
                if model.volumeKeysEnabled && !model.keyTapRunning {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("需要“辅助功能”权限才能接管音量键。")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("去授权…") {
                            model.requestAccessibilityPrompt()
                            model.openAccessibilitySettings()
                        }
                    }
                }
                Text("音量键 · 静音键，按住 ⇧⌥ 可用更小的步进微调。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("音量键")
            }

            Section {
                Toggle("登录时自动启动", isOn: Binding(get: { model.launchAtLogin },
                                                       set: { model.setLaunchAtLogin($0) }))
                if model.launchAtLoginNeedsApproval {
                    Text("请在 系统设置 → 通用 → 登录项 中允许 MultiVol。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("启动")
            }

            Section {
                if model.subdevices.isEmpty {
                    Text("未找到多输出设备")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(model.subdevices.enumerated()), id: \.element.id) { item in
                        balanceRow(item.element)
                    }
                    Text("主面板的声音滑块会按此比例同步调节所有子设备。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("设备平衡")
            }

            Section {
                HStack {
                    Text("多输出设备")
                    Spacer()
                    Text(model.controlled?.name ?? "未找到")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("系统输出")
                    Spacer()
                    Text(model.activeOutput?.name ?? model.currentDefaultName)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("打开音频 MIDI 设置…") {
                        model.openAudioMIDISetup()
                    }
                    Spacer()
                    if !model.activeOutputIsMultiOutput, model.controlled != nil {
                        Button("切换到多输出设备") {
                            if let id = model.controlled?.id { model.selectOutput(id) }
                        }
                    }
                }
            } header: {
                Text("设备")
            }

            if let error = model.lastError {
                Section {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }

    private func balanceRow(_ device: SubDeviceInfo) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(device.name)
                Spacer()
                if device.controllable {
                    Text("\(Int((model.level(for: device.id) * 100).rounded()))%")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("不可调")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if device.controllable {
                Slider(value: Binding(get: { model.level(for: device.id) },
                                      set: { model.setLevel(for: device.id, $0) }),
                       in: 0...1)
                    .controlSize(.small)
            } else if let note = device.note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
