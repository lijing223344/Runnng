import AVFoundation
import Combine
import UIKit

/// One dedicated player per open tool. A stop drops the old queue before
/// building the next one, so no pre-pause sounds leak into the new schedule.
@MainActor
final class TrainingToolAudio {
    private let sound = SoundManager.shared
    private(set) var player: AVAudioPlayerNode?
    private var active = false
    private var observer: AnyCancellable?
    var onReconnect: (() -> Void)?

    private func observe() {
        observer = sound.$audioInterrupted.removeDuplicates().dropFirst().sink { [weak self] lost in
            guard let self, self.active, !lost else { return }
            if !self.sound.resumeCuePlayer(self.player) {
                self.sound.releaseCuePlayer(self.player)
                self.player = self.sound.makeCuePlayer()
            }
            if self.player != nil { self.onReconnect?() }
        }
    }

    func prepare() -> Bool {
        if !active {
            active = true
            sound.beginTrainingRuntimeSupport()
            observe()
        }
        if let player {
            player.stop()
            return sound.resumeCuePlayer(player)
        }
        player = sound.makeCuePlayer()
        return player != nil || AppRuntimeConfiguration.shouldDisableAudio()
    }

    func close() {
        guard active else { return }
        observer = nil
        onReconnect = nil
        sound.releaseCuePlayer(player)
        player = nil
        active = false
        sound.endTrainingRuntimeSupport()
    }
}

@MainActor
final class MetronomePlayer: ObservableObject {
    @Published private(set) var playing = false
    @Published private(set) var unavailable = false
    let audio = TrainingToolAudio()
    private var anchor = 0.0
    private var period = 0.0

    func start(_ settings: MetronomeSettings) {
        guard settings.isValid else { fail(); return }
        let retuningSilently = playing && SoundManager.shared.audioInterrupted
        guard retuningSilently || audio.prepare() else { fail(); return }
        var newPeriod = 60 / Double(settings.bpm)
        var loop: MetronomeLoop?
        if audio.player != nil {
            guard let sample = SoundManager.shared.cueBuffer(settings.timbre.sound),
                  let rendered = MetronomeLoop(settings, sample: sample) else { fail(); return }
            loop = rendered
            newPeriod = rendered.period
        }
        let earliest = FieldTestHostClock.continuous + 0.08
        // Retuning never fires an extra click on every slider change.
        if playing {
            anchor += max(0, ceil((earliest - anchor) / period)) * period
        } else {
            anchor = earliest
        }
        period = newPeriod
        audio.onReconnect = { [weak self] in
            self?.queue(settings, recovering: true)
        }
        if let loop, !retuningSilently { queue(settings, recovering: false, prepared: loop) }
        unavailable = false
        playing = true
    }

    private func queue(_ settings: MetronomeSettings, recovering: Bool, prepared: MetronomeLoop? = nil) {
        guard let sample = SoundManager.shared.cueBuffer(settings.timbre.sound) else { return }
        let first = max(0, Int(ceil((FieldTestHostClock.continuous + 0.04 - anchor) / period)))
        let offset = recovering ? first : 0
        guard let loop = prepared ?? MetronomeLoop(settings, sample: sample, firstBeat: offset) else { return }
        let (host, position) = FieldTestHostClock.sample()
        let delay = anchor + Double(offset) * period - position
        let time = AVAudioTime(hostTime: FieldTestHostClock.ticks(after: delay, from: host))
        audio.player?.scheduleBuffer(loop.buffer, at: time, options: .loops)
    }

    func beat(at time: Double) -> Int? {
        guard playing, time >= anchor else { return nil }
        return Int((time - anchor) / period)
    }

    private func fail() {
        stop()
        unavailable = true
    }

    func stop() {
        audio.close()
        playing = false
    }
}

@MainActor
final class QuickIntervalPlayer: ObservableObject {
    let schedule: QuickIntervalSchedule
    @Published private(set) var elapsed: Double
    @Published private(set) var paused = false
    @Published private(set) var unavailable = false
    let audio = TrainingToolAudio()
    private let live = TrainingLiveActivityManager.shared
    private var timer: Timer?
    private(set) var anchor = 0.0
    private var anchorPosition = 0.0
    private var started = Date()
    private var saved = false
    private var nextSignal = 0

    init(schedule: QuickIntervalSchedule) {
        self.schedule = schedule
        elapsed = schedule.start
    }

