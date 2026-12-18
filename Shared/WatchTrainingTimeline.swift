import Foundation

/// The phone runs groups in parallel. A watch follows the group selected by
/// its wearer. Team rosters stay on the coaching device.
nonisolated enum WatchPlanPolicy {
    static func includes(_ plan: SavedPlan) -> Bool {
        guard plan.trainingType == .intervalTraining,
              let json = try? JSONSerialization.jsonObject(with: plan.configData) as? [String: Any],
              let groups = json["groups"] as? [[String: Any]] else { return true }
        return !groups.contains { ($0["athletes"] as? [String])?.isEmpty == false }
    }
}

/// One set of steps plus its recovery. Deriving the current step from elapsed
/// time keeps the screen and cue on the same clock, even after suspension.
struct WatchTrainingTimeline: Identifiable {
    enum Phase: Equatable { case run, rest, setRest, complete }
    enum Cue: Equatable {
        case start(SoundType), split(SoundType), rest(SoundType), warning(Int), finish(SoundType), countdown(SoundType?)
    }

    struct Reading: Equatable {
        let phase: Phase
        let set: Int
        let rep: Int
        let remaining: Double
        let fraction: Double
        let distance: Int
        let entry: Cue
        let timeSinceEntry: Double
        var seconds: Int { max(0, Int(ceil(remaining))) }
    }

    private struct Step {
        let start: Double
        let duration: Double
        let phase: Phase
        let rep: Int
        let distance: Int
        let cue: Cue
    }

    let id: UUID
    let name: String
    let sets: Int
    let repetitions: Int
    let countdown: Int
    let type: TrainingType
    let totalDistance: Int
    let endSound: SoundType
    private var isQuickTimer = false
    private var quickTick: SoundType?

    // Count every preparation second. Only recovery warnings use the lead limit.
    func preparationCue(_ seconds: Int) -> Cue? {
        guard seconds > 0, seconds <= countdown else { return nil }
        return .countdown(quickTick)
    }

    // Plan the next wake-up against the actual second or stage boundary.
    // During work a few progress updates per second suffice. Always derive the
    // new position from the monotonic clock, never from the number of updates.
    static func nextUpdate(afterRemaining remaining: Double, showingProgress: Bool) -> TimeInterval {
        let untilChange = remaining - (ceil(remaining) - 1)
        return max(0.002, min(showingProgress ? 0.2 : 1, untilChange))
    }

    var firstCue: Cue {
        preparationCue(countdown) ?? previewCue
    }

    var previewCue: Cue { steps[0].cue }
    private let lead: Int
    private let setRest: Double
    private var steps: [Step] = []
    private var cycle: Double = 0
    var duration: Double { cycle * Double(sets) - setRest }

    static func choices(for plan: SavedPlan) -> [Self] {
        guard WatchPlanPolicy.includes(plan) else { return [] }
        let decoder = JSONDecoder()
        switch plan.trainingType {
        case .intervalTraining:
            guard let training = try? decoder.decode(IntervalTraining.self, from: plan.configData) else { return [] }
            return training.groups.compactMap { group in
                var timeline = Self(interval: group, countdown: training.countdownSeconds)
                if training.isQuickTimer == true {
                    timeline?.isQuickTimer = true
                    timeline?.quickTick = SoundType.sets.first { $0.sounds.first == group.startSound }?.sounds[1]
                }
                return timeline
            }
        case .paceRun:
            guard let training = try? decoder.decode(PaceRunTraining.self, from: plan.configData) else { return [] }
            return training.groups.compactMap { Self(pace: $0, countdown: training.countdownSeconds) }
        }
    }

    func recordSnapshot(for plan: SavedPlan) -> String {
        if isQuickTimer, let config = String(data: plan.configData, encoding: .utf8) { return config }
        return name.isEmpty ? plan.name : name
    }

    init?(interval group: IntervalGroup, countdown: Int) {
        guard (0...IntervalPlanLimits.maxRunDistance).contains(group.runDistance),
              group.effectiveRepetitions <= IntervalPlanLimits.maxRepetitions,
              group.effectiveSetCount <= IntervalPlanLimits.maxSetCount,
              group.effectiveSetRest <= IntervalPlanLimits.maxSetRestSeconds else { return nil }
        id = group.id
        name = group.name
        sets = group.effectiveSetCount
        repetitions = group.effectiveRepetitions
        self.countdown = min(IntervalPlanLimits.maxCountdown, max(0, countdown))
        type = .intervalTraining
        endSound = group.endSound
        lead = group.restCountdownLeadSeconds
        setRest = group.effectiveSetRest
        totalDistance = group.runDistance * repetitions * sets
        for index in 0..<repetitions {
            let run = group.runTimeForRep(index)
            guard run > 0, run <= Double(IntervalPlanLimits.maxRunTimeSeconds),
                  group.restTimeForRep(index) <= Double(IntervalPlanLimits.maxRestTimeSeconds) else { return nil }
            append(.run, index, run, .start(group.startSound), distance: group.runDistance)
            if index < repetitions - 1 {
                append(.rest, index, group.restTimeForRep(index), .rest(group.restSound))
            }
        }
        guard cycle > 0 else { return nil }
        append(.setRest, repetitions - 1, setRest, .rest(group.restSound))
    }

