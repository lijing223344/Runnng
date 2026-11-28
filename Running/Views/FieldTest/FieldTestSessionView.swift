import SwiftUI

// MARK: - Session

/// Owns the audio clock for one sitting and keeps the speaker awake for it.
struct FieldTestSessionView: View {
    let launch: FieldTestSessionLaunch
    let onSave: ([FieldTestResult]) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var audio: FieldTestAudioController
    @StateObject private var model = FieldTestSessionModel()
    @State private var showsResults = false
    @State private var earlier: [FieldTestResult] = []

    init(launch: FieldTestSessionLaunch, onSave: @escaping ([FieldTestResult]) -> Void) {
        self.launch = launch
        self.onSave = onSave
        // Without audio the clock is all there is, so UI tests may run it fast.
        let scale = AppRuntimeConfiguration.shouldDisableAudio() ? AppRuntimeConfiguration.fieldTestTimeScale() : 1
        let language = LocalizationManager.shared.locale.language.languageCode?.identifier ?? "en"
        _audio = StateObject(wrappedValue: FieldTestAudioController(
            test: .of(launch.kind), language: language, timeScale: scale,
            speaks: launch.speaks, sound: .shared
        ))
    }

    private var results: [FieldTestResult] { model.board.results(date: model.startedAt) }

    private var unscored: [Athlete] {
        let scored = Set(results.map(\.athleteID))
        return model.athletes.filter { !scored.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            FieldTestLiveView(kind: launch.kind, audio: audio, model: model, onOver: { showsResults = true })
                .navigationDestination(isPresented: $showsResults) {
                    FieldTestResultsView(kind: launch.kind, date: model.startedAt, participants: model.athletes,
                                         results: results, unscored: unscored, earlier: earlier,
                                         onSave: onSave, onClose: { dismiss() })
                }
        }
        .onAppear { SoundManager.shared.beginTrainingRuntimeSupport() }
        .onDisappear {
            SoundManager.shared.endTrainingRuntimeSupport()
            audio.stop()
        }
        .task {
            model.configure(kind: launch.kind, athletes: launch.athletes)
            earlier = StorageManager.shared.loadFieldTestResults()
            await audio.start()
        }
    }
}

// MARK: - Live

/// The running test: where the protocol is, and one tile per athlete still going.
struct FieldTestLiveView: View {
    let kind: FieldTestKind
    @ObservedObject var audio: FieldTestAudioController
    @ObservedObject var model: FieldTestSessionModel
    /// The sitting is over and its results are ready.
    let onOver: () -> Void

    @State var showsStopDialog = false

    private var isPaused: Bool { audio.phase == .paused }
    private var acceptsTaps: Bool { audio.phase == .running || audio.phase == .paused }

