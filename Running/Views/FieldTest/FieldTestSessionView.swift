import SwiftUI

// MARK: - Session

/// Owns the audio clock for one sitting and keeps the speaker awake for it.
struct FieldTestSessionView: View {
    let launch: FieldTestSessionLaunch
    let returnsToGenerator: Bool
    let onSave: ([FieldTestResult]) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var audio: FieldTestAudioController
    @StateObject private var model = FieldTestSessionModel()
    @State private var showsResults = false
    @State private var earlier: [FieldTestResult] = []

    init(launch: FieldTestSessionLaunch, returnsToGenerator: Bool, onSave: @escaping ([FieldTestResult]) -> Void) {
        self.launch = launch
        self.returnsToGenerator = returnsToGenerator
        self.onSave = onSave
        // Without audio the clock is all there is, so UI tests may run it fast.
        let scale = AppRuntimeConfiguration.shouldDisableAudio() ? AppRuntimeConfiguration.fieldTestTimeScale() : 1
        _audio = StateObject(wrappedValue: FieldTestAudioController(
            test: .of(launch.kind), language: launch.language, timeScale: scale,
            speaks: launch.speaks, classicYoYo: launch.classicYoYo, sound: .shared
        ))
    }

    @State private var holdsAudio = false

    private func releaseAudio() {
        guard holdsAudio else { return }
        holdsAudio = false
        audio.stop()
        SoundManager.shared.endTrainingRuntimeSupport()
    }

    private var results: [FieldTestResult] { model.board.results(date: model.startedAt) }

    private var unscored: [Athlete] {
        let scored = Set(results.map(\.athleteID))
        return model.athletes.filter { !scored.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            FieldTestLiveView(kind: launch.kind, audio: audio, model: model, onOver: { showsResults = true },
                              onCancel: { audio.stop(); dismiss() })
                .navigationDestination(isPresented: $showsResults) {
                    FieldTestResultsView(kind: launch.kind, date: model.startedAt, participants: model.athletes,
                                         results: results, unscored: unscored, earlier: earlier,
                                         returnsToGenerator: returnsToGenerator, onSave: onSave, onClose: { dismiss() })
                }
        }
        .onDisappear {
            releaseAudio()
        }
        .onChange(of: showsResults) { _, finished in
            if finished { releaseAudio() }
        }
        .task {
            guard !showsResults, !holdsAudio else { return }
            holdsAudio = true
            SoundManager.shared.beginTrainingRuntimeSupport()
            model.configure(protocol: audio.test, athletes: launch.athletes, beforeOut: launch.missesBeforeOut)
            earlier = StorageManager.shared.loadFieldTestResults()
            await audio.start()
        }
    }
}

// MARK: - Live

/// The running test: where the protocol is, and one tile per athlete — a tile
/// that stays where it was laid out for the whole sitting.
struct FieldTestLiveView: View {
    let kind: FieldTestKind
    @ObservedObject var audio: FieldTestAudioController
    @ObservedObject var model: FieldTestSessionModel
    /// The sitting is over and its results are ready.
    let onOver: () -> Void
    /// Called off before the start tone: nothing ran, nothing to score.
    let onCancel: () -> Void

    @State var showsStopDialog = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var isPaused: Bool { audio.phase == .paused }
    private var acceptsTaps: Bool { audio.phase == .running || audio.phase == .paused }

    private func tileStates(at time: TimeInterval) -> [TileState] {
        let board = model.board
        let rule = board.rule
        return model.athletes.map { athlete in
            TileState(athlete: athlete, finish: board.finish(of: athlete.id),
                      warnings: board.misses(of: athlete.id).map { rule.count(in: $0) } ?? 0,
                      standing: board.standing(of: athlete.id, at: time), rule: rule)
        }
    }

    /// One athlete on the board, as the coach reads it at a glance.
    private struct TileState {
        var athlete: Athlete
        var finish: FieldTestFinishBoard.Finish?
        /// Missed lines the rule counts against them.
        var warnings: Int
        /// The last run they got through clean: what a stop right now would record.
        var standing: FieldTestScore
        var rule: FieldTestFinishBoard.Rule

