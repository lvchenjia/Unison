import CoreAudio
import Foundation

struct AudioDeviceInfo: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
}

struct SubDeviceInfo: Identifiable, Equatable {
    /// Sub-device UID (stable identity across launches).
    let id: String
    let deviceID: AudioDeviceID
    let name: String
    let elements: [UInt32]
    let usesMain: Bool
    let controllable: Bool
    let isBuiltIn: Bool
    let note: String?
}

/// One row in the Sound panel's "输出" list.
struct OutputDeviceInfo: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let isBuiltIn: Bool
    let isMultiOutput: Bool
    let controllable: Bool
    let elements: [UInt32]
    let usesMain: Bool
}

/// Thin wrapper around the CoreAudio HAL object API.
enum AudioControl {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let outputScope = kAudioObjectPropertyScopeOutput

    static func addr(_ selector: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                     _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    // MARK: - Generic property helpers

    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = addr(selector)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    static func uint32(_ id: AudioObjectID,
                       _ selector: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                       element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> UInt32? {
        var a = addr(selector, scope, element)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var value: UInt32 = 0
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static func float(_ id: AudioObjectID,
                      selector: AudioObjectPropertySelector,
                      scope: AudioObjectPropertyScope,
                      element: AudioObjectPropertyElement) -> Float? {
        var a = addr(selector, scope, element)
        var size = UInt32(MemoryLayout<Float>.size)
        var value: Float = 0
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    @discardableResult
    static func setFloat(_ id: AudioObjectID,
                         selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope,
                         element: AudioObjectPropertyElement,
                         value: Float) -> Bool {
        var a = addr(selector, scope, element)
        var v = value
        return AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float>.size), &v) == noErr
    }

    static func hasProperty(_ id: AudioObjectID,
                            _ selector: AudioObjectPropertySelector,
                            scope: AudioObjectPropertyScope,
                            element: AudioObjectPropertyElement) -> Bool {
        var a = addr(selector, scope, element)
        return AudioObjectHasProperty(id, &a)
    }

    static func isSettable(_ id: AudioObjectID,
                           _ selector: AudioObjectPropertySelector,
                           scope: AudioObjectPropertyScope,
                           element: AudioObjectPropertyElement) -> Bool {
        var a = addr(selector, scope, element)
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(id, &a, &settable) == noErr else { return false }
        return settable.boolValue
    }

    // MARK: - Device enumeration

    static func allDeviceIDs() -> [AudioDeviceID] {
        var a = addr(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func allDevices() -> [AudioDeviceInfo] {
        allDeviceIDs().compactMap { id in
            guard let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            let name = string(id, kAudioObjectPropertyName) ?? "未知设备"
            let transport = uint32(id, kAudioDevicePropertyTransportType) ?? 0
            return AudioDeviceInfo(id: id, uid: uid, name: name, transport: transport)
        }
    }

    static func defaultOutputDevice() -> AudioDeviceID {
        uint32(system, kAudioHardwarePropertyDefaultOutputDevice) ?? 0
    }

    @discardableResult
    static func setDefaultOutputDevice(_ id: AudioDeviceID) -> Bool {
        var a = addr(kAudioHardwarePropertyDefaultOutputDevice)
        var value = id
        return AudioObjectSetPropertyData(system, &a, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &value) == noErr
    }

    // MARK: - Multi-output detection

    /// A Multi-Output Device is an aggregate whose composition is marked `stacked`.
    static func isMultiOutput(_ id: AudioDeviceID) -> Bool {
        var a = addr(kAudioAggregateDevicePropertyComposition)
        var size: UInt32 = 0
        if AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr {
            var comp: Unmanaged<CFDictionary>?
            var s = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
            if AudioObjectGetPropertyData(id, &a, 0, nil, &s, &comp) == noErr, let c = comp {
                if let d = c.takeRetainedValue() as? [String: Any] {
                    if let b = d["stacked"] as? Bool, b { return true }
                    if let n = d["stacked"] as? NSNumber, n.boolValue { return true }
                }
            }
        }
        if let uid = string(id, kAudioDevicePropertyDeviceUID), uid.contains("StackedOutput") {
            return true
        }
        return false
    }

    /// The real hardware devices behind a multi-output device.
    static func subDeviceIDs(of aggregate: AudioDeviceID) -> [AudioDeviceID] {
        var a = addr(kAudioAggregateDevicePropertyFullSubDeviceList)
        var arr: Unmanaged<CFArray>?
        var size = UInt32(MemoryLayout<Unmanaged<CFArray>?>.size)
        guard AudioObjectGetPropertyData(aggregate, &a, 0, nil, &size, &arr) == noErr, let arr else { return [] }
        let uids = (arr.takeRetainedValue() as? [String]) ?? []
        var byUID: [String: AudioDeviceID] = [:]
        for d in allDevices() { byUID[d.uid] = d.id }
        return uids.compactMap { byUID[$0] }
    }

    // MARK: - Output device list (for the Sound panel replica)

    static func outputChannelCount(_ id: AudioDeviceID) -> Int {
        var a = addr(kAudioDevicePropertyStreamConfiguration, outputScope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func fourCharCode(_ string: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    /// Every real output device, ordered like Control Center's Sound panel:
    /// built-in first, other devices alphabetically, multi-output devices last.
    static func outputDevices() -> [OutputDeviceInfo] {
        let virtualTransport = fourCharCode("virt")
        var devices: [OutputDeviceInfo] = []
        for info in allDevices() {
            guard info.transport != virtualTransport else { continue }
            guard outputChannelCount(info.id) > 0 else { continue }
            if let hidden = uint32(info.id, kAudioDevicePropertyIsHidden), hidden != 0 { continue }
            let multi = isMultiOutput(info.id)
            let vol = volumeElements(for: info.id)
            devices.append(OutputDeviceInfo(id: info.id,
                                            uid: info.uid,
                                            name: info.name,
                                            isBuiltIn: info.transport == kAudioDeviceTransportTypeBuiltIn,
                                            isMultiOutput: multi,
                                            controllable: vol.controllable,
                                            elements: vol.elements,
                                            usesMain: vol.usesMain))
        }
        devices.sort { lhs, rhs in
            func rank(_ device: OutputDeviceInfo) -> Int {
                device.isMultiOutput ? 2 : (device.isBuiltIn ? 0 : 1)
            }
            let left = rank(lhs)
            let right = rank(rhs)
            if left != right { return left < right }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return devices
    }

    // MARK: - Volume

    static func volumeElements(for id: AudioDeviceID) -> (elements: [UInt32], usesMain: Bool, controllable: Bool) {
        let scalar = kAudioDevicePropertyVolumeScalar
        if hasProperty(id, scalar, scope: outputScope, element: 0),
           isSettable(id, scalar, scope: outputScope, element: 0) {
            return ([0], true, true)
        }
        var els: [UInt32] = []
        for el in UInt32(1)...UInt32(8) {
            if hasProperty(id, scalar, scope: outputScope, element: el),
               isSettable(id, scalar, scope: outputScope, element: el) {
                els.append(el)
            }
        }
        if !els.isEmpty { return (els, false, true) }
        return ([], false, false)
    }

    static func subDeviceInfo(for id: AudioDeviceID) -> SubDeviceInfo {
        let name = string(id, kAudioObjectPropertyName) ?? "未知设备"
        let uid = string(id, kAudioDevicePropertyDeviceUID) ?? "device-\(id)"
        let alive = uint32(id, kAudioDevicePropertyDeviceIsAlive).map { $0 != 0 } ?? true
        let isBuiltIn = (uint32(id, kAudioDevicePropertyTransportType) ?? 0) == kAudioDeviceTransportTypeBuiltIn
        let vol = volumeElements(for: id)
        var note: String?
        if !alive {
            note = "设备当前不在线"
        } else if !vol.controllable {
            if hasProperty(id, kAudioDevicePropertyVolumeScalar, scope: outputScope, element: 0) {
                note = "该设备音量固定，无法软件调节"
            } else {
                note = "该设备不支持音量控制"
            }
        }
        return SubDeviceInfo(id: uid, deviceID: id, name: name,
                             elements: vol.elements, usesMain: vol.usesMain,
                             controllable: alive && vol.controllable,
                             isBuiltIn: isBuiltIn, note: note)
    }

    static func getVolume(_ id: AudioDeviceID, elements: [UInt32], usesMain: Bool) -> Float? {
        let scalar = kAudioDevicePropertyVolumeScalar
        if usesMain {
            return float(id, selector: scalar, scope: outputScope, element: 0)
        }
        var sum: Float = 0
        var n = 0
        for el in elements {
            if let v = float(id, selector: scalar, scope: outputScope, element: el) {
                sum += v
                n += 1
            }
        }
        return n > 0 ? sum / Float(n) : nil
    }

    @discardableResult
    static func setVolume(_ id: AudioDeviceID, elements: [UInt32], usesMain: Bool, value: Float) -> Bool {
        let scalar = kAudioDevicePropertyVolumeScalar
        let v = min(max(value, 0), 1)
        if usesMain {
            return setFloat(id, selector: scalar, scope: outputScope, element: 0, value: v)
        }
        var ok = !elements.isEmpty
        for el in elements {
            if !setFloat(id, selector: scalar, scope: outputScope, element: el, value: v) { ok = false }
        }
        return ok
    }
}
