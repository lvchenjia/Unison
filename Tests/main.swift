import AppKit
import CoreAudio
import Foundation

// MARK: - Tiny test harness

var failures = 0
var checks = 0

func check(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL \(file):\(line): \(message)")
    }
}

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: StaticString = #file, line: UInt = #line) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL \(file):\(line): \(message) expected \(expected), got \(actual)")
    }
}

func checkClose(_ actual: Double, _ expected: Double, _ tolerance: Double = 0.0001, _ message: String = "", file: StaticString = #file, line: UInt = #line) {
    checks += 1
    if abs(actual - expected) > tolerance {
        failures += 1
        print("FAIL \(file):\(line): \(message) expected \(expected), got \(actual)")
    }
}

// MARK: - VolumeState tests

func testVolumeState() {
    var state = VolumeState()
    state.ratios = ["stale": 0.5]
    state.adopt(actual: ["a": 0.4, "b": 0.8])
    checkClose(state.master, 0.8, 0.0001, "adopt master")
    checkClose(state.ratios["a"] ?? -1, 0.5, 0.0001, "adopt ratio a")
    checkClose(state.ratios["b"] ?? -1, 1.0, 0.0001, "adopt ratio b")
    check(state.ratios["stale"] == nil, "adopt removes stale ratios")
    checkEqual(state.levels, ["a": 0.4, "b": 0.8], "adopt levels")
    checkEqual(state.muted, false, "adopt clears muted")

    state.adopt(actual: ["a": 0, "b": 0])
    checkClose(state.master, 0, 0.0001, "zero adopt master")
    checkClose(state.ratios["a"] ?? -1, 0.5, 0.0001, "zero adopt keeps ratio")
    checkClose(state.ratios["b"] ?? -1, 1.0, 0.0001, "zero adopt keeps ratio b")

    state.adopt(actual: ["a": 0.2, "b": 0.8])
    state.setMaster(0.5, controllable: ["a", "b"])
    checkClose(state.master, 0.5, 0.0001, "setMaster master")
    checkEqual(state.muted, false, "setMaster unmutes")
    checkClose(state.levels["a"] ?? -1, 0.125, 0.0001, "setMaster scales a")
    checkClose(state.levels["b"] ?? -1, 0.5, 0.0001, "setMaster scales b")

    let wasMuted = state.setLevel(for: "a", 0.3, controllable: ["a", "b"])
    checkEqual(wasMuted, false, "setLevel unmuted")
    checkClose(state.master, 0.5, 0.0001, "setLevel keeps louder master")
    checkClose(state.levels["a"] ?? -1, 0.3, 0.0001, "setLevel updates a")
    checkClose(state.levels["b"] ?? -1, 0.5, 0.0001, "setLevel leaves b")
    checkClose(state.ratios["a"] ?? -1, 0.6, 0.0001, "setLevel renormalises a")
    checkClose(state.ratios["b"] ?? -1, 1.0, 0.0001, "setLevel renormalises b")

    state.toggleMute(controllable: ["a", "b"])
    checkEqual(state.muted, true, "mute sets flag")
    checkEqual(state.levels, ["a": 0, "b": 0], "mute zeroes levels")

    let wasMuted2 = state.setLevel(for: "a", 0.4, controllable: ["a", "b"])
    checkEqual(wasMuted2, true, "setLevel while muted reports wasMuted")
    checkEqual(state.muted, false, "setLevel unmutes")
    checkClose(state.levels["a"] ?? -1, 0.4, 0.0001, "setLevel unmuted a")
    checkClose(state.levels["b"] ?? -1, 0.5, 0.0001, "setLevel restores b")

    state.toggleMute(controllable: ["a", "b"])
    checkEqual(state.muted, true, "mute again")
    state.toggleMute(controllable: ["a", "b"])
    checkEqual(state.muted, false, "unmute restores flag")
    checkClose(state.levels["a"] ?? -1, 0.4, 0.0001, "unmute restores a")
    checkClose(state.levels["b"] ?? -1, 0.5, 0.0001, "unmute restores b")

    var step = VolumeState()
    step.adopt(actual: ["a": 0.5])
    step.stepMaster(+1, fine: false, controllable: ["a"])
    checkClose(step.master, 0.5625, 0.0001, "step up normal")
    step.stepMaster(+1, fine: true, controllable: ["a"])
    checkClose(step.master, 0.5625 + 1.0 / 64.0, 0.0001, "step up fine")
    step.stepMaster(-1, fine: true, controllable: ["a"])
    checkClose(step.master, 0.5625, 0.0001, "step down fine")
    var clamp = VolumeState()
    clamp.master = 0.98
    clamp.ratios = ["a": 1]
    clamp.levels = ["a": 0.98]
    clamp.stepMaster(+1, fine: false, controllable: ["a"])
    checkClose(clamp.master, 1.0, 0.0001, "step clamps at 1")
    clamp.stepMaster(+1, fine: false, controllable: ["a"])
    checkClose(clamp.master, 1.0, 0.0001, "step stays at 1")
    clamp.master = 0
    clamp.levels = ["a": 0]
    clamp.stepMaster(-1, fine: false, controllable: ["a"])
    checkClose(clamp.master, 0.0, 0.0001, "step clamps at 0")

    let encoded = try! JSONEncoder().encode(SavedState(master: 0.8, ratios: ["a": 0.5, "b": 1.0], muted: false))
    let decoded = try! JSONDecoder().decode(SavedState.self, from: encoded)
    checkEqual(decoded, SavedState(master: 0.8, ratios: ["a": 0.5, "b": 1.0], muted: false), "SavedState roundtrip")

    var restored = VolumeState()
    let saved = SavedState(master: 0.8, ratios: ["a": 0.5, "b": 1.0], muted: true)
    check(restored.restore(saved: saved, actual: ["a": 0, "b": 0]), "restore muted saved state")
    checkEqual(restored.muted, true, "restore muted flag")
    checkClose(restored.master, 0.8, 0.0001, "restore master")
    checkEqual(restored.levels, ["a": 0, "b": 0], "restore effective levels")

    check(!restored.restore(saved: saved, actual: ["a": 0.4, "b": 0.8]), "restore rejects mismatch")
    check(!restored.restore(saved: SavedState(master: 0.8, ratios: ["a": 0.5], muted: false), actual: ["a": 0.4, "b": 0.8]), "restore rejects key mismatch")
    check(!restored.restore(saved: SavedState(master: .nan, ratios: ["a": 0.5, "b": 1.0], muted: false), actual: ["a": 0.4, "b": 0.8]), "restore rejects NaN")

    var drift = VolumeState()
    drift.levels = ["a": 0.5, "b": 0.5]
    check(!drift.hasDrift(actual: ["a": 0.515, "b": 0.49]), "drift within tolerance")
    check(drift.hasDrift(actual: ["a": 0.6, "b": 0.5]), "drift above tolerance")
}

