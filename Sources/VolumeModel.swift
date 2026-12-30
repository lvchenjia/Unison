import AppKit
import ApplicationServices
import CoreAudio
import Foundation

/// Owns the volume state for the active Multi-Output Device and the single-device
/// direct-volume mode. Hardware access goes through `VolumeAudioBackend`; pure
/// state transitions live in `VolumeState`.
final class VolumeModel {
    // MARK: UI state

    private(set) var multiOutputs: [AudioDeviceInfo] = []
    private(set) var controlled: AudioDeviceInfo?
    private(set) var subdevices: [SubDeviceInfo] = []
    private(set) var outputDevices: [OutputDeviceInfo] = []
    private(set) var activeOutputID: AudioDeviceID = 0
    /// Volume of the active output when it is a regular (non multi-output) device.
    private(set) var activeOutputVolume: Double = 0
    private(set) var isDefaultOutput = false
    private(set) var currentDefaultName = ""
    private(set) var keyTapRunning = false
    private(set) var accessibilityTrusted = false
    private(set) var launchAtLogin = false
    private(set) var launchAtLoginNeedsApproval = false
    private(set) var lastError: String?

    private(set) var state = VolumeState()

    var master: Double { state.master }
    var muted: Bool { state.muted }
    var levels: [String: Double] { state.levels }

    var volumeKeysEnabled: Bool {
        didSet {
            guard oldValue != volumeKeysEnabled else { return }
            defaults.set(volumeKeysEnabled, forKey: Keys.volumeKeysEnabled)
            notify()
        }
    }

    /// Called after any UI-visible change: devices, levels, error, permission, login item.
    var onStateChange: (() -> Void)?
    /// Called when the on-screen HUD should be shown (level, muted).
    var onShowHUD: ((Double, Bool) -> Void)?

    // MARK: Dependencies

    private enum Keys {
        static let volumeKeysEnabled = "volumeKeysEnabled"
        static let autoPromptKey = "didAutoPrompt"
        static let statePrefix = "state."
    }

    private let audio: VolumeAudioBackend
    private let defaults: UserDefaults
    private let feedback: VolumeFeedbackPlaying
    private let loginItem: LaunchAtLoginHandling
    private let isTrusted: () -> Bool

    static let volumeTolerance = VolumeState.tolerance

    // MARK: Private state

    private var isApplying = false
    private var externalDebounce: DispatchWorkItem?
    private var devicesDebounce: DispatchWorkItem?
    private var activeVolumeDebounce: DispatchWorkItem?

    private var systemListeners: [AudioListenerToken] = []
    private var volumeListeners: [AudioListenerToken] = []
    private var activeVolumeListeners: [AudioListenerToken] = []
    private var activeListenerDeviceID: AudioDeviceID = 0

    // MARK: Lifecycle

    init(audio: VolumeAudioBackend = CoreAudioBackend(),
         defaults: UserDefaults = .standard,
         feedback: VolumeFeedbackPlaying = VolumeFeedbackPlayer(),
         loginItem: LaunchAtLoginHandling = LiveLaunchAtLogin(),
         isTrusted: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.audio = audio
        self.defaults = defaults
        self.feedback = feedback
        self.loginItem = loginItem
        self.isTrusted = isTrusted

        if defaults.object(forKey: Keys.volumeKeysEnabled) == nil {
            volumeKeysEnabled = true
        } else {
            volumeKeysEnabled = defaults.bool(forKey: Keys.volumeKeysEnabled)
        }
        accessibilityTrusted = isTrusted()
        launchAtLogin = loginItem.isEnabled
        launchAtLoginNeedsApproval = loginItem.needsApproval

        installSystemListeners()
        refreshAll()
    }

    deinit {
        for token in systemListeners { token.cancel() }
        for token in volumeListeners { token.cancel() }
        for token in activeVolumeListeners { token.cancel() }
        externalDebounce?.cancel()
        devicesDebounce?.cancel()
        activeVolumeDebounce?.cancel()
    }

    private func notify() {
        onStateChange?()
    }

    // MARK: Queries

    var controllableSubdevices: [SubDeviceInfo] {
        subdevices.filter { $0.controllable }
    }

