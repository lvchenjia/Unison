import CoreAudio
import Foundation

protocol AudioListenerToken: AnyObject {
    func cancel()
}

/// The subset of CoreAudio used by VolumeModel, abstracted so the model can be
/// exercised with a fake backend in tests.
protocol VolumeAudioBackend {
    func allDevices() -> [AudioDeviceInfo]
    func defaultOutputDevice() -> AudioDeviceID
    @discardableResult func setDefaultOutputDevice(_ id: AudioDeviceID) -> Bool
    func isMultiOutput(_ id: AudioDeviceID) -> Bool
    func subDeviceIDs(of aggregate: AudioDeviceID) -> [AudioDeviceID]
    func subDeviceInfo(for id: AudioDeviceID) -> SubDeviceInfo
    func outputDevices() -> [OutputDeviceInfo]
    func getVolume(_ id: AudioDeviceID, elements: [UInt32], usesMain: Bool) -> Float?
    @discardableResult func setVolume(_ id: AudioDeviceID, elements: [UInt32], usesMain: Bool, value: Float) -> Bool

    func addDefaultOutputListener(_ handler: @escaping () -> Void) -> AudioListenerToken?
    func addDevicesListener(_ handler: @escaping () -> Void) -> AudioListenerToken?
    func addVolumeListener(deviceID: AudioDeviceID, element: UInt32, handler: @escaping () -> Void) -> AudioListenerToken?
}

final class CoreAudioListenerToken: AudioListenerToken {
    private var cancellation: (() -> Void)?

    init(_ cancellation: @escaping () -> Void) {
        self.cancellation = cancellation
    }

    func cancel() {
        let block = cancellation
        cancellation = nil
        block?()
    }

    deinit {
        cancel()
    }
}

struct CoreAudioBackend: VolumeAudioBackend {
    func allDevices() -> [AudioDeviceInfo] {
        AudioControl.allDevices()
    }

    func defaultOutputDevice() -> AudioDeviceID {
        AudioControl.defaultOutputDevice()
    }

    @discardableResult
    func setDefaultOutputDevice(_ id: AudioDeviceID) -> Bool {
        AudioControl.setDefaultOutputDevice(id)
    }

    func isMultiOutput(_ id: AudioDeviceID) -> Bool {
        AudioControl.isMultiOutput(id)
    }

    func subDeviceIDs(of aggregate: AudioDeviceID) -> [AudioDeviceID] {
        AudioControl.subDeviceIDs(of: aggregate)
    }

    func subDeviceInfo(for id: AudioDeviceID) -> SubDeviceInfo {
        AudioControl.subDeviceInfo(for: id)
    }

    func outputDevices() -> [OutputDeviceInfo] {
        AudioControl.outputDevices()
    }

    func getVolume(_ id: AudioDeviceID, elements: [UInt32], usesMain: Bool) -> Float? {
        AudioControl.getVolume(id, elements: elements, usesMain: usesMain)
    }

    @discardableResult
    func setVolume(_ id: AudioDeviceID, elements: [UInt32], usesMain: Bool, value: Float) -> Bool {
        AudioControl.setVolume(id, elements: elements, usesMain: usesMain, value: value)
    }

    func addDefaultOutputListener(_ handler: @escaping () -> Void) -> AudioListenerToken? {
        var address = AudioControl.addr(kAudioHardwarePropertyDefaultOutputDevice)
        let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
        guard AudioObjectAddPropertyListenerBlock(AudioControl.system, &address, DispatchQueue.main, block) == noErr else {
            return nil
        }
        return CoreAudioListenerToken {
            var address = AudioControl.addr(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(AudioControl.system, &address, DispatchQueue.main, block)
        }
    }

    func addDevicesListener(_ handler: @escaping () -> Void) -> AudioListenerToken? {
        var address = AudioControl.addr(kAudioHardwarePropertyDevices)
        let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
        guard AudioObjectAddPropertyListenerBlock(AudioControl.system, &address, DispatchQueue.main, block) == noErr else {
            return nil
        }
        return CoreAudioListenerToken {
            var address = AudioControl.addr(kAudioHardwarePropertyDevices)
            AudioObjectRemovePropertyListenerBlock(AudioControl.system, &address, DispatchQueue.main, block)
        }
    }

    func addVolumeListener(deviceID: AudioDeviceID, element: UInt32, handler: @escaping () -> Void) -> AudioListenerToken? {
        var address = AudioControl.addr(kAudioDevicePropertyVolumeScalar, AudioControl.outputScope, element)
        let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
        guard AudioObjectAddPropertyListenerBlock(deviceID, &address, DispatchQueue.main, block) == noErr else {
            return nil
        }
        return CoreAudioListenerToken {
            var address = AudioControl.addr(kAudioDevicePropertyVolumeScalar, AudioControl.outputScope, element)
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, DispatchQueue.main, block)
        }
    }
}