// MARK: - Layout tests

func testLayout() {
    let single = SoundPanelLayout(showSubdeviceSliders: false, subdeviceControllable: [true, true], outputCount: 4)
    checkEqual(single.height, 263, "single height")
    checkEqual(single.titleFrame, CGRect(x: 14, y: 12, width: 160, height: 16), "title frame")
    checkEqual(single.mainSliderFrame, CGRect(x: 14, y: 28, width: 270, height: 40), "main slider frame")
    checkEqual(single.subdeviceRows.count, 0, "single has no sub rows")
    checkEqual(single.firstSeparatorFrame, CGRect(x: 14, y: 69, width: 270, height: 1), "single separator 1")
    checkEqual(single.headingFrame.minY, 78, "single heading y")
    checkEqual(single.outputRowFrames, [
        CGRect(x: 5, y: 97, width: 288, height: 32),
        CGRect(x: 5, y: 129, width: 288, height: 32),
        CGRect(x: 5, y: 161, width: 288, height: 32),
        CGRect(x: 5, y: 193, width: 288, height: 32),
    ], "single output rows")
    checkEqual(single.secondSeparatorFrame, CGRect(x: 5, y: 230, width: 288, height: 1), "single separator 2")
    checkEqual(single.settingsButtonFrame, CGRect(x: 14, y: 239, width: 80, height: 16), "single settings button")

    let multi = SoundPanelLayout(showSubdeviceSliders: true, subdeviceControllable: [true, true], outputCount: 4)
    checkEqual(multi.height, 335, "multi height")
    checkEqual(multi.subdeviceRows.count, 2, "multi sub rows")
    checkEqual(multi.subdeviceRows[0].rowFrame, CGRect(x: 0, y: 64, width: 298, height: 40), "sub row 0")
    checkEqual(multi.subdeviceRows[0].nameFrame, CGRect(x: 14, y: 76.5, width: 100, height: 15), "sub name 0")
    checkEqual(multi.subdeviceRows[0].sliderFrame, CGRect(x: 122, y: 64, width: 162, height: 40), "sub slider 0")
    checkEqual(multi.subdeviceRows[1].rowFrame, CGRect(x: 0, y: 100, width: 298, height: 40), "sub row 1")
    checkEqual(multi.firstSeparatorFrame.minY, 141, "multi separator 1")
    checkEqual(multi.headingFrame.minY, 150, "multi heading y")
    checkEqual(multi.outputRowFrames.first, CGRect(x: 5, y: 169, width: 288, height: 32), "multi output row 0")
    checkEqual(multi.outputRowFrames.last, CGRect(x: 5, y: 265, width: 288, height: 32), "multi output row 3")
    checkEqual(multi.secondSeparatorFrame.minY, 302, "multi separator 2")
    checkEqual(multi.settingsButtonFrame.minY, 311, "multi settings button")

    let oneSub = SoundPanelLayout(showSubdeviceSliders: true, subdeviceControllable: [true], outputCount: 4)
    checkEqual(oneSub.height, 299, "one sub height")
    checkEqual(oneSub.secondSeparatorFrame.minY, 266, "one sub separator 2")

    let uncontrollable = SoundPanelLayout(showSubdeviceSliders: true, subdeviceControllable: [false], outputCount: 1)
    check(uncontrollable.subdeviceRows[0].sliderFrame == nil, "uncontrollable has no slider")
    check(uncontrollable.subdeviceRows[0].noteFrame != nil, "uncontrollable has note")

    let noOutputs = SoundPanelLayout(showSubdeviceSliders: false, subdeviceControllable: [], outputCount: 0)
    checkEqual(noOutputs.height, 135, "zero output height")
    check(!noOutputs.outputRowFrames.contains { $0.height != 32 }, "output frames")

    let metrics = CapsuleSliderMetrics.soundPanel
    checkEqual(metrics.capsuleTop, 9, "capsule top")
    checkEqual(metrics.knobCenterX(value: 0, width: 270), 11, "knob center x at 0")
    checkEqual(metrics.knobCenterX(value: 1, width: 270), 259, "knob center x at 1")
    checkEqual(metrics.knobCenterX(value: 0.5, width: 270), 135, "knob center x at 0.5")
    checkEqual(metrics.knobRect(value: 0.5, width: 270), CGRect(x: 115, y: 0, width: 40, height: 40), "knob rect at 0.5")
    checkClose(metrics.value(forX: 135, width: 270), 0.5, 0.0001, "value for x")
    checkClose(metrics.value(forX: -20, width: 270), 0, 0.0001, "value clamps low")
    checkClose(metrics.value(forX: 400, width: 270), 1, 0.0001, "value clamps high")
}