    var hasControllableDevices: Bool {
        subdevices.contains { $0.controllable }
    }

    private var controllableUIDs: [String] {
        controllableSubdevices.map(\.id)
    }

    var shouldInterceptVolumeKeys: Bool {
        volumeKeysEnabled && isDefaultOutput && hasControllableDevices
    }

    func level(for uid: String) -> Double {
        state.levels[uid] ?? 0
    }

    var didAutoPrompt: Bool {
        get { defaults.bool(forKey: Keys.autoPromptKey) }
        set { defaults.set(newValue, forKey: Keys.autoPromptKey) }
    }

    var activeOutput: OutputDeviceInfo? {
        outputDevices.first { $0.id == activeOutputID }
    }

    var activeOutputIsMultiOutput: Bool {
        activeOutput?.isMultiOutput ?? false
    }

    var activeSliderControllable: Bool {
        guard let active = activeOutput else { return false }
        return active.isMultiOutput ? hasControllableDevices : active.controllable
    }

    /// Value shown on the single volume slider of the Sound panel.
    var activeSliderValue: Double {
        if activeOutputIsMultiOutput { return state.muted ? 0 : state.master }
        return activeOutputVolume
    }

    // MARK: User actions

    /// Drag handler for the top slider: drives the multi-output master when the
    /// multi-output device is selected, otherwise the selected device directly.
    func setActiveSliderValue(_ value: Double) {
        if activeOutputIsMultiOutput {
            setMaster(value)
        } else {
            setActiveOutputVolume(value)
        }
    }

    func setActiveOutputVolume(_ value: Double) {
        guard let active = activeOutput, !active.isMultiOutput, active.controllable else { return }
        let v = min(max(value, 0), 1)
        activeOutputVolume = v
        isApplying = true
        _ = audio.setVolume(active.id, elements: active.elements, usesMain: active.usesMain, value: Float(v))
        isApplying = false
        notify()
    }

    /// Row click in the "输出" list: switch the system output.
    func selectOutput(_ id: AudioDeviceID) {
        guard id != activeOutputID else { return }
        if audio.setDefaultOutputDevice(id) {
            lastError = nil
            refreshAll()
        } else {
            lastError = "无法切换系统输出"
            notify()
        }
    }

    func setMaster(_ value: Double) {
        guard hasControllableDevices else { return }
        state.setMaster(value, controllable: controllableUIDs)
        applyAll()
        saveState()
        notify()
    }

    /// Called when one device's own slider is moved. The other devices stay put.
    func setLevel(for uid: String, _ value: Double) {
        guard let target = subdevices.first(where: { $0.id == uid && $0.controllable }) else { return }
        let wasMuted = state.setLevel(for: uid, value, controllable: controllableUIDs)
        if wasMuted {
            applyAll()
        } else {
            applyOne(target.id)
        }
        saveState()
        notify()
    }

    func toggleMute() {
        guard hasControllableDevices else { return }
        state.toggleMute(controllable: controllableUIDs)
        applyAll()
        saveState()
        notify()
    }

    func switchToControlledOutput() {
        guard let target = controlled else { return }
        guard audio.setDefaultOutputDevice(target.id) else {
            lastError = "无法切换系统输出，请手动在控制中心切换"
            notify()
            return
        }
        refreshAll()
        applyAll()
    }

    /// Returns true when the key event should be swallowed.
    func handleMediaKey(_ key: VolumeKey, down: Bool, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard shouldInterceptVolumeKeys else { return false }
        guard down else { return true }
        let fine = modifiers.contains(.option) && modifiers.contains(.shift)
        switch key {
        case .up:
            stepMaster(+1, fine: fine)
        case .down:
            stepMaster(-1, fine: fine)
        case .mute:
            toggleMute()
        }
        feedback.play()
        onShowHUD?(state.muted ? 0 : state.master, state.muted)
        return true
    }

    /// Plays the feedback sound once when a slider drag ends (mouse up).
    func playSliderFeedback() {
        feedback.play()
    }

