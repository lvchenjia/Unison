import AppKit
import ApplicationServices
import Combine
import CoreAudio
import Foundation

struct SavedState: Codable {
    var master: Double
    var ratios: [String: Double]
    var muted: Bool
}

/// Owns the volume state for the active Multi-Output Device.
///
/// The Multi-Output Device itself has no volume property, so the model never tries to
/// set one. Instead it writes the same relative level to each real sub-device, which
/// is exactly what Audio MIDI Setup does when you drag the individual sliders.
final class VolumeModel: ObservableObject {
    // MARK: Published UI state

    @Published private(set) var multiOutputs: [AudioDeviceInfo] = []
    @Published private(set) var controlled: AudioDeviceInfo?
    @Published private(set) var subdevices: [SubDeviceInfo] = []
    /// 0...1, represents the level of the loudest sub-device.
    @Published private(set) var master: Double = 0
    @Published private(set) var muted: Bool = false
    /// Effective scalar per controllable sub-device (all zero while muted).
    @Published private(set) var levels: [String: Double] = [:]
    @Published private(set) var isDefaultOutput: Bool = false
    @Published private(set) var currentDefaultName: String = ""
    @Published private(set) var keyTapRunning: Bool = false
    @Published private(set) var accessibilityTrusted: Bool = false
    @Published private(set) var launchAtLogin: Bool = false
    @Published private(set) var launchAtLoginNeedsApproval: Bool = false
    @Published private(set) var lastError: String?

    /// Rows of the Sound panel's "输出" list.
    @Published private(set) var outputDevices: [OutputDeviceInfo] = []
    /// Currently selected system output device.
    @Published private(set) var activeOutputID: AudioDeviceID = 0
    /// Volume of the active output when it is a regular (non multi-output) device.
    @Published private(set) var activeOutputVolume: Double = 0

    @Published var volumeKeysEnabled: Bool {
        didSet {
            guard oldValue != volumeKeysEnabled else { return }
            UserDefaults.standard.set(volumeKeysEnabled, forKey: Keys.volumeKeysEnabled)
            onStateChange?()
        }
    }

    /// Called whenever the menu bar icon should be refreshed.
    var onStateChange: (() -> Void)?
    /// Called when the on-screen HUD should be shown (level, muted).
    var onShowHUD: ((Double, Bool) -> Void)?

    // MARK: Private state

    private enum Keys {
        static let volumeKeysEnabled = "volumeKeysEnabled"
        static let autoPromptKey = "didAutoPrompt"
        static let statePrefix = "state."
    }

    /// Relative balance between sub-devices, normalised so the max is 1.0.
    private var ratios: [String: Double] = [:]
    /// True while we are writing volumes ourselves, to ignore our own HAL notifications.
    private var isApplying = false
    private var externalDebounce: DispatchWorkItem?
    private var devicesDebounce: DispatchWorkItem?

    private var defaultOutputBlock: AudioObjectPropertyListenerBlock?
    private var devicesBlock: AudioObjectPropertyListenerBlock?

    private struct VolumeListener {
        let deviceID: AudioDeviceID
        let element: UInt32
        let block: AudioObjectPropertyListenerBlock
    }
    private var volumeListeners: [VolumeListener] = []
    private var activeVolumeListeners: [VolumeListener] = []
    private var activeListenerDeviceID: AudioDeviceID = 0
    private var activeVolumeDebounce: DispatchWorkItem?

    static let volumeTolerance = 0.02

