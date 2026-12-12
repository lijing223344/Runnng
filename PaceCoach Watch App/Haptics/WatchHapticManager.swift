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

    /// While deferring, only the most recent cue is kept. Catching up after the
    /// watch screen was idle can cross several phases at once; replaying every
    /// skipped cue fires a burst of whistles that no longer matches the phase
    /// the UI ends up showing.
    private var isDeferring = false
    private var deferredCue: (() -> Void)?

    private init() {}

    private func play(_ type: WKHapticType) {
        guard isEnabled else { return }
        WKInterfaceDevice.current().play(type)
    }

    /// Route every cue through here so catch-up can collapse a burst down to
    /// the single cue that belongs to the state the UI finally renders.
    private func emit(_ cue: @escaping () -> Void) {
        if isDeferring {
            deferredCue = cue
            return
        }
        cue()
    }

    func beginDeferringCues() {
        isDeferring = true
        deferredCue = nil
    }

    func endDeferringCues() {
        isDeferring = false
        let cue = deferredCue
        deferredCue = nil
        cue?()
    }

    // MARK: - Training Events

    func playCountdownTick(count: Int) {
        emit { [weak self] in
            guard let self else { return }
            self.play(.click)
            self.sound.playCountdown(count)
        }
    }

    func playCountdownFinal() {
        emit { [weak self] in
            guard let self else { return }
            self.play(.start)
            self.sound.playCountdown(1, whistleOnLast: true)
        }
    }

    func playTrainingStart(sound type: SoundType) {
        emit { [weak self] in
            guard let self else { return }
            self.play(.start)
            self.sound.playSound(type)
        }
    }

    func playSegmentCue(sound type: SoundType) {
        emit { [weak self] in
            guard let self else { return }
            self.play(.directionUp)
            self.sound.playSound(type)
        }
    }

    func playRestStart(sound type: SoundType) {
        emit { [weak self] in
            guard let self else { return }
            self.play(.stop)
            self.sound.playSound(type)
        }
    }

    func playTrainingComplete(sound type: SoundType) {
        emit { [weak self] in
            guard let self else { return }
            self.play(.success)
            self.sound.playSound(type)
        }
    }

    /// Pause / resume are immediate user feedback — never deferred.
    func playPause() { play(.click) }
    func playResume() { play(.start) }

    func playPreWarning(secondsLeft: Int = 3) {
        emit { [weak self] in
            guard let self else { return }
            self.play(.click)
            self.sound.playPreWarning(secondsLeft: secondsLeft)
        }
    }
}
