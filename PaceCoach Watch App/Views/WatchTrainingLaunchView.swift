import SwiftUI
import OSLog

struct WatchTrainingLaunchView: View {
    let plan: SavedPlan
    let isLocal: Bool
    private let choices: [WatchTrainingTimeline]
    @State private var index = 0
    @AppStorage(WatchHapticManager.overrideKey) private var haptics = WatchHapticManager.Preference.followPhone
    @AppStorage("watch_sound_volume") private var volume = 1.0

    init(plan: SavedPlan, isLocal: Bool = false) {
        self.isLocal = isLocal
        self.plan = plan
        choices = WatchTrainingTimeline.choices(for: plan)
    }

    var body: some View {
        ScrollView {
            if choices.indices.contains(index) {
                let selection = choices[index]
                VStack(spacing: choices.count > 1 ? 2 : 5) {
                    if choices.count == 1, !plan.name.isEmpty {
                        Text(plan.name).font(.caption).lineLimit(2).minimumScaleFactor(0.8)
                    }
                    if choices.count > 1 {
                        Picker("watch_choose_group".localized, selection: $index) {
                            ForEach(choices.indices, id: \.self) { idx in
                                Text(choices[idx].name).tag(idx)
                            }
                        }
                        .pickerStyle(.navigationLink)
                    }
                    VStack(spacing: 3) {
                        Text(watchTime(selection.duration))
                            .font(WDS.Typo.timerMedium)
                            .monospacedDigit()
                        Text(summary(selection))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    WatchStartButton(plan: plan, selection: selection, isLocal: isLocal)

                    Picker("sound_vibration".localized, selection: $haptics) {
                        Text("watch_haptic_follow".localized).tag(WatchHapticManager.Preference.followPhone)
                        Text("watch_haptic_on".localized).tag(WatchHapticManager.Preference.on)
                        Text("watch_haptic_off".localized).tag(WatchHapticManager.Preference.off)
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("watch_haptics")
                    Button {
                        WatchHapticManager.shared.emit(selection.previewCue)
                    } label: {
                        Label("watch_test_cue".localized, systemImage: "speaker.wave.2")
                    }
                    .accessibilityIdentifier("watch_test_cue")
                    if volume <= 0 {
                        Text("watch_cue_muted".localized).font(.caption2).foregroundStyle(WDS.Colors.warning)
                    }
                }
            } else {
                Text("watch_invalid_plan".localized).font(.caption)
            }
        }
        .navigationTitle(choices.count > 1 && !plan.name.isEmpty ? plan.name : plan.trainingType.rawValue.localized)
    }

    private func summary(_ selection: WatchTrainingTimeline) -> String {
        let distance = selection.totalDistance > 0 ? "\(selection.totalDistance) \("unit_meter_short".localized) · " : ""
        let count = selection.sets > 1 ? "\(selection.sets) × \(selection.repetitions)" : String(selection.repetitions)
        return distance + count + " " + (selection.type == .paceRun ? "watch_segment" : "watch_rep").localized
    }
}

/// Both entry points freeze the exact plan and group at the tap, including
/// while the Health authorization sheet is open.
struct WatchStartButton: View {
    let plan: SavedPlan
    let selection: WatchTrainingTimeline
    let isLocal: Bool
    @StateObject private var workout = WatchWorkoutSession()
    @State private var pending: Request?
    @State private var running: Request?
    @State private var warnBeforeStart = false
    private let logger = Logger(subsystem: "com.pacecoach.watch", category: "launch")

    private struct Request: Identifiable {
        let id = UUID()
        let plan: SavedPlan
        let timeline: WatchTrainingTimeline
    }

    var body: some View {
        Button {
            guard pending == nil, running == nil else { return }
            logger.info("Start tapped local=\(isLocal) countdown=\(selection.countdown)")
            WatchSoundManager.shared.primeForStart(selection)
            pending = Request(plan: plan, timeline: selection)
        } label: {
            if pending != nil {
                ProgressView()
            } else {
                let title = selection.countdown > 0
                    ? "watch_start_countdown".localized(with: selection.countdown)
                    : "watch_start".localized
                Label(title, systemImage: "play.fill")
                    .font(.headline)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(plan.trainingType == .paceRun ? WDS.Colors.paceRun : WDS.Colors.interval)
        .disabled(pending != nil || running != nil)
        .accessibilityIdentifier("watch_start")
        .task(id: selection.previewCue) {
            WatchSoundManager.shared.prepareCues(for: selection)
        }
        .task(id: pending?.id) {
            guard let request = pending else { return }
            let authorized = await workout.authorize()
            guard !Task.isCancelled, request.id == pending?.id else {
                WatchSoundManager.shared.cancelPriming()
                return
            }
            logger.info("Workout authorized=\(authorized)")
            warnBeforeStart = !authorized
            if authorized { begin(request, authorized: true) }
            // Present only once. Confirming screen-only mode replaces the
            // warning in place so dismissal cannot hide the first count.
            var presentation = Transaction()
            presentation.disablesAnimations = true
            withTransaction(presentation) {
                running = request
                pending = nil
            }
        }
        .fullScreenCover(item: $running, onDismiss: {
            if warnBeforeStart { WatchSoundManager.shared.cancelPriming() }
            warnBeforeStart = false
        }) { request in
            if warnBeforeStart {
                ScrollView {
                    VStack(spacing: 6) {
                        Text("watch_no_health".localized).font(.headline)
                        Text("watch_health_detail".localized)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("watch_foreground".localized) {
                            guard warnBeforeStart else { return }
                            begin(request, authorized: false)
                            warnBeforeStart = false
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("watch_start_foreground")
                        Button("watch_cancel".localized, role: .cancel) { running = nil }
                    }
                    .multilineTextAlignment(.center)
                }
            } else {
                WatchTrainingView(plan: request.plan, timeline: request.timeline, workout: workout, isLocal: isLocal)
            }
        }
    }

    private func begin(_ request: Request, authorized: Bool) {
        logger.info("Launch confirmed local=\(isLocal)")
        WatchSoundManager.shared.beginTrainingRuntimeSupport(for: request.timeline)
        workout.start(authorized: authorized)
    }
}

func watchTime(_ seconds: Double) -> String {
    let value = max(0, Int(ceil(seconds)))
    if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
    return String(format: "%d:%02d", value / 60, value % 60)
}
