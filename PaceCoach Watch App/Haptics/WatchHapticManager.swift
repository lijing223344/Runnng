import WatchKit

/// Haptic + Sound feedback manager for watchOS.
/// Maps training events to appropriate Watch haptic patterns and audio cues.
/// Respects vibration preference synced from iPhone.
class WatchHapticManager {
    static let shared = WatchHapticManager()

    private let vibrationKey = "watch_vibration_enabled"
    private let sound = WatchSoundManager.shared

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: vibrationKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: vibrationKey) }
    }

    private init() {}

    private func play(_ type: WKHapticType) {
        guard isEnabled else { return }
        WKInterfaceDevice.current().play(type)
    }

    func countdown(_ count: Int) {
        play(.click)
        sound.playCountdown(count)
    }

    func emit(_ cue: WatchTrainingTimeline.Cue) {
        switch cue {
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