    var timeline: WatchTrainingTimeline { schedule.timeline }
    var step: WatchTrainingTimeline.Reading { timeline.reading(at: elapsed) }
    var complete: Bool { elapsed >= timeline.duration }
    var remaining: Double { elapsed < 0 ? -elapsed : step.remaining }
    var phase: String {
        if elapsed < 0 { return "countdown_start".localized }
        switch step.phase {
        case .run: return "quick_work".localized
        case .rest: return "quick_rest".localized
        case .setRest: return "set_rest_label".localized
        case .complete: return "training_complete".localized
        }
    }
    var counter: String {
        let round = "quick_round".localized(with: step.rep, timeline.repetitions)
        return timeline.sets > 1 ? "set_progress".localized(with: step.set, timeline.sets) + "  ·  " + round : round
    }

    func start() {
        close()
        elapsed = schedule.start
        saved = false
        nextSignal = 0
        resume()
        started = .now
    }

    func resume() {
        guard !complete, timer == nil else { return }
        guard audio.prepare() else {
            audio.close()
            paused = true
            unavailable = true
            return
        }
        unavailable = false
        paused = false
        if audio.player != nil {
            SoundManager.shared.prepareCues(schedule.signals.map(\.sound))
        }
        anchorPosition = elapsed
        // Leave the same lead as a field test for an immediate first click.
        // A long countdown or a resume between cues needs no extra wait.
        let first = schedule.signals.dropFirst(nextSignal).first?.time
        let hold = FieldTestSchedule.hold(clock: elapsed, firstToneAt: audio.player == nil ? nil : first)
        anchor = FieldTestHostClock.continuous + hold
        audio.onReconnect = { [weak self] in self?.queue(recovering: true) }
        queue(recovering: false)
        live.begin(trainingID: schedule.training.id, state: liveState)
        let ticker = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer = ticker
        RunLoop.main.add(ticker, forMode: .common)
    }

    private func queue(recovering: Bool) {
        guard let player = audio.player, !complete, !paused else { return }
        let (host, continuous) = FieldTestHostClock.sample()
        let position = anchorPosition + (continuous - anchor)
        for event in schedule.signals.dropFirst(nextSignal) {
            let delay = event.time - position
            if recovering && delay < 0.025 { continue }
            guard let buffer = SoundManager.shared.cueBuffer(event.sound) else { continue }
            let time = FieldTestHostClock.ticks(after: delay, from: host)
            player.scheduleBuffer(buffer, at: AVAudioTime(hostTime: time))
        }
    }

    func tick() {
        let now = FieldTestHostClock.continuous
        guard timer != nil, now >= anchor else { return }
        SoundManager.shared.checkTrainingAudio()
        let old = step
        let preparing = elapsed < 0
        elapsed = min(timeline.duration, anchorPosition + (now - anchor))
        let events = schedule.signals
        if nextSignal < events.count, events[nextSignal].time <= elapsed {
            while nextSignal < events.count && events[nextSignal].time <= elapsed { nextSignal += 1 }
            if elapsed - events[nextSignal - 1].time < 0.2 { SoundManager.shared.cueHaptic() }
        }
        if complete {
            timer?.invalidate()
            timer = nil
            live.end(final: liveState, keepVisibleFor: 90)
            save()
            // Let the last sound finish before releasing the node and idle timer.
            let finishID = anchor
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.complete, self.anchor == finishID else { return }
                self.audio.close()
            }
        } else if preparing != (elapsed < 0) || old.phase != step.phase || old.rep != step.rep || old.set != step.set {
            live.update(liveState)
        }
    }

    func pause() {
        guard timer != nil else { return }
        tick()
        guard !complete else { return }
        timer?.invalidate()
        timer = nil
        audio.close()
        paused = true
        live.update(liveState)
    }

    func stop() {
        tick()
        save()
        close()
    }

    func close() {
        timer?.invalidate()
        timer = nil
        audio.close()
        live.end()
    }

    private func save() {
        guard !saved else { return }
        let storage = StorageManager.shared
        guard let record = try? schedule.record(at: elapsed, userID: storage.currentUser?.id ?? "",
                                                started: started, end: .now) else { return }
        saved = true
        storage.addTrainingRecord(record)
    }

    private var liveState: TrainingActivityAttributes.ContentState {
        let lead = max(0, anchor - FieldTestHostClock.continuous)
        return .init(kindLabel: "quick_timer".localized, planTitle: counter, phaseLabel: phase,
                     detailLabel: "", stepLabel: "\(step.rep)/\(timeline.repetitions)",
                     compactLabel: "\(step.rep)/\(timeline.repetitions)",
                     remainingText: TrainingSessionClock.remainingText(complete ? timeline.duration : remaining),
                     endDate: paused || complete ? nil : Date.now.addingTimeInterval(remaining + lead),
                     progress: max(0, elapsed) / timeline.duration, accentHex: step.phase == .run ? "F0761A" : "7C9CC4",
                     isPaused: paused, isComplete: complete, statusLabel: paused ? "paused".localized : phase)
    }
}