// MARK: - Model tests with a fake audio backend

final class FakeAudio: VolumeAudioBackend {
    var deviceList: [AudioDeviceInfo] = []
    var defaultID: AudioDeviceID = 0
    var multiIDs: Set<AudioDeviceID> = []
    var subDeviceIDsMap: [AudioDeviceID: [AudioDeviceID]] = [:]
    var subInfos: [AudioDeviceID: SubDeviceInfo] = [:]
    var outputList: [OutputDeviceInfo] = []
    var volumes: [AudioDeviceID: Float] = [:]
    var setCalls: [(AudioDeviceID, Float)] = []
    var setDefaultSucceeds = true

    var defaultHandler: (() -> Void)?
    var devicesHandler: (() -> Void)?
    var volumeHandlers: [(id: Int, deviceID: AudioDeviceID, handler: () -> Void)] = []
    private var nextListenerID = 0

    func triggerVolume(deviceID: AudioDeviceID) {
        for entry in volumeHandlers where entry.deviceID == deviceID {
            entry.handler()
        }
    }

    func allDevices() -> [AudioDeviceInfo] { deviceList }
    func defaultOutputDevice() -> AudioDeviceID { defaultID }
    @discardableResult func setDefaultOutputDevice(_ id: AudioDeviceID) -> Bool {
        guard setDefaultSucceeds else { return false }
        defaultID = id
        return true
    }
    func isMultiOutput(_ id: AudioDeviceID) -> Bool { multiIDs.contains(id) }
    func subDeviceIDs(of aggregate: AudioDeviceID) -> [AudioDeviceID] { subDeviceIDsMap[aggregate] ?? [] }
    func subDeviceInfo(for id: AudioDeviceID) -> SubDeviceInfo {
        subInfos[id] ?? SubDeviceInfo(id: "device-\(id)", deviceID: id, name: "Device \(id)",
                                      elements: [0], usesMain: true, controllable: false, isBuiltIn: false, note: nil)
    }
    func outputDevices() -> [OutputDeviceInfo] { outputList }
    func getVolume(_ id: AudioDeviceID, elements: [UInt32], usesMain: Bool) -> Float? { volumes[id] ?? 0 }
    @discardableResult func setVolume(_ id: AudioDeviceID, elements: [UInt32], usesMain: Bool, value: Float) -> Bool {
        volumes[id] = value
        setCalls.append((id, value))
        return true
    }
    func addDefaultOutputListener(_ handler: @escaping () -> Void) -> AudioListenerToken? {
        defaultHandler = handler
        return FakeCancelToken { [weak self] in self?.defaultHandler = nil }
    }
    func addDevicesListener(_ handler: @escaping () -> Void) -> AudioListenerToken? {
        devicesHandler = handler
        return FakeCancelToken { [weak self] in self?.devicesHandler = nil }
    }
    func addVolumeListener(deviceID: AudioDeviceID, element: UInt32, handler: @escaping () -> Void) -> AudioListenerToken? {
        nextListenerID += 1
        let id = nextListenerID
        volumeHandlers.append((id, deviceID, handler))
        return FakeCancelToken { [weak self] in
            self?.volumeHandlers.removeAll { $0.id == id }
        }
    }
}