    private func stepMaster(_ direction: Int, fine: Bool) {
        state.stepMaster(direction, fine: fine, controllable: controllableUIDs)
        applyAll()
        saveState()
        notify()
    }

    // MARK: System listeners

    private func installSystemListeners() {
        if systemListeners.isEmpty {
            if let token = audio.addDefaultOutputListener({ [weak self] in self?.refreshAll() }) {
                systemListeners.append(token)
            }
            if let token = audio.addDevicesListener({ [weak self] in self?.scheduleDevicesRefresh() }) {
                systemListeners.append(token)
            }
        }
    }

    private func scheduleDevicesRefresh() {
        devicesDebounce?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refreshAll() }
        devicesDebounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    /// Re-enumerates CoreAudio devices and reloads state if the controlled device changed.
    func refreshAll() {
        let all = audio.allDevices()
        multiOutputs = all.filter { audio.isMultiOutput($0.id) }

        let defaultID = audio.defaultOutputDevice()
        currentDefaultName = all.first(where: { $0.id == defaultID })?.name ?? "未知设备"
        let defaultMulti = multiOutputs.first(where: { $0.id == defaultID })
        let target: AudioDeviceInfo? = defaultMulti
            ?? multiOutputs.first(where: { $0.id == controlled?.id })
            ?? multiOutputs.first

        guard let target else {
            if controlled != nil || lastError != nil {
                removeVolumeListeners()
                controlled = nil
                subdevices = []
                state = VolumeState()
                isDefaultOutput = false
                lastError = nil
            } else {
                isDefaultOutput = false
            }
            syncOutputs(defaultID: defaultID)
            notify()
            return
        }

        let newSubs = audio.subDeviceIDs(of: target.id).map { audio.subDeviceInfo(for: $0) }
        let changed = target.id != controlled?.id || newSubs != subdevices
        controlled = target
        isDefaultOutput = (defaultID == target.id)

        if changed {
            removeVolumeListeners()
            subdevices = newSubs
            loadState()
            installVolumeListeners()
            if newSubs.isEmpty {
                lastError = "这个多输出设备没有可用的子设备"
            } else if !hasControllableDevices {
                lastError = "子设备都不支持音量控制，无法调节"
            } else {
                lastError = nil
            }
        }

        syncOutputs(defaultID: defaultID)
        notify()
    }

    // MARK: Output list & active (non multi-output) device

    private func syncOutputs(defaultID: AudioDeviceID) {
        outputDevices = audio.outputDevices()
        activeOutputID = defaultID

        let active = outputDevices.first { $0.id == defaultID }
        if let active, !active.isMultiOutput, active.controllable {
            if activeListenerDeviceID != active.id {
                removeActiveVolumeListener()
                installActiveVolumeListener(for: active)
            }
            let value = Double(audio.getVolume(active.id, elements: active.elements, usesMain: active.usesMain) ?? 0)
            if abs(value - activeOutputVolume) > 0.0005 { activeOutputVolume = value }
        } else {
            removeActiveVolumeListener()
            if activeOutputVolume != 0 { activeOutputVolume = 0 }
        }
    }

    private func installActiveVolumeListener(for device: OutputDeviceInfo) {
        activeListenerDeviceID = device.id
        for element in device.elements {
            let token = audio.addVolumeListener(deviceID: device.id, element: element) { [weak self] in
                self?.scheduleActiveVolumeRead()
            }
            if let token { activeVolumeListeners.append(token) }
        }
    }

    private func removeActiveVolumeListener() {
        for token in activeVolumeListeners { token.cancel() }
        activeVolumeListeners.removeAll()
        activeListenerDeviceID = 0
    }

    private func scheduleActiveVolumeRead() {
        guard !isApplying else { return }
        activeVolumeDebounce?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self,
                  let active = self.activeOutput,
                  !active.isMultiOutput,
                  active.controllable else { return }
            let value = Double(self.audio.getVolume(active.id, elements: active.elements, usesMain: active.usesMain) ?? 0)
            if abs(value - self.activeOutputVolume) > 0.0005 {
                self.activeOutputVolume = value
                self.notify()
            }
        }
        activeVolumeDebounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    private func installVolumeListeners() {
        for s in subdevices where s.controllable {
            for element in s.elements {
                let token = audio.addVolumeListener(deviceID: s.deviceID, element: element) { [weak self] in
                    self?.scheduleHardwareResync()
                }
                if let token { volumeListeners.append(token) }
            }
        }
    }

