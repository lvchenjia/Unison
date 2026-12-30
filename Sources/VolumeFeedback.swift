import AppKit
import Foundation

protocol VolumeFeedbackPlaying {
    func play()
}

/// Plays the system volume feedback sound, honouring the system preferences.
/// The sound file is loaded only on first use.
final class VolumeFeedbackPlayer: VolumeFeedbackPlaying {
    private static let soundPath = "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff"

    private var sound: NSSound?
    private var attemptedLoad = false

    func play() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "com.apple.sound.beep.feedback") != nil,
           !defaults.bool(forKey: "com.apple.sound.beep.feedback") {
            return
        }
        if !attemptedLoad {
            attemptedLoad = true
            if FileManager.default.fileExists(atPath: Self.soundPath) {
                sound = NSSound(contentsOfFile: Self.soundPath, byReference: true)
            }
        }
        guard let sound else { return }
        if defaults.object(forKey: "com.apple.sound.beep.volume") != nil {
            sound.volume = Float(min(max(defaults.double(forKey: "com.apple.sound.beep.volume"), 0), 1))
        }
        sound.stop()
        sound.play()
    }
}

final class SilentVolumeFeedback: VolumeFeedbackPlaying {
    func play() {}
}
