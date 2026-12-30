import AppKit
import ApplicationServices
import CoreGraphics

enum VolumeKey {
    case up
    case down
    case mute
}

/// Intercepts the hardware volume keys (NX_KEYTYPE_SOUND_UP / SOUND_DOWN / MUTE) with a
/// CGEventTap so they can drive the multi-output device instead of the (disabled) system
/// volume control. Requires Accessibility permission; `start()` returns false without it.
final class VolumeKeyTap {
    /// (key, isKeyDown, modifierFlags) -> true to swallow the event.
    var onKey: ((VolumeKey, Bool, NSEvent.ModifierFlags) -> Bool)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    private(set) var isRunning = false

    private static let systemDefinedEventType: UInt32 = 14 // NX_SYSDEFINED

    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        let mask = CGEventMask(1) << Self.systemDefinedEventType
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<VolumeKeyTap>.fromOpaque(refcon).takeUnretainedValue()
            return tap.handle(type: type, event: event)
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        var created = CGEvent.tapCreate(tap: .cghidEventTap,
                                        place: .headInsertEventTap,
                                        options: .defaultTap,
                                        eventsOfInterest: mask,
                                        callback: callback,
                                        userInfo: context)
        if created == nil {
            created = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                        place: .headInsertEventTap,
                                        options: .defaultTap,
                                        eventsOfInterest: mask,
                                        callback: callback,
                                        userInfo: context)
        }
        guard let tap = created else { return false }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        self.isRunning = true
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        tap = nil
        source = nil
        isRunning = false
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == Self.systemDefinedEventType,
              let nsEvent = NSEvent(cgEvent: event),
              nsEvent.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }

        let data1 = nsEvent.data1
        let keyCode = Int((data1 & 0xFFFF_0000) >> 16)
        let key: VolumeKey
        switch keyCode {
        case 0: key = .up      // NX_KEYTYPE_SOUND_UP
        case 1: key = .down    // NX_KEYTYPE_SOUND_DOWN
        case 7: key = .mute    // NX_KEYTYPE_MUTE
        default: return Unmanaged.passUnretained(event)
        }

        let state = (data1 & 0xFF00) >> 8
        let isDown: Bool
        if state == 0xA {
            isDown = true
        } else if state == 0xB {
            isDown = false
        } else {
            return Unmanaged.passUnretained(event)
        }

        let consume = onKey?(key, isDown, nsEvent.modifierFlags) ?? false
        return consume ? nil : Unmanaged.passUnretained(event)
    }
}