    // MARK: - Lifecycle

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Keys.volumeKeysEnabled) == nil {
            volumeKeysEnabled = true
        } else {
            volumeKeysEnabled = defaults.bool(forKey: Keys.volumeKeysEnabled)
        }
        let status = LaunchAtLogin.status
        launchAtLogin = status == .enabled
        launchAtLoginNeedsApproval = status == .requiresApproval
        accessibilityTrusted = AXIsProcessTrusted()
        installSystemListeners()
        refreshAll()
    }

    deinit {
        removeVolumeListeners()
        removeActiveVolumeListener()
        if let block = defaultOutputBlock {
            var a = AudioControl.addr(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(AudioControl.system, &a, DispatchQueue.main, block)
        }
        if let block = devicesBlock {
            var a = AudioControl.addr(kAudioHardwarePropertyDevices)
            AudioObjectRemovePropertyListenerBlock(AudioControl.system, &a, DispatchQueue.main, block)
        }
    }

    // MARK: - Queries used by the UI

    var controllableSubdevices: [SubDeviceInfo] {
        subdevices.filter { $0.controllable }
    }

    var hasControllableDevices: Bool {
        subdevices.contains { $0.controllable }
    }

    var shouldInterceptVolumeKeys: Bool {
        volumeKeysEnabled && isDefaultOutput && hasControllableDevices
    }

    func level(for uid: String) -> Double {
        levels[uid] ?? 0
    }

    var didAutoPrompt: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.autoPromptKey) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.autoPromptKey) }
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
        if activeOutputIsMultiOutput { return muted ? 0 : master }
        return activeOutputVolume
    }

    /// Drag handler for that slider: drives the multi-output master when the
    /// multi-output device is selected, otherwise the selected device directly.
    func setActiveSliderValue(_ value: Double) {
        let v = min(max(value, 0), 1)
        if activeOutputIsMultiOutput {
            setMaster(v)
        } else {
            setActiveOutputVolume(v)
        }
    }

    func setActiveOutputVolume(_ value: Double) {
        guard let active = activeOutput, !active.isMultiOutput, active.controllable else { return }
        let v = min(max(value, 0), 1)
        activeOutputVolume = v
        isApplying = true
        _ = AudioControl.setVolume(active.id, elements: active.elements, usesMain: active.usesMain, value: Float(v))
        isApplying = false
    }

    /// Row click in the "输出" list: switch the system output.
    func selectOutput(_ id: AudioDeviceID) {
        guard id != activeOutputID else { return }
        if AudioControl.setDefaultOutputDevice(id) {
            lastError = nil
            refreshAll()
        } else {
            lastError = "无法切换系统输出"
        }
    }

    // MARK: - System listeners

    private func installSystemListeners() {
        if defaultOutputBlock == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.refreshAll()
            }
            var a = AudioControl.addr(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectAddPropertyListenerBlock(AudioControl.system, &a, DispatchQueue.main, block)
            defaultOutputBlock = block
        }
        if devicesBlock == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.scheduleDevicesRefresh()
            }
            var a = AudioControl.addr(kAudioHardwarePropertyDevices)
            AudioObjectAddPropertyListenerBlock(AudioControl.system, &a, DispatchQueue.main, block)
            devicesBlock = block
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
        let all = AudioControl.allDevices()
        let multis = all.filter { AudioControl.isMultiOutput($0.id) }
        if multiOutputs != multis { multiOutputs = multis }

        let defaultID = AudioControl.defaultOutputDevice()
        let defaultName = all.first(where: { $0.id == defaultID })?.name ?? "未知设备"
        if currentDefaultName != defaultName { currentDefaultName = defaultName }
        let defaultMulti = multis.first(where: { $0.id == defaultID })

        let target: AudioDeviceInfo? = defaultMulti
            ?? multis.first(where: { $0.id == controlled?.id })
            ?? multis.first

        guard let target else {
            if controlled != nil {
                removeVolumeListeners()
                controlled = nil
                subdevices = []
                master = 0
                muted = false
                levels = [:]
                ratios = [:]
                isDefaultOutput = false
                lastError = nil
                onStateChange?()
            } else if isDefaultOutput {
                isDefaultOutput = false
            }
            syncOutputs(defaultID: defaultID)
            return
        }

        let newSubs = AudioControl.subDeviceIDs(of: target.id).map { AudioControl.subDeviceInfo(for: $0) }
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
            onStateChange?()
        }

        syncOutputs(defaultID: defaultID)
    }

    // MARK: - Output list & active (non multi-output) device

    private func syncOutputs(defaultID: AudioDeviceID) {
        let list = AudioControl.outputDevices()
        if outputDevices != list { outputDevices = list }
        if activeOutputID != defaultID { activeOutputID = defaultID }

        let active = outputDevices.first { $0.id == defaultID }
        if let active, !active.isMultiOutput, active.controllable {
            if activeListenerDeviceID != active.id {
                removeActiveVolumeListener()
                installActiveVolumeListener(for: active)
            }
            let value = Double(AudioControl.getVolume(active.id, elements: active.elements, usesMain: active.usesMain) ?? 0)
            if abs(value - activeOutputVolume) > 0.0005 { activeOutputVolume = value }
        } else {
            removeActiveVolumeListener()
            if activeOutputVolume != 0 { activeOutputVolume = 0 }
        }
    }

    private func installActiveVolumeListener(for device: OutputDeviceInfo) {
        activeListenerDeviceID = device.id
        let queue = DispatchQueue.main
        for el in device.elements {
            var a = AudioControl.addr(kAudioDevicePropertyVolumeScalar, AudioControl.outputScope, el)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.scheduleActiveVolumeRead()
            }
            if AudioObjectAddPropertyListenerBlock(device.id, &a, queue, block) == noErr {
                activeVolumeListeners.append(VolumeListener(deviceID: device.id, element: el, block: block))
            }
        }
    }

    private func removeActiveVolumeListener() {
        var a = AudioControl.addr(kAudioDevicePropertyVolumeScalar, AudioControl.outputScope, 0)
        for l in activeVolumeListeners {
            a.mElement = l.element
            AudioObjectRemovePropertyListenerBlock(l.deviceID, &a, DispatchQueue.main, l.block)
        }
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
            let value = Double(AudioControl.getVolume(active.id, elements: active.elements, usesMain: active.usesMain) ?? 0)
            if abs(value - self.activeOutputVolume) > 0.0005 { self.activeOutputVolume = value }
        }
        activeVolumeDebounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    // MARK: - Loading / saving state

    private func savedStateKey(_ uid: String) -> String {
        Keys.statePrefix + uid
    }

    private func loadSavedState() -> SavedState? {
        guard let uid = controlled?.uid,
              let data = UserDefaults.standard.data(forKey: savedStateKey(uid)) else { return nil }
        return try? JSONDecoder().decode(SavedState.self, from: data)
    }

    private func saveState() {
        guard let uid = controlled?.uid else { return }
        let state = SavedState(master: master, ratios: ratios, muted: muted)
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: savedStateKey(uid))
        }
    }

    private func readHardwareLevels() -> [String: Double] {
        var actual: [String: Double] = [:]
        for s in subdevices where s.controllable {
            let v = AudioControl.getVolume(s.deviceID, elements: s.elements, usesMain: s.usesMain) ?? 0
            actual[s.id] = Double(v)
        }
        return actual
    }

    /// Reads the real device volumes and restores saved state only if it still matches
    /// what the hardware reports. Otherwise the hardware wins (e.g. the app was quit
    /// and the user moved a knob in the meantime).
    private func loadState() {
        let actual = readHardwareLevels()
        let uids = Set(actual.keys)

        if let saved = loadSavedState(),
           Set(saved.ratios.keys) == uids,
           saved.master.isFinite, saved.master >= 0, saved.master <= 1 {
            let effective = saved.ratios.mapValues { saved.muted ? 0 : saved.master * $0 }
            let matches = uids.allSatisfy { uid in
                abs((effective[uid] ?? 0) - (actual[uid] ?? 0)) <= Self.volumeTolerance
            }
            if matches {
                master = saved.master
                ratios = saved.ratios
                muted = saved.muted
                levels = effective
                return
            }
        }

        adoptActual(actual)
        saveState()
    }

    /// Takes the hardware levels as the new truth and derives master/ratios from them.
    private func adoptActual(_ actual: [String: Double]) {
        muted = false
        let maxLevel = actual.values.max() ?? 0
        let uids = Array(actual.keys)
        if maxLevel > 0.0001 {
            master = maxLevel
            for (uid, value) in actual {
                ratios[uid] = min(max(value / maxLevel, 0), 1)
            }
            levels = actual
        } else {
            master = 0
            if Set(ratios.keys) != Set(uids) {
                for uid in uids { ratios[uid] = 1 }
            }
            levels = actual
        }
    }

    // MARK: - Applying volumes

    private func applyAll() {
        isApplying = true
        defer { isApplying = false }
        for s in subdevices where s.controllable {
            let value = Float(levels[s.id] ?? 0)
            _ = AudioControl.setVolume(s.deviceID, elements: s.elements, usesMain: s.usesMain, value: value)
        }
    }

    private func applyOne(_ uid: String) {
        guard let s = subdevices.first(where: { $0.id == uid && $0.controllable }) else { return }
        isApplying = true
        defer { isApplying = false }
        _ = AudioControl.setVolume(s.deviceID, elements: s.elements, usesMain: s.usesMain, value: Float(levels[uid] ?? 0))
    }

    // MARK: - User actions

    func setMaster(_ value: Double) {
        guard hasControllableDevices else { return }
        let v = min(max(value, 0), 1)
        var newLevels: [String: Double] = [:]
        for s in subdevices where s.controllable {
            newLevels[s.id] = v * (ratios[s.id] ?? 1)
        }
        master = v
        muted = false
        levels = newLevels
        applyAll()
        saveState()
        onStateChange?()
    }

    /// Called when one device's own slider is moved. The other devices stay put.
    func setLevel(for uid: String, _ value: Double) {
        guard let target = subdevices.first(where: { $0.id == uid && $0.controllable }) else { return }
        let v = min(max(value, 0), 1)
        let wasMuted = muted
        muted = false

        var newLevels: [String: Double] = [:]
        for s in subdevices where s.controllable {
            if s.id == target.id {
                newLevels[s.id] = v
            } else if wasMuted {
                newLevels[s.id] = master * (ratios[s.id] ?? 1)
            } else {
                newLevels[s.id] = levels[s.id] ?? 0
            }
        }

        let newMaster = newLevels.values.max() ?? 0
        levels = newLevels
        if newMaster > 0.0001 {
            master = newMaster
            for (key, value) in newLevels {
                ratios[key] = min(max(value / newMaster, 0), 1)
            }
        } else {
            master = 0
        }

        if wasMuted {
            applyAll()
        } else {
            applyOne(target.id)
        }
        saveState()
        onStateChange?()
    }

    func toggleMute() {
        guard hasControllableDevices else { return }
        muted.toggle()
        if muted {
            levels = Dictionary(uniqueKeysWithValues: controllableSubdevices.map { ($0.id, 0) })
        } else {
            var newLevels: [String: Double] = [:]
            for s in subdevices where s.controllable {
                newLevels[s.id] = master * (ratios[s.id] ?? 1)
            }
            levels = newLevels
        }
        applyAll()
        saveState()
        onStateChange?()
    }

    func switchToControlledOutput() {
        guard let target = controlled else { return }
        guard AudioControl.setDefaultOutputDevice(target.id) else {
            lastError = "无法切换系统输出，请手动在控制中心切换"
            return
        }
        refreshAll()
        applyAll()
    }

    // MARK: - Media keys

    /// Returns true when the key event should be swallowed.
    func handleMediaKey(_ key: VolumeKey, down: Bool, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard shouldInterceptVolumeKeys else { return false }
        guard down else { return true } // consume the matching key-up as well
        let fine = modifiers.contains(.option) && modifiers.contains(.shift)
        switch key {
        case .up:
            stepMaster(+1, fine: fine)
        case .down:
            stepMaster(-1, fine: fine)
        case .mute:
            toggleMute()
        }
        playVolumeFeedbackIfNeeded()
        onShowHUD?(muted ? 0 : master, muted)
        return true
    }

    // MARK: - Volume feedback sound

    /// Same sound the system plays when changing volume with the keys
    /// (BezelServices volume.aiff), honouring "Play feedback when volume is changed".
    private static let volumeFeedbackSound: NSSound? = {
        let path = "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff"
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return NSSound(contentsOfFile: path, byReference: true)
    }()

    /// Plays the feedback sound once when a slider drag ends (mouse up).
    func playSliderFeedback() {
        playVolumeFeedbackIfNeeded()
    }

    private func playVolumeFeedbackIfNeeded() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "com.apple.sound.beep.feedback") != nil,
           !defaults.bool(forKey: "com.apple.sound.beep.feedback") { return }
        guard let sound = Self.volumeFeedbackSound else { return }
        if defaults.object(forKey: "com.apple.sound.beep.volume") != nil {
            sound.volume = Float(min(max(defaults.double(forKey: "com.apple.sound.beep.volume"), 0), 1))
        }
        sound.stop()
        sound.play()
    }

    private func stepMaster(_ direction: Int, fine: Bool) {
        let denom: Double = fine ? 64 : 16
        let current = min(max(master, 0), 1)
        var ticks: Double
        if direction > 0 {
            ticks = floor(current * denom + 0.0001) + 1
        } else {
            ticks = ceil(current * denom - 0.0001) - 1
        }
        ticks = min(max(ticks, 0), denom)
        setMaster(ticks / denom)
    }

    // MARK: - Sub-device change notifications

    private func installVolumeListeners() {
        let queue = DispatchQueue.main
        for s in subdevices where s.controllable {
            for el in s.elements {
                var a = AudioControl.addr(kAudioDevicePropertyVolumeScalar, AudioControl.outputScope, el)
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    self?.scheduleHardwareResync()
                }
                if AudioObjectAddPropertyListenerBlock(s.deviceID, &a, queue, block) == noErr {
                    volumeListeners.append(VolumeListener(deviceID: s.deviceID, element: el, block: block))
                }
            }
        }
    }

    private func removeVolumeListeners() {
        var a = AudioControl.addr(kAudioDevicePropertyVolumeScalar, AudioControl.outputScope, 0)
        for l in volumeListeners {
            a.mElement = l.element
            AudioObjectRemovePropertyListenerBlock(l.deviceID, &a, DispatchQueue.main, l.block)
        }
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
        var drifted = false
        for (uid, value) in actual {
            if abs(value - (levels[uid] ?? 0)) > Self.volumeTolerance {
                drifted = true
                break
            }
        }
        guard drifted else { return }
        adoptActual(actual)
        saveState()
        onStateChange?()
    }

    // MARK: - Permissions & misc actions

    func updatePermission(trusted: Bool, tapRunning: Bool) {
        if accessibilityTrusted != trusted { accessibilityTrusted = trusted }
        if keyTapRunning != tapRunning { keyTapRunning = tapRunning }
    }

    func refreshLaunchAtLoginState() {
        let status = LaunchAtLogin.status
        launchAtLogin = status == .enabled
        launchAtLoginNeedsApproval = status == .requiresApproval
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let ok = LaunchAtLogin.set(enabled)
        refreshLaunchAtLoginState()
        if !ok {
            lastError = "无法设置登录时启动，请把 MultiVol 放到“应用程序”文件夹后再试"
        } else {
            lastError = nil
        }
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