    private var finished: [(athlete: Athlete, finish: FieldTestFinishBoard.Finish)] {
        model.athletes.compactMap { athlete in
            model.board.finish(of: athlete.id).map { (athlete, $0) }
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if audio.phase == .idle || audio.phase == .preparing {
                preparing
            } else {
                live
            }
        }
        .overlay(alignment: .top) { toast }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .confirmationDialog("field_test_stop_title".localized, isPresented: $showsStopDialog, titleVisibility: .visible) {
            Button("field_test_stop_score_rest".localized) {
                let time = audio.currentTime
                for athleteID in model.board.running { model.withdraw(athleteID, at: time) }
                endSitting()
            }
            Button("field_test_stop_drop_rest".localized, role: .destructive) { endSitting() }
            Button("cancel".localized, role: .cancel) {}
        } message: {
            Text("field_test_stop_message".localized(with: model.board.running.count))
        }
        .onChange(of: audio.phase) { _, phase in
            if phase == .finished { endSitting() }
        }
        .onChange(of: model.board.isEveryoneDone) { _, done in
            // The last athlete is out: let the last tone land before collecting.
            guard done, audio.phase == .running else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.9))
                endSitting()
            }
        }
    }

    // MARK: Preparing

    private var preparing: some View {
        VStack(spacing: DS.Space.md) {
            Text("field_test_live_preparing".localized)
                .font(DS.Typo.cardTitle)
                .foregroundStyle(DS.Colors.textPrimary)
            Text("field_test_live_preparing_count".localized(with: audio.preparedSpeech, audio.speechTotal))
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colors.textTertiary)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(DS.Colors.field)
                    Rectangle()
                        .fill(FieldTestLook.ink)
                        .frame(width: audio.speechTotal > 0 ? proxy.size.width * Double(audio.preparedSpeech) / Double(audio.speechTotal) : 0)
                }
            }
            .frame(height: 3)
        }
        .padding(DS.Space.xxl)
        .dsCard(color: DS.Colors.card, radius: DS.Radius.xl)
        .padding(.horizontal, DS.Space.xxxl)
    }

    // MARK: Live

    private var live: some View {
        GeometryReader { proxy in
            let wide = DSLayout.isWide(proxy.size.width)
            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    Group {
                        if wide {
                            // Both panes start at the same line; the timer is read from further away.
                            DSTrainingSplit(width: proxy.size.width) {
                                hero(wide: true).frame(maxWidth: .infinity, alignment: .leading)
                            } trailing: {
                                athletesSection(wide: true)
                            }
                        } else {
                            VStack(spacing: DS.Space.lg) {
                                hero(wide: false)
                                athletesSection(wide: false)
                            }
                        }
                    }
                    .padding(.horizontal, DS.Space.page)
                    .padding(.top, DS.Space.sm)
                    .padding(.bottom, DS.Space.md)
                }
                controls
            }
        }
    }

    private func hero(wide: Bool) -> some View {
        let progress = audio.progress
        let readout = FieldTestReadout.make(test: audio.test, progress: progress)
        return VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(alignment: .top, spacing: DS.Space.md) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(kind.nameKey.localized)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(phaseText(progress.phase))
                        .font(DS.Typo.meta)
                        .foregroundStyle(progress.phase == .resting ? DS.Colors.rest : FieldTestLook.ink)
                }
                Spacer(minLength: DS.Space.sm)
                VStack(alignment: .trailing, spacing: DS.Space.xxs) {
                    Text(elapsedText)
                        .font(DS.Typo.timeBadge)
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.textSecondary)
                    (Text(FieldTestLook.distance(progress.score.distance)) + Text(" " + "field_test_unit_m".localized))
                        .font(.system(size: 12, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }

            HStack(alignment: .center, spacing: DS.Space.lg) {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(readout.stageLabel)
                        .font(.system(size: wide ? 112 : 60, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .accessibilityIdentifier("field_test_live_stage")
                    Text(caption(readout))
                        .font(.system(size: wide ? 17 : 13, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: DS.Space.md)
                ring(readout, side: wide ? 168 : 96)
            }

            if audio.isAudible == false, AppRuntimeConfiguration.shouldDisableAudio() == false {
                Text("field_test_live_no_audio".localized)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colors.warning)
            }
        }
        .dsCard(color: DS.Colors.card, radius: DS.Radius.lg)
    }

    private func ring(_ readout: FieldTestReadout, side: CGFloat) -> some View {
        let fraction = readout.total > 0 ? min(1, max(0, readout.remaining / readout.total)) : 0
        let unit: String = switch readout.waitsFor {
        case .lineBeep: "field_test_live_to_beep"
        case .stageEnd: "field_test_live_to_stage_end"
        case .nextStart, .nothing: "field_test_live_to_start"
        }
        let line: CGFloat = side > 120 ? 10 : 6
        return ZStack {
            Circle().stroke(DS.Colors.field, lineWidth: line)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(FieldTestLook.ink, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(FieldTestLook.seconds(readout.remaining))
                    .font(.system(size: side > 120 ? 40 : 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(unit.localized)
                    .font(.system(size: side > 120 ? 14 : 10))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .lineLimit(1)
            }
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unit.localized + " " + FieldTestLook.seconds(readout.remaining))
    }

    private var elapsedText: String {
        let total = max(0, Int((audio.currentTime + audio.test.leadIn).rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func phaseText(_ phase: FieldTestProgress.Phase) -> String {
        switch phase {
        case .leadIn: return "field_test_live_phase_lead_in".localized
        case .running: return "field_test_live_phase_running".localized
        case .resting: return "field_test_live_phase_rest".localized
        case .finished: return "field_test_live_phase_done".localized
        }
    }

    private func caption(_ readout: FieldTestReadout) -> String {
        let speed = FieldTestLook.speed(readout.speedKmh) + " km/h"
        let progress = audio.progress
        let shuttle = readout.shuttle.map { "field_test_live_shuttle".localized(with: $0.index, $0.count) }
        let stage = readout.stage.map { "field_test_live_stage".localized(with: $0.index + 1, $0.count) }
        switch kind.family {
        case .yoyo:
            var parts = [speed, shuttle ?? ""]
            if progress.phase == .resting {
                parts.append("field_test_live_rest".localized(with: Int(audio.test.segments[min(progress.segmentIndex, audio.test.segments.count - 1)].rest)))
            }
            return parts.filter { !$0.isEmpty }.joined(separator: " · ")
        case .intermittentFitness:
            if progress.phase == .resting {
                let next = FieldTestLook.speed(readout.speedKmh + 0.5)
                return speed + " · " + "field_test_live_resting_ift".localized + " · " + "field_test_live_next_speed".localized(with: next)
            }
            return speed + " · " + (stage ?? "") + " · "
                + "field_test_live_stage_seconds".localized(with: Int(readout.elapsedInRun ?? 0))
        case .shuttleBeep:
            return speed + " · " + (stage ?? "") + " · " + (shuttle ?? "")
        }
    }

    // MARK: Athletes

    private func athletesSection(wide: Bool) -> some View {
        let running = model.board.running.compactMap { id in model.athletes.first { $0.id == id } }
        let done = finished
        let columns = [GridItem(.adaptive(minimum: wide ? 132 : 96), spacing: DS.Space.sm)]
        return VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(spacing: DS.Space.md) {
                Text("field_test_live_miss_hint".localized)
                    .font(DS.Typo.sectionLabel)
                    .foregroundStyle(DS.Colors.textTertiary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: DS.Space.sm)
                // Always laid out: appearing on the first tap would push every tile down.
                undoButton
            }

            // Three across keeps a squad of fifteen on one screen under the hero.
            // The finished strip sits below the grid so that an athlete going
            // out never moves the tile the coach is reaching for.
            LazyVGrid(columns: columns, spacing: DS.Space.sm) {
                ForEach(running) { athlete in
                    tile(athlete)
                }
            }

            if !done.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("field_test_live_done".localized(with: done.count))
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colors.textTertiary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.xs) {
                            ForEach(done, id: \.athlete.id) { athlete, finish in
                                HStack(spacing: DS.Space.xs) {
                                    Text(athlete.label)
                                        .foregroundStyle(DS.Colors.textSecondary)
                                    Text(FieldTestLook.headline(finish.score))
                                        .monospacedDigit()
                                        .foregroundStyle(FieldTestLook.ink)
                                    if finish.withdrew {
                                        Text("field_test_live_withdrew".localized)
                                            .foregroundStyle(DS.Colors.textTertiary)
                                    }
                                }
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                                .padding(.horizontal, DS.Space.sm + 2)
                                .padding(.vertical, DS.Space.xs)
                                .background(
                                    RoundedRectangle(cornerRadius: DS.Radius.sm + 3, style: .continuous)
                                        .fill(DS.Colors.cardHover)
                                )
                            }
                        }
                    }
                    .accessibilityIdentifier("field_test_live_done_strip")
                }
            }
        }
        .dsCard(color: DS.Colors.card, radius: DS.Radius.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var undoButton: some View {
        Button {
            if model.undo() != nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        } label: {
            Text("field_test_live_undo".localized)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.Colors.textPrimary)
                .padding(.horizontal, DS.Space.md)
                .frame(height: 32)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(DS.Colors.field)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.board.canUndo)
        .opacity(model.board.canUndo ? 1 : 0)
        .accessibilityHidden(!model.board.canUndo)
        .accessibilityIdentifier("field_test_live_undo")
    }

    private func tile(_ athlete: Athlete) -> some View {
        let misses = model.board.misses(of: athlete.id)
        let isCloseToOut = (misses?.consecutive ?? 0) >= 2 || (kind.family == .yoyo && (misses?.total ?? 0) >= 1)
        return VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(athlete.label)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(statusText(misses))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(misses == nil ? DS.Colors.textTertiary : (isCloseToOut ? DS.Colors.error : DS.Colors.warning))
                .lineLimit(1)
        }
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, DS.Space.sm + 2)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(misses == nil ? DS.Colors.field : DS.Colors.cardHover)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .stroke(misses == nil ? DS.Colors.border : (isCloseToOut ? DS.Colors.error : DS.Colors.warning).opacity(0.45), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { miss(athlete) }
        .onLongPressGesture(minimumDuration: 0.5) { withdraw(athlete) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(athlete.label + ", " + statusText(misses))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("field_test_live_miss_hint".localized)
        .accessibilityAction { miss(athlete) }
        .accessibilityAction(named: Text("field_test_live_withdraw".localized)) { withdraw(athlete) }
        .accessibilityIdentifier("field_test_tile_\(athlete.name)")
    }

    private func statusText(_ misses: (total: Int, consecutive: Int)?) -> String {
        guard let misses else { return "field_test_live_running".localized }
        return kind.family == .yoyo
            ? "field_test_live_misses".localized(with: misses.total)
            : "field_test_live_streak".localized(with: misses.consecutive)
    }

    private var toast: some View {
        Group {
            if let message = model.toast {
                Text(message)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .padding(.horizontal, DS.Space.lg)
                    .padding(.vertical, DS.Space.sm + 2)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .fill(DS.Colors.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .stroke(DS.Colors.border, lineWidth: 1)
                    )
                    .padding(.top, DS.Space.sm)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(DS.Motion.enter, value: model.toast)
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: DS.Space.md) {
            Button {
                if isPaused { audio.resume() } else { audio.pause() }
            } label: {
                Label((isPaused ? "resume" : "pause").localized,
                      systemImage: isPaused ? "play.fill" : "pause.fill")
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .trainingControlSurface(highlighted: isPaused, accent: FieldTestLook.accent)
            }
            .accessibilityIdentifier("field_test_live_pause")

            Button { stopTapped() } label: {
                Label("stop".localized, systemImage: "stop.fill")
                    .foregroundStyle(DS.Colors.error)
                    .frame(width: 110, height: 48)
                    .trainingStopSurface()
            }
            .accessibilityIdentifier("field_test_live_stop")
        }
        .labelStyle(.titleAndIcon)
        .font(.system(size: 16, weight: .semibold))
        // A thumb reaches the middle of a tablet; the controls do not stretch to its edges.
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DS.Space.page)
        .padding(.top, DS.Space.sm)
        .padding(.bottom, DS.Space.md)
    }

    // MARK: Actions

    private func miss(_ athlete: Athlete) {
        guard acceptsTaps, model.miss(athlete.id, at: audio.currentTime) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func withdraw(_ athlete: Athlete) {
        guard acceptsTaps else { return }
        if model.withdraw(athlete.id, at: audio.currentTime) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            model.showToast("field_test_live_first_shuttle".localized)
        }
    }

    private func stopTapped() {
        if model.board.running.isEmpty {
            endSitting()
        } else {
            showsStopDialog = true
        }
    }

    private func endSitting() {
        guard !model.isStopped else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        model.finish(at: audio.currentTime)
        audio.stop()
        onOver()
    }
}
