import Foundation

struct SavedState: Codable, Equatable {
    var master: Double
    var ratios: [String: Double]
    var muted: Bool
}

/// Pure volume-balance state. No CoreAudio, AppKit or persistence dependencies.
///
/// `levels` always holds the effective scalar for each controllable sub-device.
/// `ratios` are normalised so the loudest controllable sub-device has ratio 1.0.
struct VolumeState: Equatable {
    var master: Double = 0
    var ratios: [String: Double] = [:]
    var muted = false
    var levels: [String: Double] = [:]

    static let tolerance = 0.02

    /// Takes hardware readouts as the new truth.
    mutating func adopt(actual: [String: Double]) {
        muted = false
        let maxLevel = actual.values.max() ?? 0
        if maxLevel > 0.0001 {
            master = maxLevel
            ratios = actual.mapValues { min(max($0 / maxLevel, 0), 1) }
        } else {
            master = 0
            var cleaned: [String: Double] = [:]
            for (uid, _) in actual {
                cleaned[uid] = ratios[uid] ?? 1
            }
            ratios = cleaned
        }
        levels = actual
    }

    /// Restores a saved state only when it still matches the hardware levels.
    /// Returns false (and leaves the state untouched) on any mismatch.
    @discardableResult
    mutating func restore(saved: SavedState, actual: [String: Double], tolerance: Double = VolumeState.tolerance) -> Bool {
        guard Set(saved.ratios.keys) == Set(actual.keys),
              saved.master.isFinite, saved.master >= 0, saved.master <= 1,
              saved.ratios.values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else {
            return false
        }
        let effective = saved.ratios.mapValues { saved.muted ? 0 : saved.master * $0 }
        let matches = actual.allSatisfy { uid, value in
            abs((effective[uid] ?? 0) - value) <= tolerance
        }
        guard matches else { return false }
        master = saved.master
        ratios = saved.ratios
        muted = saved.muted
        levels = effective
        return true
    }

    func hasDrift(actual: [String: Double], tolerance: Double = VolumeState.tolerance) -> Bool {
        actual.contains { uid, value in
            abs(value - (levels[uid] ?? 0)) > tolerance
        }
    }

    mutating func setMaster(_ value: Double, controllable: [String]) {
        let v = min(max(value, 0), 1)
        master = v
        muted = false
        var newLevels: [String: Double] = [:]
        for uid in controllable {
            newLevels[uid] = v * (ratios[uid] ?? 1)
        }
        levels = newLevels
    }

    /// Returns true when the state was muted and all devices should be re-applied.
    @discardableResult
    mutating func setLevel(for uid: String, _ value: Double, controllable: [String]) -> Bool {
        guard controllable.contains(uid) else { return false }
        let v = min(max(value, 0), 1)
        let wasMuted = muted
        muted = false

        var newLevels: [String: Double] = [:]
        for deviceUID in controllable {
            if deviceUID == uid {
                newLevels[deviceUID] = v
            } else if wasMuted {
                newLevels[deviceUID] = master * (ratios[deviceUID] ?? 1)
            } else {
                newLevels[deviceUID] = levels[deviceUID] ?? 0
            }
        }

        let newMaster = newLevels.values.max() ?? 0
        levels = newLevels
        if newMaster > 0.0001 {
            master = newMaster
            for (key, level) in newLevels {
                ratios[key] = min(max(level / newMaster, 0), 1)
            }
        } else {
            master = 0
        }
        return wasMuted
    }

    mutating func toggleMute(controllable: [String]) {
        muted.toggle()
        if muted {
            levels = Dictionary(uniqueKeysWithValues: controllable.map { ($0, 0) })
        } else {
            var newLevels: [String: Double] = [:]
            for uid in controllable {
                newLevels[uid] = master * (ratios[uid] ?? 1)
            }
            levels = newLevels
        }
    }

    mutating func stepMaster(_ direction: Int, fine: Bool, controllable: [String]) {
        let denom: Double = fine ? 64 : 16
        let current = min(max(master, 0), 1)
        var ticks: Double
        if direction > 0 {
            ticks = floor(current * denom + 0.0001) + 1
        } else {
            ticks = ceil(current * denom - 0.0001) - 1
        }
        ticks = min(max(ticks, 0), denom)
        setMaster(ticks / denom, controllable: controllable)
    }
}