    init?(pace group: PaceRunGroup, countdown: Int) {
        guard group.effectiveSetCount <= PacePlanLimits.maxSetCount,
              group.effectiveSetRest <= PacePlanLimits.maxSetRestSeconds else { return nil }
        if let segments = group.customSegments, !segments.isEmpty {
            guard segments.count <= PacePlanLimits.maxCustomSegments,
                  segments.allSatisfy({ (1...PacePlanLimits.maxSegmentDistance).contains($0.distance) }) else { return nil }
        } else {
            guard (1...PacePlanLimits.maxTotalDistance).contains(group.totalDistance),
                  (1...PacePlanLimits.maxSegmentDistance).contains(group.segmentDistance) else { return nil }
        }
        id = group.id
        name = group.name
        sets = group.effectiveSetCount
        repetitions = group.segmentCount
        self.countdown = min(PacePlanLimits.maxCountdown, max(1, countdown))
        type = .paceRun
        endSound = group.endSound
        lead = max(1, group.countdownSeconds)
        setRest = group.effectiveSetRest
        totalDistance = group.plannedRunningDistance
        for index in 0..<repetitions {
            let run = group.timeForSegment(index)
            guard run > 0, run <= PacePlanLimits.maxTotalTimeSeconds,
                  group.restAfterSegment(index) <= PacePlanLimits.maxTotalTimeSeconds else { return nil }
            let distance = Int(group.distanceForSegment(index))
            append(.run, index, run,
                   index == 0 ? .start(group.startSound) : .split(group.segmentSound), distance: distance)
            if index < repetitions - 1 {
                append(.rest, index, group.restAfterSegment(index), .split(group.segmentSound))
            }
        }
        guard cycle > 0 else { return nil }
        append(.setRest, repetitions - 1, setRest, .split(group.segmentSound))
    }

    private mutating func append(_ phase: Phase, _ index: Int, _ seconds: Double, _ cue: Cue, distance: Int = 0) {
        guard seconds > 0 else { return }
        steps.append(Step(start: cycle, duration: seconds, phase: phase, rep: index + 1, distance: distance, cue: cue))
        cycle += seconds
    }

    func reading(at elapsed: Double) -> Reading {
        let time = max(0, elapsed)
        guard time < duration else {
            return Reading(phase: .complete, set: sets, rep: repetitions, remaining: 0,
                           fraction: 1, distance: 0, entry: .finish(endSound), timeSinceEntry: time - duration)
        }
        let setIndex = min(sets - 1, Int(time / cycle))
        let offset = time - Double(setIndex) * cycle
        let step = steps.last(where: { $0.start <= offset }) ?? steps[0]
        let remaining = max(0, step.start + step.duration - offset)
        return Reading(phase: step.phase, set: setIndex + 1, rep: step.rep, remaining: remaining,
                       fraction: 1 - remaining / step.duration, distance: step.distance, entry: step.cue,
                       timeSinceEntry: offset - step.start)
    }

    // A delayed callback can land just after a split. Measure the age of the
    // current event itself, and never replay the intervening events.
    func liveCue(from previous: Reading?, to next: Reading) -> Cue? {
        guard let cue = cue(from: previous, to: next) else { return nil }
        return remainingWindow(for: cue, at: next) > 0 ? cue : nil
    }

    // A wake-up can straddle the start of a long interval. Allow its current
    // first second, never a catch-up burst or a cue beside the next boundary.
    // Audio queue time draws from this same budget.
    func remainingWindow(for cue: Cue, at next: Reading) -> TimeInterval {
        switch cue {
        case .warning, .countdown:
            return 0.5 - (Double(next.seconds) - next.remaining)
        case .start, .rest:
            let window = min(1, 0.5 * (next.remaining + next.timeSinceEntry))
            return window - next.timeSinceEntry
        case .finish:
            return 1 - next.timeSinceEntry
        case .split:
            return 0.5 - next.timeSinceEntry
        }
    }

    // Warm just the next boundary, especially after a long quiet interval.
    // This is a hint only. Actual playback always comes from the live clock.
    func nextBeat(after current: Reading, at elapsed: Double) -> Cue? {
        guard current.phase != .complete else { return nil }
        let untilBoundary = current.remaining - Double(current.seconds - 1)
        guard untilBoundary > 0.35 else { return nil }
        let future = reading(at: elapsed + untilBoundary + 0.000001)
        return cue(from: current, to: future)
    }

    func cue(from previous: Reading?, to next: Reading) -> Cue? {
        guard let previous, previous.phase == next.phase, previous.set == next.set,
              previous.rep == next.rep else { return next.entry }
        guard next.phase == .rest || next.phase == .setRest,
              next.seconds < previous.seconds, next.seconds > 0, next.seconds <= lead else { return nil }
        if let quickTick { return .countdown(quickTick) }
        return .warning(next.seconds)
    }
}