        var isDone: Bool { finish != nil }
        /// A warning that leaves one more before the rule takes them out.
        var isLastWarning: Bool { !isDone && warnings >= rule.beforeOut - 1 }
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
        // Above the controls, not over the readout: it now speaks at every exit.
        .overlay(alignment: .bottom) { toast.padding(.bottom, 92) }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .confirmationDialog("field_test_stop_title".localized, isPresented: $showsStopDialog, titleVisibility: .visible) {
            Button("field_test_stop_score_rest".localized) { endSitting() }
            Button("field_test_stop_drop_rest".localized, role: .destructive) { endSitting(scoreRemaining: false) }
            Button("cancel".localized, role: .cancel) {}
        } message: {
            Text(model.board.running.count == 1 ? "field_test_stop_one".localized
                 : "field_test_stop_message".localized(with: model.board.running.count))
        }
        .onChange(of: audio.phase) { _, phase in
            if phase == .finished { endSitting() }
        }
        .onChange(of: model.board.isEveryoneDone) { _, done in
            // The last athlete is out: let the last tone land before collecting.
            // An undo inside that moment puts them back, and the sitting goes on.
            guard done, audio.phase == .running else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.9))
                guard model.board.isEveryoneDone, !model.isStopped else { return }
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
            // A way out as well as a shortcut: nothing else on this screen takes a tap.
            Button { audio.skipSpeech() } label: {
                Text("field_test_live_skip_voice".localized)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .padding(.horizontal, DS.Space.lg)
                    .frame(height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .fill(DS.Colors.field)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("field_test_live_skip_voice")
            // Called off: nothing has run yet, so there is nothing to score or save.
            Button(action: onCancel) {
                Text("field_test_live_cancel".localized)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("field_test_live_cancel")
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
                Group {
                    if wide && proxy.size.height > proxy.size.width && proxy.size.height >= 900 {
                        // Keep the whole course visible while the coach scrolls a large squad.
                        VStack(spacing: DS.Space.lg) {
                            hero(wide: true)
                            ScrollView(showsIndicators: false) { athletesSection(wide: true) }
                        }
                    } else if wide {
                        HStack(alignment: .top, spacing: DS.Space.lg) {
                            ScrollView(showsIndicators: false) { hero(wide: true) }
                                .frame(width: min(proxy.size.width * 0.52, 600))
                            ScrollView(showsIndicators: false) { athletesSection(wide: true) }
                        }
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: DS.Space.lg) {
                                hero(wide: false)
                                athletesSection(wide: false)
                            }
                        }
                    }
                }
                .padding(.horizontal, DS.Space.page)
                .padding(.top, DS.Space.sm)
                .padding(.bottom, DS.Space.md)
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
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(progress.phase == .resting ? DS.Colors.rest : FieldTestLook.ink)
                        .accessibilityIdentifier("field_test_live_phase")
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
                    if kind.family == .yoyo {
                        Text("field_test_lap".localized(with: progress.segmentIndex + 1))
                            .font(.system(size: wide ? 78 : 46, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.45)
                            .accessibilityIdentifier("field_test_live_lap")
                        HStack(spacing: 4) {
                            Text("field_test_level_label".localized)
                            Text(readout.stageLabel).accessibilityIdentifier("field_test_live_stage")
                            Text("·")
                            Text(caption(readout))
                        }
                        .font(.system(size: wide ? 17 : 13, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(kind.family == .intermittentFitness ? FieldTestLook.speed(readout.speedKmh) : readout.stageLabel)
                                .font(.system(size: wide ? 92 : 56, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                                .accessibilityIdentifier("field_test_live_stage")
                            if kind.family == .intermittentFitness {
                                Text("km/h").font(DS.Typo.meta).foregroundStyle(FieldTestLook.ink)
                            }
                        }
                        Text(caption(readout))
                            .font(.system(size: wide ? 17 : 13, weight: .medium))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: DS.Space.md)
                ring(readout, side: wide ? 168 : 96)
            }

            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: isPaused || progress.phase == .leadIn || reduceMotion)) { _ in
                FieldCourseDiagram(test: audio.test, progress: audio.test.progress(at: audio.currentTime), expanded: wide)
                    .accessibilityIdentifier("field_test_course_live")
            }

            if audio.isAudible == false, AppRuntimeConfiguration.shouldDisableAudio() == false {
                Text("field_test_live_no_audio".localized)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colors.warning)
            } else if audio.voiceDropped {
                Text("field_test_live_no_voice".localized)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colors.warning)
                    .accessibilityIdentifier("field_test_live_no_voice")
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
                Text(audio.progress.phase == .leadIn ? String(Int(ceil(readout.remaining))) : FieldTestLook.seconds(readout.remaining))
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
        FieldTestLook.clock(audio.currentTime + audio.test.leadIn)
    }

    private func phaseText(_ phase: FieldTestProgress.Phase) -> String {
        switch phase {
        case .leadIn: return "field_start_instruction".localized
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
            var parts = [speed]
            if progress.phase == .running {
                let returning = FieldTestCourse.location(in: audio.test, at: progress).heading < 0
                parts.append((returning ? "field_test_in" : "field_test_out").localized)
            }
            if progress.phase == .resting {
                parts.append("field_test_live_rest".localized(with: Int(audio.test.segments[min(progress.segmentIndex, audio.test.segments.count - 1)].rest)))
            }
            return parts.filter { !$0.isEmpty }.joined(separator: " · ")
        case .intermittentFitness:
            if progress.phase == .resting {
                let next = FieldTestLook.speed(readout.speedKmh + 0.5)
                let line = audio.test.segments[progress.segmentIndex + 1].stage.startLine?.rawValue ?? ""
                return "field_test_rest_position".localized(with: line) + " · " + next + " km/h"
            }
            let course = FieldTestCourse.location(in: audio.test, at: progress)
            let line = course.target == 0 ? "A" : (course.target == 1 ? "C" : "B")
            let label = readout.waitsFor == .stageEnd ? "field_test_live_to_stage_end".localized
                : "field_test_line_target".localized(with: line)
            return [stage, progress.phase == .running ? label : nil].compactMap { $0 }.joined(separator: " · ")
        case .shuttleBeep:
            return speed + " · " + (stage ?? "") + " · " + (shuttle ?? "")
        }
    }

