import SwiftUI

struct WatchTrainingLaunchView: View {
    let plan: SavedPlan
    let isLocal: Bool
    private let choices: [WatchTrainingTimeline]
    @State private var index = 0
    @State private var running: WatchTrainingTimeline?
    @StateObject private var workout = WatchWorkoutSession()
    @State private var checking = false
    @State private var warnBeforeStart = false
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
                    Button {
                        checking = true
                    } label: {
                        if checking { ProgressView() }
                        else { Label("watch_start".localized, systemImage: "play.fill").font(.headline) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(plan.trainingType == .paceRun ? WDS.Colors.paceRun : WDS.Colors.interval)
                    .disabled(checking)
                    .accessibilityIdentifier("watch_start")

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
        .task(id: checking) {
            guard checking, choices.indices.contains(index) else { return }
            WatchSoundManager.shared.prepareFirstCue(choices[index].firstCue)
            let authorized = await workout.authorize()
            guard !Task.isCancelled else { return }
            checking = false
            if authorized { launch(authorized: true) } else { warnBeforeStart = true }
        }
        .alert("watch_no_health".localized, isPresented: $warnBeforeStart) {
            Button("watch_foreground".localized) { launch(authorized: false) }
            Button("watch_cancel".localized, role: .cancel) {}
        } message: {
            Text("watch_health_detail".localized)
        }
        .fullScreenCover(item: $running) { selection in
            WatchTrainingView(plan: plan, timeline: selection, workout: workout, isLocal: isLocal)
        }
    }

    private func summary(_ selection: WatchTrainingTimeline) -> String {
        let distance = selection.totalDistance > 0 ? "\(selection.totalDistance) \("unit_meter_short".localized) · " : ""
        let count = selection.sets > 1 ? "\(selection.sets) × \(selection.repetitions)" : String(selection.repetitions)
        return distance + count + " " + (selection.type == .paceRun ? "watch_segment" : "watch_rep").localized
    }

    private func launch(authorized: Bool) {
        guard choices.indices.contains(index), running == nil else { return }
        let selected = choices[index]
        WatchSoundManager.shared.beginTrainingRuntimeSupport(firstCue: selected.firstCue)
        workout.start(authorized: authorized)
        running = selected
    }
}

func watchTime(_ seconds: Double) -> String {
    let value = max(0, Int(ceil(seconds)))
    if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
    return String(format: "%d:%02d", value / 60, value % 60)
}