    private func removeVolumeListeners() {
        for token in volumeListeners { token.cancel() }
        volumeListeners.removeAll()
    }

    private func scheduleHardwareResync() {
        guard !isApplying else { return }
        externalDebounce?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.checkHardwareDrift() }
        externalDebounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    /// Picks up volume changes made outside the app (Audio MIDI Setup, a knob on the
    /// speaker, switching the default output to a single device, ...).
    private func checkHardwareDrift() {
        guard !isApplying, hasControllableDevices else { return }
        let actual = readHardwareLevels()
        guard state.hasDrift(actual: actual) else { return }
        state.adopt(actual: actual)
        saveState()
        notify()
    }

    // MARK: Persistence

    private func savedStateKey(_ uid: String) -> String {
        Keys.statePrefix + uid
    }

    private func loadSavedState() -> SavedState? {
        guard let uid = controlled?.uid,
              let data = defaults.data(forKey: savedStateKey(uid)) else { return nil }
        return try? JSONDecoder().decode(SavedState.self, from: data)
    }

    private func saveState() {
        guard let uid = controlled?.uid else { return }
        let saved = SavedState(master: state.master, ratios: state.ratios, muted: state.muted)
        if let data = try? JSONEncoder().encode(saved) {
            defaults.set(data, forKey: savedStateKey(uid))
        }
    }

    private func readHardwareLevels() -> [String: Double] {
        var actual: [String: Double] = [:]
        for s in subdevices where s.controllable {
            let value = audio.getVolume(s.deviceID, elements: s.elements, usesMain: s.usesMain) ?? 0
            actual[s.id] = Double(value)
        }
        return actual
    }

    /// Reads the real device volumes and restores saved state only if it still matches
    /// what the hardware reports. Otherwise the hardware wins.
    private func loadState() {
        let actual = readHardwareLevels()
        if let saved = loadSavedState(),
           state.restore(saved: saved, actual: actual, tolerance: Self.volumeTolerance) {
            return
        }
        state.adopt(actual: actual)
        saveState()
    }

    // MARK: Applying volumes

    private func applyAll() {
        isApplying = true
        defer { isApplying = false }
        for s in subdevices where s.controllable {
            let value = Float(state.levels[s.id] ?? 0)
            _ = audio.setVolume(s.deviceID, elements: s.elements, usesMain: s.usesMain, value: value)
        }
    }

    private func applyOne(_ uid: String) {
        guard let s = subdevices.first(where: { $0.id == uid && $0.controllable }) else { return }
        isApplying = true
        defer { isApplying = false }
        _ = audio.setVolume(s.deviceID, elements: s.elements, usesMain: s.usesMain, value: Float(state.levels[uid] ?? 0))
    }

    // MARK: Permissions, login item, external actions

    func updatePermission(trusted: Bool, tapRunning: Bool) {
        let changed = accessibilityTrusted != trusted || keyTapRunning != tapRunning
        accessibilityTrusted = trusted
        keyTapRunning = tapRunning
        if changed { notify() }
    }

    func refreshLaunchAtLoginState() {
        launchAtLogin = loginItem.isEnabled
        launchAtLoginNeedsApproval = loginItem.needsApproval
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let ok = loginItem.set(enabled)
        refreshLaunchAtLoginState()
        if ok {
            lastError = nil
        } else {
            lastError = "无法设置登录时启动，请把 MultiVol 放到“应用程序”文件夹后再试"
        }
        notify()
    }

    func requestAccessibilityPrompt() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Opens the system's own Sound settings pane (声音设置… row in the panel).
    func openSystemSoundSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAudioMIDISetup() {
        let paths = [
            "/System/Applications/Utilities/Audio MIDI Setup.app",
            "/Applications/Utilities/Audio MIDI Setup.app",
        ]
        for path in paths where FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
            return
        }
    }
}