final class FakeCancelToken: AudioListenerToken {
    private var cancellation: (() -> Void)?
    init(_ cancellation: @escaping () -> Void) { self.cancellation = cancellation }
    func cancel() {
        let block = cancellation
        cancellation = nil
        block?()
    }
    deinit { cancel() }
}

final class FakeFeedback: VolumeFeedbackPlaying {
    var count = 0
    func play() { count += 1 }
}

final class FakeLoginItem: LaunchAtLoginHandling {
    var isEnabled = false
    var needsApproval = false
    var setResult = true
    var lastSet: Bool?
    @discardableResult func set(_ enabled: Bool) -> Bool {
        lastSet = enabled
        if setResult { isEnabled = enabled }
        return setResult
    }
}

struct ModelFixture {
    let audio = FakeAudio()
    let defaults: UserDefaults
    let feedback = FakeFeedback()
    let login = FakeLoginItem()

    init() {
        let suite = "MultiVolTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        let multi = AudioDeviceInfo(id: 53, uid: "multi-uid", name: "多输出设备", transport: 0)
        let edifier = AudioDeviceInfo(id: 80, uid: "edifier-uid", name: "EDIFIER M16+", transport: 0)
        let builtin = AudioDeviceInfo(id: 90, uid: "builtin-uid", name: "Mac mini扬声器", transport: kAudioDeviceTransportTypeBuiltIn)

        audio.deviceList = [edifier, builtin, multi]
        audio.defaultID = 53
        audio.multiIDs = [53]
        audio.subDeviceIDsMap = [53: [80, 90]]
        audio.subInfos = [
            80: SubDeviceInfo(id: "edifier-uid", deviceID: 80, name: "EDIFIER M16+", elements: [0], usesMain: true, controllable: true, isBuiltIn: false, note: nil),
            90: SubDeviceInfo(id: "builtin-uid", deviceID: 90, name: "Mac mini扬声器", elements: [0], usesMain: true, controllable: true, isBuiltIn: true, note: nil),
        ]
        audio.outputList = [
            OutputDeviceInfo(id: 90, uid: "builtin-uid", name: "Mac mini扬声器", isBuiltIn: true, isMultiOutput: false, controllable: true, elements: [0], usesMain: true),
            OutputDeviceInfo(id: 80, uid: "edifier-uid", name: "EDIFIER M16+", isBuiltIn: false, isMultiOutput: false, controllable: true, elements: [0], usesMain: true),
            OutputDeviceInfo(id: 53, uid: "multi-uid", name: "多输出设备", isBuiltIn: false, isMultiOutput: true, controllable: true, elements: [0], usesMain: true),
        ]
        audio.volumes = [80: 0.4, 90: 0.8]
    }

