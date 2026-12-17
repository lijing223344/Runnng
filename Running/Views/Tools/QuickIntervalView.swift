import SwiftUI

struct QuickIntervalView: View {
    @State private var plan: QuickInterval
    @State private var session: QuickIntervalSchedule?
    @State private var editing: Field?
    @ObservedObject private var sound = SoundManager.shared
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(plan: QuickInterval? = nil) {
        _plan = State(initialValue: plan ?? StorageManager.shared.quickInterval)
    }

    private enum Field: String, Identifiable {
        case work = "quick_work", rest = "quick_rest", setRest = "set_rest_label"
        var id: Self { self }
        var key: WritableKeyPath<QuickInterval, Int> {
            switch self {
            case .work: \.work
            case .rest: \.rest
            case .setRest: \.setRest
            }
        }
    }

    var body: some View {
        CoachingColumns(compactTool: true) {
            overview
            examples
        } roster: {
            VStack(spacing: 2) {
                duration(.work)
                if plan.rounds > 1 { duration(.rest) }
                number("quick_rounds", value: $plan.rounds, range: 1...99)
                Divider()
                number("set_count", value: $plan.sets, range: 1...20)
                if plan.sets > 1 { duration(.setRest) }
                number("quick_prepare", value: $plan.prepare, range: 0...60, seconds: true)
                Divider()
                soundMenu
            }
            .dsCard(padding: 12)
        }
        .background(DS.Colors.bg.ignoresSafeArea())
        .navigationTitle("quick_timer".localized)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 0) {
                WatchSendButton(enabled: plan.isValid) {
                    guard let data = try? JSONEncoder().encode(plan.training) else { return nil }
                    let title = "\(plan.work) / \(plan.rest) × \(plan.rounds)"
                    return SavedPlan(name: title, trainingType: .intervalTraining, configData: data)
                }
                .padding(.leading, DS.Space.page)
                ToolAction(title: "start_training".localized, icon: "play.fill", id: "quick_start") {
                    StorageManager.shared.quickInterval = plan
                    session = QuickIntervalSchedule(plan)
                }
            }
            .frame(maxWidth: 600)
            .background(DS.Colors.bg)
        }
        .onChange(of: plan) { _, updated in StorageManager.shared.quickInterval = updated }
        .sheet(item: $editing) { field in
            DurationEditor(title: field.rawValue.localized, initial: plan[keyPath: field.key],
                           minimum: field == .work ? 1 : 0) { plan[keyPath: field.key] = $0 }
        }
        .fullScreenCover(item: $session) { QuickIntervalSession(schedule: $0) }
    }

    private var overview: some View {
        let total = Int(plan.group.totalPlannedDuration())
        let active = plan.work * plan.rounds * plan.sets
        return VStack(alignment: .leading, spacing: 7) {
            Text("quick_duration".localized)
                .font(.subheadline)
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            Text(QuickInterval.clock(total))
                .font(.system(size: sizeClass == .regular ? 72 : 50, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityIdentifier("quick_total")
            GeometryReader { size in
                let width = size.size.width
                HStack(spacing: 0) {
                    DS.Colors.intervalInk.frame(width: width * CGFloat(active) / CGFloat(total))
                    DS.Colors.rest
                }
                .clipShape(Capsule())
            }
            .frame(height: 7)
            HStack {
                Label("quick_work".localized + " " + QuickInterval.clock(active), systemImage: "figure.run")
                    .foregroundStyle(DS.Colors.intervalInk)
                Spacer()
                Label("quick_rest".localized + " " + QuickInterval.clock(total - active), systemImage: "pause.fill")
                    .foregroundStyle(DS.Colors.rest)
            }
            .font(.subheadline.monospacedDigit())
        }
        .dsCard(padding: 14)
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("quick_examples".localized).font(.subheadline.bold()).foregroundStyle(DS.Colors.textSecondary)
            PlanControlGrid {
                ForEach(QuickInterval.examples, id: \.work) { example in
                    let selected = example.work == plan.work && example.rest == plan.rest && example.rounds == plan.rounds
                    Button {
                        plan.work = example.work
                        plan.rest = example.rest
                        plan.rounds = example.rounds
                    } label: {
                        Text("\(example.work) / \(example.rest)  ×  \(example.rounds)")
                            .font(.body.weight(.medium).monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(selected ? DS.Colors.intervalInk : DS.Colors.textPrimary)
                            .trainingSelectableCardContainer(accent: DS.Colors.intervalInk, isSelected: selected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("quick_example_voice".localized(with: example.work, example.rest, example.rounds))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("quick_example_\(example.work)")
                }
            }
        }
    }

    private func duration(_ field: Field) -> some View {
        let binding = $plan[dynamicMember: field.key]
        return HStack(spacing: 6) {
            Text(field.rawValue.localized)
            Spacer(minLength: 0)
            Button { editing = field } label: {
                HStack(spacing: 4) {
                    Text(QuickInterval.clock(binding.wrappedValue)).monospacedDigit()
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .foregroundStyle(field == .work ? DS.Colors.intervalInk : DS.Colors.rest)
                .frame(minWidth: 84, minHeight: 44)
            }
            .accessibilityLabel(field.rawValue.localized)
            .accessibilityValue(QuickInterval.clock(binding.wrappedValue))
            .accessibilityIdentifier("quick_edit_" + field.rawValue)
            Stepper(field.rawValue.localized, value: binding, in: (field == .work ? 1 : 0)...3599)
                .labelsHidden()
                .accessibilityIdentifier("quick_step_" + field.rawValue)
        }
        .frame(minHeight: 46)
    }

    private func number(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, seconds: Bool = false) -> some View {
        Stepper(value: value, in: range) {
            HStack {
                Text(title.localized)
                Spacer()
                Text("\(value.wrappedValue)" + (seconds ? " " + "sec_label".localized : ""))
                    .monospacedDigit().fontWeight(.medium)
            }
        }
        .frame(minHeight: 46)
        .accessibilityIdentifier("quick_step_" + title)
    }

    private var soundMenu: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("sound_pack".localized)
                Spacer(minLength: 0)
                Picker("sound_pack".localized, selection: $plan.pack) {
                    ForEach(SoundType.sets, id: \.title) { set in
                        Text(set.title.localized).tag(set.title)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(DS.Colors.textPrimary)
                .accessibilityIdentifier("quick_pack")
                Button { sound.playSound(plan.sounds[0]) } label: {
                    Image(systemName: "speaker.wave.2").foregroundStyle(DS.Colors.intervalInk).frame(width: 44, height: 44)
                }
                .accessibilityLabel("sound_preview_a11y".localized)
            }
            if sound.volume == 0 { ToolMutedWarning() }
        }
    }
}

extension QuickIntervalSchedule: Identifiable {
    var id: UUID { training.id }
}

private struct DurationEditor: View {
    let title: String
    let minimum: Int
    let apply: (Int) -> Void
    @State private var minutes: Int
    @State private var seconds: Int
    @Environment(\.dismiss) private var dismiss

    init(title: String, initial: Int, minimum: Int, apply: @escaping (Int) -> Void) {
        self.title = title
        self.minimum = minimum
        self.apply = apply
        _minutes = State(initialValue: initial / 60)
        _seconds = State(initialValue: initial % 60)
    }

    var body: some View {
        NavigationStack {
            HStack {
                Picker("minutes".localized, selection: $minutes) {
                    ForEach(0..<60) { Text("\($0) " + "min_label".localized) }
                }
                Picker("seconds".localized, selection: $seconds) {
                    ForEach(0..<60) { Text("\($0) " + "sec_label".localized) }
                }
            }
            .pickerStyle(.wheel)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel".localized) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("done".localized) { apply(minutes * 60 + seconds); dismiss() }
                        .disabled(minutes * 60 + seconds < minimum)
                }
            }
        }
        .presentationDetents([.height(300)])
    }
}

private struct QuickIntervalSession: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @StateObject private var player: QuickIntervalPlayer
    @State private var confirm = false
    @State private var continueOnCancel = false

    init(schedule: QuickIntervalSchedule) {
        _player = StateObject(wrappedValue: QuickIntervalPlayer(schedule: schedule))
    }

    private var ink: Color {
        if player.complete { return DS.Colors.success }
        if player.paused || player.elapsed < 0 { return DS.Colors.textPrimary }
        return player.step.phase == .run ? DS.Colors.intervalInk : DS.Colors.rest
    }

    var body: some View {
        TrainingSessionScreen(accent: DS.Colors.interval, isPaused: player.paused, isComplete: player.complete,
                              showsActivityHint: false, onPause: { player.paused ? player.resume() : player.pause() },
                              onRestart: player.start, onStop: stopTapped) {
            GeometryReader { proxy in
                let small = proxy.size.height < 330
                VStack(spacing: small ? 6 : 18) {
                    Text(player.counter).font(.headline).foregroundStyle(DS.Colors.textSecondary)
                    Text((player.paused ? "paused".localized + " · " : "") + player.phase)
                        .font(.system(size: small ? 26 : 34, weight: .semibold))
                        .foregroundStyle(ink)
                        .accessibilityIdentifier("quick_phase")
                    Text(QuickInterval.clock(player.complete ? Int(player.timeline.duration) : Int(ceil(player.remaining))))
                        .font(.system(size: min(200, proxy.size.height * 0.34), weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.3)
                        .foregroundStyle(ink)
                        .accessibilityIdentifier("quick_remaining")
                    ProgressView(value: max(0, player.elapsed) / player.timeline.duration)
                        .tint(ink).frame(maxWidth: 510)
                    if player.unavailable {
                        Text("tool_unavailable".localized).foregroundStyle(DS.Colors.warning)
                    } else if !player.complete {
                        Text(nextLabel).font(.headline.monospacedDigit()).foregroundStyle(DS.Colors.textSecondary)
                    }
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear(perform: player.start)
        .onDisappear(perform: player.close)
        .onChange(of: scene) { _, current in if current == .active { player.tick() } }
        .alert("confirm_stop".localized, isPresented: $confirm) {
            Button("cancel".localized, role: .cancel) { if continueOnCancel { player.resume() } }
            Button("confirm".localized, role: .destructive) { player.stop(); dismiss() }
        }
    }

    private func stopTapped() {
        if player.complete { dismiss(); return }
        continueOnCancel = !player.paused
        player.pause()
        confirm = true
    }

    private var nextLabel: String {
        let next = player.timeline.reading(at: player.elapsed < 0 ? 0 : player.elapsed + player.remaining)
        let key: String
        switch next.phase {
        case .complete: return "quick_last".localized
        case .run: key = "quick_work"
        case .rest: key = "quick_rest"
        case .setRest: key = "set_rest_label"
        }
        return "quick_next".localized(with: key.localized, QuickInterval.clock(next.seconds))
    }
}