    // MARK: Athletes

    private func athletesSection(wide: Bool) -> some View {
        let tiles = tileStates(at: audio.currentTime)
        let done = tiles.filter(\.isDone).count
        let rule = model.board.rule
        let columns = [GridItem(.adaptive(minimum: wide ? 132 : 96), spacing: DS.Space.sm)]
        return VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                Text("field_test_live_athletes".localized)
                    .font(DS.Typo.sectionLabel)
                    .foregroundStyle(DS.Colors.textTertiary)
                Text("field_test_live_done_count".localized(with: done, tiles.count))
                    .font(DS.Typo.meta)
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textTertiary)
                Spacer(minLength: DS.Space.sm)
                // Always laid out: appearing on the first tap would push every tile down.
                undoButton
            }
            // What ends an athlete in this test, and what gets recorded when it does.
            Text((kind.family.ruleKey).localized(with: rule.beforeOut))
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("field_test_live_rule")
            Text("field_test_live_miss_hint".localized)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colors.textTertiary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            // Three across keeps a squad of fifteen on one screen under the hero.
            // An athlete who is done keeps their tile, dimmed with the score: a
            // tile taken away would pull the rest a place across, under the
            // thumb headed for someone else.
            LazyVGrid(columns: columns, spacing: DS.Space.sm) {
                ForEach(tiles, id: \.athlete.id) { tile in
                    self.tile(tile, wide: wide)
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

    private func tile(_ state: TileState, wide: Bool) -> some View {
        let athlete = state.athlete
        let isDone = state.isDone
        let warned = state.warnings > 0
        let accent: Color = state.isLastWarning ? DS.Colors.error : DS.Colors.warning
        let status = statusText(state)
        let figure = state.standing.isValid ? FieldTestLook.headline(state.standing) : ""
        return VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.xxs) {
                Text(athlete.label)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isDone ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                // Their last clean run, live: what a stop right now would record.
                // Dim while they run, in ink once it is their result.
                Text(figure)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isDone ? FieldTestLook.ink : DS.Colors.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            // A row of its own: in three columns the warning count was the
            // one thing the coach needed and the only thing that got cut.
            Text(status)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(warned ? accent : (isDone ? DS.Colors.textSecondary : DS.Colors.textTertiary))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, DS.Space.sm + 2)
        .frame(maxWidth: .infinity, minHeight: wide ? 80 : 56, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(!warned && !isDone ? DS.Colors.field : DS.Colors.cardHover)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .stroke(warned ? accent.opacity(0.45) : DS.Colors.border, lineWidth: 1)
        )
        .opacity(isDone ? 0.7 : 1)
        .contentShape(Rectangle())
        .onTapGesture { if !isDone { miss(athlete) } }
        .onLongPressGesture(minimumDuration: 0.5) { if !isDone { withdraw(athlete) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(athlete.label + ", " + status + (figure.isEmpty ? "" : ", " + figure))
        .accessibilityAddTraits(isDone ? [] : .isButton)
        .accessibilityHint(isDone ? "" : "field_test_live_miss_hint".localized)
        .accessibilityAction { if !isDone { miss(athlete) } }
        .accessibilityAction(named: Text("field_test_live_withdraw".localized)) { if !isDone { withdraw(athlete) } }
        .accessibilityIdentifier("field_test_tile_\(athlete.name)")
    }

    private func statusText(_ state: TileState) -> String {
        if state.isDone {
            return state.standing.isValid ? "field_test_live_finished".localized : "field_test_live_no_score".localized
        }
        guard state.warnings > 0 else { return "field_test_live_running".localized }
        return (kind.family.warningKey).localized(with: state.warnings, state.rule.beforeOut)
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
                    .padding(.bottom, DS.Space.sm)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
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
        guard acceptsTaps else { return }
        switch model.miss(athlete.id, at: audio.currentTime) {
        case .finished(let finish):
            announce(athlete, finish)
        case .marked:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // A bounce, or a second tap with nothing clean to score yet (a toast says so).
        case .ignored:
            break
        }
    }

    /// The rule or the coach ended them: say what was recorded, once.
    private func announce(_ athlete: Athlete, _ finish: FieldTestFinishBoard.Finish) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        model.showToast(finish.score.isValid
            ? "field_test_live_scored_toast".localized(with: athlete.label, FieldTestLook.headline(finish.score))
            : "field_test_live_unscored_toast".localized(with: athlete.label))
    }

    private func withdraw(_ athlete: Athlete) {
        guard acceptsTaps else { return }
        if let finish = model.withdrawFinish(athlete.id, at: audio.currentTime) {
            announce(athlete, finish)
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

    private func endSitting(scoreRemaining: Bool = true) {
        guard !model.isStopped else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        model.finish(at: audio.currentTime, scoreRemaining: scoreRemaining)
        audio.stop()
        onOver()
    }
}
