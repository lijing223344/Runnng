import SwiftUI

private struct PaceRunBatchPlanState {
    var groupStates: [PaceRunGroupState]
    var didSaveRecord = false
}

struct PaceRunBatchTrainingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var localization = LocalizationManager.shared
    @ObservedObject private var soundManager = SoundManager.shared

    let session: PaceRunLaunchSession

    @State private var planStates: [PaceRunBatchPlanState] = []
    @State private var isGlobalPaused = false
    @State private var clock = TrainingSessionClock()
    private var countdownSeconds: Int { clock.countdownSeconds }
    private var isCountdown: Bool { clock.countdownRemaining > 0 }
    @State private var timer: Timer?
    @State private var showConfirmStop = false
    @State private var sessionStartedAt: Date?


    private var allCompleted: Bool {
        !planStates.isEmpty && planStates.allSatisfy({ !$0.groupStates.isEmpty && $0.groupStates.allSatisfy(\.isCompleted) }) && !isCountdown
    }

    /// iOS asks the user to allow Live Activities on the app's first request;
    /// if it was declined, offer a way back instead of failing silently.
    private var showsLiveActivityHint: Bool {
        sessionStartedAt != nil && !TrainingLiveActivityManager.shared.isEnabled
    }

    var body: some View {
        TrainingSessionScreen(
            accent: DS.Colors.paceRun, isPaused: isGlobalPaused, isComplete: allCompleted,
            showsActivityHint: showsLiveActivityHint,
            onPause: toggleGlobalPause, onRestart: restartTraining,
            onStop: { if allCompleted { dismiss() } else { showConfirmStop = true } }
        ) {
            if isCountdown {
                countdownOverlay
            } else {
                trainingContent
            }
        }
        .onAppear {
            soundManager.beginTrainingRuntimeSupport()
            let cues = session.plans.flatMap { $0.training.groups }.flatMap { [$0.startSound, $0.segmentSound, $0.endSound] }
            soundManager.prepareCues(cues, includingCountdown: true)
            initializeStates()
            startCountdown()
        }
        .onDisappear {
            timer?.invalidate()
            soundManager.endTrainingRuntimeSupport()
            TrainingLiveActivityManager.shared.end()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, sessionStartedAt != nil, !allCompleted {
                tick()
                if !allCompleted, let state = liveActivityState() {
                    TrainingLiveActivityManager.shared.begin(trainingID: session.id, state: state)
                }
            }
        }
        .alert("confirm_stop".localized, isPresented: $showConfirmStop) {
            Button("cancel".localized, role: .cancel) {}
            Button("confirm".localized, role: .destructive) { stopTraining() }
        }
    }

    private var countdownOverlay: some View {
        let totalGroups = session.plans.reduce(0) { $0 + $1.training.groups.count }
        let sessionTitle = session.plans.map(\.title).joined(separator: " · ")
        return VStack(spacing: 16) {
            Spacer()
            if !sessionTitle.isEmpty {
                Text(sessionTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 32)
            }
            Text((isGlobalPaused ? "paused" : "countdown_start").localized)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .tracking(2)
                .textCase(.uppercase)
            Text(String(format: "countdown_groups_hint".localized, totalGroups))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.55))
            Text("\(countdownSeconds)")
                .accessibilityIdentifier("training_preparation_seconds")
                .font(DS.Typo.countdownHero)
                .foregroundStyle(DS.Colors.paceRun)
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
                .animation(.spring(duration: 0.3), value: countdownSeconds)
            Spacer()
        }
    }

    private var trainingContent: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                ForEach(Array(session.plans.enumerated()), id: \.element.id) { planIndex, launchPlan in
                    VStack(alignment: .leading, spacing: 10) {
                        if session.plans.count > 1 {
                            compactPlanBadge(for: launchPlan, planIndex: planIndex)
                        }

                        ForEach(Array(launchPlan.training.groups.enumerated()), id: \.element.id) { groupIndex, group in
                            if planIndex < planStates.count, groupIndex < planStates[planIndex].groupStates.count {
                                PaceRunGroupTrainingCard(
                                    group: group,
                                    groupNumber: groupIndex + 1,
                                    expanded: false,
                                    state: planStates[planIndex].groupStates[groupIndex],
                                    isSessionPaused: isGlobalPaused,
                                    onPauseToggle: { togglePauseGroup(planIndex: planIndex, groupIndex: groupIndex) }
                                )
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)
        }
    }

    private func compactPlanBadge(for launchPlan: PaceRunLaunchPlan, planIndex: Int) -> some View {
        let accent = sectionAccent(for: launchPlan)
        return HStack(spacing: 8) {
            Circle()
                .fill(accent.opacity(0.92))
                .frame(width: 8, height: 8)
            Text("PLAN \(planIndex + 1)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.88))
            Spacer()
            Text(planProgressText(for: launchPlan, planIndex: planIndex))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent.opacity(0.96))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func sectionAccent(for launchPlan: PaceRunLaunchPlan) -> Color {
        Color(hex: launchPlan.training.groups.first?.colorHex ?? "") ?? DS.Colors.paceRun
    }

    private func initializeStates() {
        timer?.invalidate()
        isGlobalPaused = false
        showConfirmStop = false
        planStates = session.plans.map { launchPlan in
            let groupStates = launchPlan.training.groups.map { group in
                var state = PaceRunGroupState()
                state.phase = .running
                state.remainingTime = group.timeForSegment(0)
                return state
            }
            return PaceRunBatchPlanState(groupStates: groupStates)
        }
        sessionStartedAt = nil
    }

    private func startCountdown() {
        let now = Date.now
        clock = TrainingSessionClock(countdown: max(1, session.plans.first?.training.countdownSeconds ?? 3), at: now)
        sessionStartedAt = now
        if let state = liveActivityState() {
            TrainingLiveActivityManager.shared.begin(trainingID: session.id, state: state)
        }
        soundManager.playCountdown(countdownSeconds)
        let mainTimer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { _ in tick() }
        RunLoop.main.add(mainTimer, forMode: .common)
        timer = mainTimer
    }

    private func tick() {
        switch clock.advance(to: .now, paused: isGlobalPaused) {
        case .idle:
            break
        case .countdown(let seconds):
            soundManager.playCountdown(seconds)
        case .start(let elapsed):
            if elapsed < 1 { soundManager.playSound(session.plans.lazy.compactMap { $0.training.groups.first?.startSound }.first ?? .startTriad) }
            updateAllPlans(elapsed: elapsed)
        case .training(let elapsed):
            updateAllPlans(elapsed: elapsed)
        }
    }

    private func updateAllPlans(elapsed: TimeInterval) {
        guard !isGlobalPaused else { return }
        // A delayed callback can cross several phases. Skip their expired audio cues.
        var cues: TrainingTickAudio? = elapsed < 1 ? TrainingTickAudio() : nil
        let epsilon = 0.000_001

        for planIndex in session.plans.indices {
            let training = session.plans[planIndex].training
            for groupIndex in training.groups.indices {
                guard !planStates[planIndex].groupStates[groupIndex].isCompleted && !planStates[planIndex].groupStates[groupIndex].isPaused else { continue }
                let group = training.groups[groupIndex]
                var remainingElapsed = elapsed

                while remainingElapsed > epsilon && !planStates[planIndex].groupStates[groupIndex].isCompleted {

                    let currentRemaining = max(0, planStates[planIndex].groupStates[groupIndex].remainingTime)
                    planStates[planIndex].groupStates[groupIndex].trainingSeconds += min(currentRemaining, remainingElapsed)
                    if currentRemaining > remainingElapsed + epsilon {
                        let previous = currentRemaining
                        let next = currentRemaining - remainingElapsed
                        planStates[planIndex].groupStates[groupIndex].remainingTime = next
                        if planStates[planIndex].groupStates[groupIndex].phase == .resting {
                            cues?.playRestCountdownCues(from: previous, to: next, lead: max(1, group.countdownSeconds))
                        }
                        remainingElapsed = 0
                    } else {
                        let previous = currentRemaining
                        remainingElapsed -= currentRemaining
                        planStates[planIndex].groupStates[groupIndex].remainingTime = 0
                        if planStates[planIndex].groupStates[groupIndex].phase == .resting {
                            cues?.playRestCountdownCues(from: previous, to: 0, lead: max(1, group.countdownSeconds))
                        }

                        if planStates[planIndex].groupStates[groupIndex].phase == .running {
                            if planStates[planIndex].groupStates[groupIndex].currentSegment < group.segmentCount {
                                let finishedIndex = max(0, planStates[planIndex].groupStates[groupIndex].currentSegment - 1)
                                let restAfter = max(0, group.restAfterSegment(finishedIndex))
                                if restAfter > epsilon {
                                    cues?.playSound(group.segmentSound)
                                    planStates[planIndex].groupStates[groupIndex].phase = .resting
                                    planStates[planIndex].groupStates[groupIndex].remainingTime = restAfter
                                    planStates[planIndex].groupStates[groupIndex].restKind = .segment
                                } else {
                                    cues?.playSound(group.segmentSound)
                                    planStates[planIndex].groupStates[groupIndex].currentSegment += 1
                                    let nextSegIndex = max(0, planStates[planIndex].groupStates[groupIndex].currentSegment - 1)
                                    planStates[planIndex].groupStates[groupIndex].remainingTime = max(0, group.timeForSegment(nextSegIndex))
                                    planStates[planIndex].groupStates[groupIndex].phase = .running
                                    planStates[planIndex].groupStates[groupIndex].restKind = nil
                                }
                            } else {
                                if planStates[planIndex].groupStates[groupIndex].currentSet < group.effectiveSetCount {
                                    let setRest = group.effectiveSetRest
                                    if setRest > epsilon {
                                        cues?.playSound(group.segmentSound)
                                        planStates[planIndex].groupStates[groupIndex].phase = .resting
                                        planStates[planIndex].groupStates[groupIndex].remainingTime = setRest
                                        planStates[planIndex].groupStates[groupIndex].restKind = .set
                                    } else {
                                        planStates[planIndex].groupStates[groupIndex].currentSet += 1
                                        planStates[planIndex].groupStates[groupIndex].currentSegment = 1
                                        planStates[planIndex].groupStates[groupIndex].phase = .running
                                        planStates[planIndex].groupStates[groupIndex].remainingTime = max(0, group.timeForSegment(0))
                                        planStates[planIndex].groupStates[groupIndex].restKind = nil
                                        cues?.playSound(group.startSound)
                                    }
                                } else {
                                    planStates[planIndex].groupStates[groupIndex].isCompleted = true
                                    planStates[planIndex].groupStates[groupIndex].phase = .completed
                                    planStates[planIndex].groupStates[groupIndex].restKind = nil
                                    cues?.playSound(group.endSound)
                                }
                            }
                        } else if planStates[planIndex].groupStates[groupIndex].phase == .resting {
                            if planStates[planIndex].groupStates[groupIndex].restKind == .set {
                                if planStates[planIndex].groupStates[groupIndex].currentSet < group.effectiveSetCount {
                                    planStates[planIndex].groupStates[groupIndex].currentSet += 1
                                    planStates[planIndex].groupStates[groupIndex].currentSegment = 1
                                    planStates[planIndex].groupStates[groupIndex].remainingTime = max(0, group.timeForSegment(0))
                                    planStates[planIndex].groupStates[groupIndex].phase = .running
                                    planStates[planIndex].groupStates[groupIndex].restKind = nil
                                    cues?.playSound(group.startSound)
                                } else {
                                    planStates[planIndex].groupStates[groupIndex].isCompleted = true
                                    planStates[planIndex].groupStates[groupIndex].phase = .completed
                                    planStates[planIndex].groupStates[groupIndex].restKind = nil
                                    cues?.playSound(group.endSound)
                                }
                            } else if planStates[planIndex].groupStates[groupIndex].currentSegment < group.segmentCount {
                                planStates[planIndex].groupStates[groupIndex].currentSegment += 1
                                let nextSegIndex = max(0, planStates[planIndex].groupStates[groupIndex].currentSegment - 1)
                                planStates[planIndex].groupStates[groupIndex].remainingTime = max(0, group.timeForSegment(nextSegIndex))
                                planStates[planIndex].groupStates[groupIndex].phase = .running
                                planStates[planIndex].groupStates[groupIndex].restKind = nil
                                cues?.playSound(group.segmentSound)
                            } else {
                                planStates[planIndex].groupStates[groupIndex].isCompleted = true
                                planStates[planIndex].groupStates[groupIndex].phase = .completed
                                planStates[planIndex].groupStates[groupIndex].restKind = nil
                                cues?.playSound(group.endSound)
                            }
                        } else {
                            remainingElapsed = 0
                        }
                    }
                }
            }
        }

        cues?.play(on: soundManager)
        if let state = liveActivityState() {
            TrainingLiveActivityManager.shared.update(state)
        }
        if allCompleted {
            timer?.invalidate()
            saveTrainingRecords(completed: true)
            if let final = liveActivityState(isComplete: true) {
                TrainingLiveActivityManager.shared.end(final: final, keepVisibleFor: 90)
            }
        }
    }

    private func togglePauseGroup(planIndex: Int, groupIndex: Int) {
        tick()
        planStates[planIndex].groupStates[groupIndex].isPaused.toggle()
        if let state = liveActivityState() {
            TrainingLiveActivityManager.shared.update(state)
        }
    }

    private func toggleGlobalPause() {
        tick()
        isGlobalPaused.toggle()
        if let state = liveActivityState() {
            TrainingLiveActivityManager.shared.update(state)
        }
    }

    private func stopTraining() {
        timer?.invalidate()
        TrainingLiveActivityManager.shared.end(
            final: liveActivityState(isComplete: allCompleted),
            keepVisibleFor: allCompleted ? 90 : 0
        )
        if sessionStartedAt != nil, !isCountdown {
            saveTrainingRecords(completed: false)
        }
        dismiss()
    }

    private func restartTraining() {
        timer?.invalidate()
        TrainingLiveActivityManager.shared.end()
        isGlobalPaused = false
        initializeStates()
        startCountdown()
    }

    private func saveTrainingRecords(completed: Bool) {
        let endAt = Date()
        for index in session.plans.indices where index < planStates.count && !planStates[index].didSaveRecord {
            let groups = planStates[index].groupStates
            guard let seconds = groups.map(\.trainingSeconds).max(), seconds > 0 else { continue }
            planStates[index].didSaveRecord = true
            guard let record = try? TrainingRecordFactory.makeRecord(
                for: session.plans[index].training,
                userId: StorageManager.shared.currentUser?.id ?? "",
                sessionStartedAt: sessionStartedAt,
                endAt: endAt,
                completed: completed || groups.allSatisfy(\.isCompleted),
                trainingSeconds: seconds
            ) else { continue }
            StorageManager.shared.addTrainingRecord(record)
        }
    }

    // MARK: - Live Activity snapshot

    private static func mmss(_ value: Double) -> String {
        let seconds = max(0, Int(value.rounded()))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func activeSnapshotTarget() -> (planIndex: Int, groupIndex: Int)? {
        var paused: (Int, Int)?
        for (planIndex, plan) in planStates.enumerated() {
            for (groupIndex, group) in plan.groupStates.enumerated() where !group.isCompleted {
                if !group.isPaused { return (planIndex, groupIndex) }
                if paused == nil { paused = (planIndex, groupIndex) }
            }
        }
        if let paused { return paused }
        guard let lastPlan = planStates.indices.last,
              let lastGroup = planStates[lastPlan].groupStates.indices.last else { return nil }
        return (lastPlan, lastGroup)
    }

    private func liveActivityState(isComplete: Bool = false) -> TrainingActivityAttributes.ContentState? {
        guard let (planIndex, groupIndex) = activeSnapshotTarget(),
              planIndex < session.plans.count,
              groupIndex < planStates[planIndex].groupStates.count else { return nil }
        let state = planStates[planIndex].groupStates[groupIndex]
        let group = session.plans[planIndex].training.groups[groupIndex]
        if isCountdown, !isComplete {
            return clock.preparationActivity(kind: "pace_run".localized, title: batchSessionTitle,
                                             accentHex: group.colorHex, paused: isGlobalPaused)
        }
        let segmentCount = max(1, group.segmentCount)
        let segment = min(max(state.currentSegment, 1), segmentCount)
        let distance = Int(group.distanceForSegment(segment - 1).rounded())
        let sets = group.effectiveSetCount
        let set = min(max(state.currentSet, 1), sets)
        let paused = state.isPaused || isGlobalPaused
        let complete = isComplete || state.isCompleted

        let phase: String
        if complete {
            phase = "completed".localized
        } else if state.phase == .resting {
            phase = state.restKind == .set ? "set_rest_label".localized : "resting".localized
        } else {
            phase = String(format: "current_segment".localized, segment, segmentCount) + " · \(distance) m"
        }

        let detail: String
        if complete {
            detail = String(format: "live_total_format".localized, group.plannedRunningDistance)
        } else if state.phase == .resting {
            let plannedRest = state.restKind == .set
                ? group.effectiveSetRest
                : group.restAfterSegment(max(0, segment - 1))
            detail = String(format: "live_rest_format".localized, Self.mmss(plannedRest))
        } else {
            detail = String(format: "live_target_format".localized, Self.mmss(group.timeForSegment(segment - 1)))
        }

        let step = sets > 1
            ? String(format: "live_set_step".localized, set, sets) + "  \(segment)/\(segmentCount)"
            : "\(segment) / \(segmentCount)"

        let status: String
        if complete { status = "completed".localized }
        else if paused { status = "paused".localized }
        else if state.phase == .resting { status = "resting".localized }
        else { status = "running".localized }

        let endDate: Date? = (paused || complete) ? nil : clock.sampleDate.addingTimeInterval(max(0, state.remainingTime))

        return .init(
            kindLabel: "pace_run".localized,
            planTitle: batchSessionTitle,
            phaseLabel: phase,
            detailLabel: detail,
            stepLabel: step,
            compactLabel: "\(segment)/\(segmentCount)",
            remainingText: TrainingSessionClock.remainingText(state.remainingTime),
            endDate: endDate,
            progress: overallProgress,
            accentHex: group.colorHex,
            isPaused: paused,
            isComplete: complete,
            statusLabel: status
        )
    }

    private var batchSessionTitle: String {
        let titles = session.plans.map(\.title).filter { !$0.isEmpty }
        if titles.isEmpty { return "pace_run".localized }
        return titles.joined(separator: " · ")
    }

    private var overallProgress: Double {
        var total = 0
        var done = 0.0
        for (plan, state) in zip(session.plans, planStates) {
            for (group, groupState) in zip(plan.training.groups, state.groupStates) {
                total += group.segmentCount * group.effectiveSetCount
                done += groupState.completedSteps(in: group)
            }
        }
        return done / Double(max(1, total))
    }

    private func completedGroupCount(for planIndex: Int) -> Int {
        guard planIndex < planStates.count else { return 0 }
        return planStates[planIndex].groupStates.filter(\.isCompleted).count
    }

    private func planProgressText(for launchPlan: PaceRunLaunchPlan, planIndex: Int) -> String {
        let total = launchPlan.training.groups.count
        let completed = completedGroupCount(for: planIndex)
        if total > 0 && completed == total {
            return "completed".localized
        }
        return "\(completed)/\(total)"
    }
}
