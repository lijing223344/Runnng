import WatchKit
import OSLog

/// Haptic + Sound feedback manager for watchOS.
/// Maps training events to appropriate Watch haptic patterns and audio cues.
/// The last iPhone value is preserved while the watch has a local override.
class WatchHapticManager {
    static let shared = WatchHapticManager()

    static let overrideKey = "watch_haptics_override"
    enum Preference: Int { case followPhone, on, off }
    private let vibrationKey = "watch_vibration_enabled"
    private let logger = Logger(subsystem: "com.pacecoach.watch", category: "haptic")
    private let sound = WatchSoundManager.shared

    var phoneEnabled: Bool {
        get { UserDefaults.standard.object(forKey: vibrationKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: vibrationKey) }
    }

    var isEnabled: Bool {
        switch Preference(rawValue: UserDefaults.standard.integer(forKey: Self.overrideKey)) {
        case .on: return true
        case .off: return false
        default: return phoneEnabled
        }
    }

    private init() {}

    private func play(_ type: WKHapticType) {
        let enabled = isEnabled
        logger.info("Haptic pattern=\(type.rawValue) enabled=\(enabled)")
        guard enabled else { return }
        WKInterfaceDevice.current().play(type)
    }

    func emit(_ cue: WatchTrainingTimeline.Cue) {
        switch cue {
        case .countdown(let tick):
            play(.click)
            if let tick { sound.playSound(tick) }
            else { sound.playCountdown() }
        case .start(let type):
            play(.start)
            sound.playSound(type)
        case .split(let type):
            play(.directionUp)
            sound.playSound(type)
        case .rest(let type):
            play(.stop)
            sound.playSound(type)
        case .finish(let type):
            play(.success)
            sound.playSound(type)
        case .warning(let seconds):
            play(.click)
            sound.playPreWarning(secondsLeft: seconds)
        }
    }

    func playPause() { play(.click) }
    func playResume() { play(.start) }
}
