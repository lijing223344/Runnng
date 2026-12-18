import SwiftUI
import OSLog

/// A single training screen for both disciplines. Only the timeline decides
/// when to change phase and what to play, including when a tick arrives late.
struct WatchTrainingView: View {
    let plan: SavedPlan
    let timeline: WatchTrainingTimeline
    @ObservedObject var workout: WatchWorkoutSession
    let isLocal: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var dimmed
    @ObservedObject private var sound = WatchSoundManager.shared
    @State private var lastTick: TimeInterval?
    @State private var nextTick: TimeInterval?
    @State private var timer: DispatchSourceTimer?
    @State private var startedAt: Date?
    @State private var anchor: TimeInterval = 0
    @State private var held: TimeInterval?
    @State private var reading: WatchTrainingTimeline.Reading?
    @State private var countdown = 0
    @State private var confirmStop = false
    @State private var finished = false
    @State private var lastBeep: TimeInterval = -.infinity
    private let logger = Logger(subsystem: "com.pacecoach.watch", category: "timer")
    private let haptic = WatchHapticManager.shared
    private var now: TimeInterval {
        let parts = Self.origin.duration(to: .now).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
    private static let origin = ContinuousClock.now
    private var paused: Bool { held != nil }
    private var accent: Color { timeline.type == .paceRun ? WDS.Colors.paceRun : WDS.Colors.interval }

    var body: some View {
        VStack(spacing: 3) {
            if finished {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(WDS.Colors.success)
                Text("watch_training_complete".localized).font(.headline)
                Text(watchTime(timeline.duration)).font(WDS.Typo.timerMedium).monospacedDigit()
                Button("watch_done".localized) { dismiss() }.tint(WDS.Colors.success)
            } else if confirmStop && !dimmed {
                ScrollView {
                    VStack(spacing: 5) {
                        Text("watch_stop_confirm".localized)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                        Button("watch_stop".localized, role: .destructive) { stop() }
                            .accessibilityIdentifier("watch_confirm_stop")
                        Button("watch_cancel".localized, role: .cancel) { confirmStop = false }
                    }
                }
            } else {
                if sound.audioInterrupted && !paused {
                    Label("watch_audio_lost".localized, systemImage: "speaker.slash.fill")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(WDS.Colors.warning)
                } else if workout.foregroundOnly {
                    Label("watch_foreground_label".localized, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(WDS.Colors.warning)
                        .accessibilityHint("watch_health_detail".localized)
                }
                if let reading {
                    dashboard(reading)
                } else {
                    Text(paused ? "paused".localized : timeline.name.isEmpty ? plan.name : timeline.name)
                        .font(.caption).lineLimit(1).minimumScaleFactor(0.75)
                    Text(String(max(1, countdown)))
                        .font(WDS.Typo.countdownHero).monospacedDigit()
                        .foregroundStyle(paused ? WDS.Colors.warning : accent)
                }
                if !dimmed { controls }
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .interactiveDismissDisabled(!finished)
        .onAppear(perform: start)
        .onChange(of: scenePhase) { _, phase in
            logger.info("Scene phase=\(String(describing: phase), privacy: .public) foregroundOnly=\(workout.foregroundOnly)")
        }
        .onChange(of: dimmed) { _, reduced in
            logger.info("Dimmed=\(reduced)")
        }
        // Both properties can change during a single wrist raise, in either order.
        .onChange(of: scenePhase == .active && !dimmed) { _, awake in
            if awake { wake() }
        }
        .onDisappear { finish(completed: false) }
    }

    private func dashboard(_ state: WatchTrainingTimeline.Reading) -> some View {
        let rest = state.phase != .run
        let tint = paused ? WDS.Colors.warning : rest ? WDS.Colors.rest : accent
        let label = paused ? "paused" : state.phase == .setRest ? "watch_set_rest" : rest ? "watch_resting" : "watch_running"
        return VStack(spacing: 2) {
            HStack(spacing: 6) {
                Text(label.localized).foregroundStyle(tint)
                if state.distance > 0 {
                    Text("\(state.distance) \("unit_meter_short".localized)")
                }
            }
            .font(.system(size: 14, weight: .semibold))
            Group {
                if dimmed && !paused {
                    let end = Date.now.addingTimeInterval(state.remaining)
                    Text(timerInterval: min(Date.now, end)...end, countsDown: true)
                        .multilineTextAlignment(.center)
                } else {
                    Text(watchTime(state.remaining))
                }
            }
                .font(.system(size: 37, weight: .bold, design: .rounded))
                .monospacedDigit()
                .accessibilityIdentifier("watch_remaining")
            HStack(spacing: 8) {
                if timeline.sets > 1 {
                    Text("\(state.set)/\(timeline.sets) \("watch_set".localized)")
                }
                Text("\(state.rep)/\(timeline.repetitions) \((timeline.type == .paceRun ? "watch_segment" : "watch_rep").localized)")
            }
            .font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
            ProgressView(value: state.fraction)
                .progressViewStyle(.linear)
                .tint(tint)
                .padding(.horizontal, 8)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button(action: togglePause) {
                Image(systemName: paused ? "play.fill" : "pause.fill").frame(maxWidth: .infinity)
            }
            .tint(paused ? WDS.Colors.success : WDS.Colors.warning)
            .accessibilityLabel((paused ? "resume" : "pause").localized)
            .accessibilityIdentifier("watch_pause")
            Button { confirmStop = true } label: {
                Image(systemName: "stop.fill").frame(maxWidth: .infinity)
            }
            .tint(WDS.Colors.error)
            .accessibilityLabel("watch_stop".localized)
            .accessibilityIdentifier("watch_stop")
        }
        .buttonStyle(.bordered)
        .font(.title3)
    }

    private func start() {
        guard timer == nil, !finished else { return }
        startedAt = .now
        anchor = now + Double(timeline.countdown)
        let clock = DispatchSource.makeTimerSource(queue: .main)
        clock.setEventHandler { MainActor.assumeIsolated { tick() } }
        timer = clock
        clock.activate()
        tick()
        logger.info("Timer started local=\(isLocal) countdown=\(timeline.countdown) duration=\(timeline.duration)")
    }

    private func scheduleTick(remaining: Double, progress: Bool, sampledAt instant: TimeInterval) {
        let delay = WatchTrainingTimeline.nextUpdate(afterRemaining: remaining, showingProgress: progress)
        nextTick = instant + delay
        timer?.schedule(deadline: .now() + max(0, delay - (now - instant)), leeway: .milliseconds(2))
    }

    private func wake() {
        guard timer != nil, !paused, !finished else { return }
        logger.info("Wake foregroundOnly=\(workout.foregroundOnly)")
        sound.revalidateSession()
        tick()
    }

    private func tick() {
        guard timer != nil, !paused, !finished else { return }
        let instant = now
        let elapsed = instant - anchor
        if let lastTick, instant - lastTick > 0.8, let nextTick, nextTick - lastTick < 0.8 {
            logger.notice("Tick gap seconds=\(instant - lastTick) elapsed=\(elapsed)")
        }
        lastTick = instant
        if let target = nextTick, instant - target > 0.08 {
            logger.notice("Late tick seconds=\(instant - target) elapsed=\(elapsed)")
        }
        if elapsed < 0 {
            scheduleTick(remaining: -elapsed, progress: false, sampledAt: instant)
            let value = Int(ceil(-elapsed))
            guard countdown != value else { return }
            countdown = value
            // Skip a stale tick near the next whole second or the start cue.
            let window = -elapsed - Double(value - 1) - 0.35
            if let cue = timeline.preparationCue(value), instant - lastBeep > 0.45, window > 0 {
                lastBeep = instant
                haptic.emit(cue, deadline: Self.origin.advanced(by: .seconds(instant + window)))
            } else {
                logger.notice("Skipped late countdown second=\(value) elapsed=\(elapsed)")
            }
            return
        }
        let next = timeline.reading(at: elapsed)
        if next.phase != .complete {
            // The dimmed view uses a system countdown. Keep every whole
            // second and phase deadline without redrawing progress at 5 Hz.
            scheduleTick(remaining: next.remaining, progress: !dimmed && scenePhase == .active, sampledAt: instant)
        }
        if let cue = timeline.liveCue(from: reading, to: next) {
            let window = timeline.remainingWindow(for: cue, at: next)
            haptic.emit(cue, deadline: Self.origin.advanced(by: .seconds(instant + window)))
        } else if timeline.cue(from: reading, to: next) != nil {
            logger.notice("Skipped late transition elapsed=\(elapsed)")
        }
        if reading?.seconds != next.seconds || reading?.phase != next.phase || reading?.rep != next.rep || reading?.set != next.set,
           let upcoming = timeline.nextBeat(after: next, at: elapsed) {
            sound.prepareNextBeat(upcoming)
        }
        reading = next
        if next.phase == .complete { finish(completed: true) }
    }

    private func togglePause() {
        if let held {
            anchor += now - held
            self.held = nil
            lastTick = nil
            nextTick = nil
            sound.revalidateSession()
            logger.info("Resumed at \(now - anchor)")
            haptic.playResume()
            tick()
            workout.paused(false)
        } else {
            tick()
            guard !finished else { return }
            timer?.schedule(deadline: .distantFuture)
            lastTick = nil
            nextTick = nil
            held = now
            logger.info("Paused at \(now - anchor)")
            haptic.playPause()
            workout.paused(true)
        }
    }

    private func stop() {
        finish(completed: false)
        dismiss()
    }

    private func finish(completed: Bool) {
        guard !finished else { return }
        finished = true
        confirmStop = false
        timer?.cancel()
        timer = nil
        WatchSoundManager.shared.endTrainingRuntimeSupport()
        let elapsed = min(timeline.duration, (held ?? now) - anchor)
        let started = startedAt != nil && elapsed > 0
        workout.end(save: started)
        logger.info("Timer ended complete=\(completed) elapsed=\(elapsed)")
        guard started else { return }
        // No library write, resort or usage round trip at the start of a synced timer.
        if !isLocal { WatchConnectivityManager.shared.notifyPlanUsed(planId: plan.id) }
        let end = Date()
        let record = TrainingRecord(trainingType: plan.trainingType, configId: plan.id,
                                    configSnapshot: timeline.recordSnapshot(for: plan),
                                    startTime: startedAt ?? end.addingTimeInterval(-elapsed), endTime: end,
                                    completed: completed, trainingSeconds: elapsed)
        WatchStorageManager.shared.saveRecord(record)
    }
}
