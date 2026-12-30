import Foundation
import ServiceManagement

protocol LaunchAtLoginHandling {
    var isEnabled: Bool { get }
    var needsApproval: Bool { get }
    @discardableResult func set(_ enabled: Bool) -> Bool
}

enum LaunchAtLogin {
    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    static var isEnabled: Bool {
        status == .enabled
    }

    @discardableResult
    static func set(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            NSLog("MultiVol: failed to update login item: \(error.localizedDescription)")
            return false
        }
    }
}

struct LiveLaunchAtLogin: LaunchAtLoginHandling {
    var isEnabled: Bool { LaunchAtLogin.status == .enabled }
    var needsApproval: Bool { LaunchAtLogin.status == .requiresApproval }
    @discardableResult func set(_ enabled: Bool) -> Bool { LaunchAtLogin.set(enabled) }
}