    @MainActor func makeModel() -> VolumeModel {
        VolumeModel(audio: audio, defaults: defaults, feedback: feedback, loginItem: login, isTrusted: { false })
    }
}

@MainActor
func testModel() {
    let fixture = ModelFixture()
    let model = fixture.makeModel()
    var hudEvents: [(Double, Bool)] = []
    var changes = 0
    model.onShowHUD = { level, muted in hudEvents.append((level, muted)) }
    model.onStateChange = { changes += 1 }

    checkEqual(model.controlled?.id, 53, "controlled multi output")
    checkEqual(model.subdevices.map(\.id), ["edifier-uid", "builtin-uid"], "subdevice order")
    checkClose(model.master, 0.8, 0.0001, "initial master")
    checkClose(model.level(for: "edifier-uid"), 0.4, 0.0001, "initial edifier level")
    checkClose(model.level(for: "builtin-uid"), 0.8, 0.0001, "initial builtin level")
    checkEqual(model.isDefaultOutput, true, "default is multi")
    checkEqual(model.outputDevices.count, 3, "output device count")
    checkEqual(model.activeOutputID, 53, "active output id")
    checkClose(model.activeSliderValue, 0.8, 0.0001, "active slider uses master")
    checkEqual(model.shouldInterceptVolumeKeys, true, "intercept on multi")

    model.setMaster(0.5)
    checkClose(model.master, 0.5, 0.0001, "setMaster master")
    checkClose(model.level(for: "edifier-uid"), 0.25, 0.0001, "setMaster edifier")
    checkClose(model.level(for: "builtin-uid"), 0.5, 0.0001, "setMaster builtin")
    checkClose(Double(fixture.audio.volumes[80] ?? 0), 0.25, 0.0001, "writes edifier hardware")
    checkClose(Double(fixture.audio.volumes[90] ?? 0), 0.5, 0.0001, "writes builtin hardware")

    model.setLevel(for: "edifier-uid", 0.3)
    checkClose(model.master, 0.5, 0.0001, "setLevel master")
    checkClose(model.level(for: "edifier-uid"), 0.3, 0.0001, "setLevel edifier")
    checkClose(Double(fixture.audio.volumes[80] ?? 0), 0.3, 0.0001, "setLevel writes target")

    let feedbackBefore = fixture.feedback.count
    checkEqual(model.handleMediaKey(.mute, down: true, modifiers: []), true, "mute key consumed")
    checkEqual(model.muted, true, "muted flag")
    checkEqual(model.levels, ["edifier-uid": 0, "builtin-uid": 0], "mute zeroes levels")
    checkClose(Double(fixture.audio.volumes[80] ?? -1), 0, 0.0001, "mute writes zero")
    checkEqual(hudEvents.count, 1, "mute shows HUD")
    checkEqual(hudEvents.last?.0, 0, "mute HUD level 0")
    checkEqual(hudEvents.last?.1, true, "mute HUD muted")
    checkEqual(fixture.feedback.count, feedbackBefore + 1, "mute plays feedback")

    checkEqual(model.handleMediaKey(.mute, down: false, modifiers: []), true, "mute key-up consumed")
    checkEqual(hudEvents.count, 1, "key-up does not show HUD")
    checkEqual(fixture.feedback.count, feedbackBefore + 1, "key-up does not play feedback")

    checkEqual(model.handleMediaKey(.mute, down: true, modifiers: []), true, "unmute key consumed")
    checkEqual(model.muted, false, "unmuted flag")
    checkClose(model.master, 0.5, 0.0001, "unmute master")
    checkClose(model.level(for: "edifier-uid"), 0.3, 0.0001, "unmute restores edifier")
    checkClose(model.level(for: "builtin-uid"), 0.5, 0.0001, "unmute restores builtin")
    checkEqual(hudEvents.last?.1, false, "unmute HUD")

    checkEqual(model.handleMediaKey(.up, down: true, modifiers: []), true, "up key consumed")
    checkClose(model.master, 0.5625, 0.0001, "normal up step")
    checkEqual(model.handleMediaKey(.up, down: true, modifiers: [.option, .shift]), true, "fine up consumed")
    checkClose(model.master, 0.5625 + 1.0 / 64.0, 0.00001, "fine up step")
    checkEqual(model.handleMediaKey(.down, down: true, modifiers: []), true, "down key consumed")
    checkClose(model.master, 0.5625, 0.0001, "normal down step")

    let fbBeforeSlider = fixture.feedback.count
    model.playSliderFeedback()
    checkEqual(fixture.feedback.count, fbBeforeSlider + 1, "slider feedback counted")

    // Switch to a single device: slider drives that device directly and keys pass through.
    let changesBeforeSelect = changes
    model.selectOutput(80)
    check(changes > changesBeforeSelect, "select notifies")
    checkEqual(model.activeOutputID, 80, "single output active id")
    checkEqual(model.isDefaultOutput, false, "single output not default multi")
    checkEqual(model.activeOutputIsMultiOutput, false, "active output not multi")
    checkEqual(model.shouldInterceptVolumeKeys, false, "no interception on single output")
    checkEqual(model.handleMediaKey(.up, down: true, modifiers: []), false, "single output key passes through")
    checkClose(model.activeSliderValue, 0.3375, 0.0001, "single slider reads hardware")

    let hudBefore = hudEvents.count
    let fbBefore = fixture.feedback.count
    model.setActiveSliderValue(0.75)
    checkClose(model.activeOutputVolume, 0.75, 0.0001, "single slider volume")
    check(closeTo(fixture.audio.volumes[80] ?? 0, 0.75), "single slider writes hardware")
    checkEqual(hudEvents.count, hudBefore, "single slider does not show HUD")
    checkEqual(fixture.feedback.count, fbBefore, "single slider change does not play feedback")

    // External drift is picked up through the hardware listener and debounce.
    fixture.audio.volumes[80] = 0.6
    fixture.audio.triggerVolume(deviceID: 80)
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    checkClose(model.activeOutputVolume, 0.6, 0.0001, "external volume drift updates active volume")

    // Login item and error state.
    model.setLaunchAtLogin(true)
    checkEqual(fixture.login.lastSet, true, "login item set")
    checkEqual(model.launchAtLogin, true, "login item state")
    fixture.login.setResult = false
    model.setLaunchAtLogin(true)
    check(model.lastError != nil, "login failure sets error")
    fixture.login.setResult = true
    model.setLaunchAtLogin(false)
    checkEqual(model.lastError, nil, "login success clears error")

    // Permission updates only notify on change.
    let changesBeforePermission = changes
    model.updatePermission(trusted: false, tapRunning: false)
    checkEqual(changes, changesBeforePermission, "unchanged permission does not notify")
    model.updatePermission(trusted: true, tapRunning: true)
    check(changes > changesBeforePermission, "permission change notifies")

    // Select output back to the multi-output device; hardware drift wins over saved state.
    model.selectOutput(53)
    checkEqual(model.activeOutputID, 53, "multi output reselected")
    // edifier hardware was changed externally to 0.6, builtin is still 0.5
    checkClose(model.master, 0.6, 0.0001, "reselect adopts drifted hardware")
    checkClose(model.level(for: "edifier-uid"), 0.6, 0.0001, "reselect edifier level")
    checkClose(model.level(for: "builtin-uid"), 0.5625, 0.0001, "reselect builtin level")

    // Listener token cancellation on deinit is safe.
    _ = model.controlled
}

func closeTo(_ a: Float, _ b: Double) -> Bool {
    abs(Double(a) - b) < 0.001
}

// MARK: - Run

@MainActor
func runAll() {
    testVolumeState()
    testLayout()
    testModel()
}

MainActor.assumeIsolated {
    runAll()
}

if failures == 0 {
    print("PASS: \(checks) checks")
    exit(0)
} else {
    print("FAILED: \(failures) of \(checks) checks")
    exit(1)
}
