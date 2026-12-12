import Foundation

struct PaceRunLaunchPlan: Identifiable {
    let id: UUID
    let title: String
    let training: PaceRunTraining
}

struct PaceRunLaunchSession: Identifiable {
    let id = UUID()
    let plans: [PaceRunLaunchPlan]
}

struct IntervalLaunchPlan: Identifiable {
    let id: UUID
    let title: String
    let training: IntervalTraining
}

struct IntervalLaunchSession: Identifiable {
    let id = UUID()
    let plans: [IntervalLaunchPlan]
}

/// Each group starts together. Display the range per athlete and the time
/// until the last group finishes, including one shared preparation countdown.
struct TrainingPreview {
    let metres: String
    let repetitions: String
    let seconds: Double

    init(pace groups: [PaceRunGroup], countdown: Int) {
        metres = Self.range(groups.map(\.plannedRunningDistance))
        repetitions = Self.range(groups.map { $0.segmentCount * $0.effectiveSetCount })
        seconds = Self.total(groups.map { $0.totalPlannedDuration() }, countdown)
    }

    init(intervals groups: [IntervalGroup], countdown: Int) {
        metres = Self.range(groups.map { $0.runDistance * $0.effectiveRepetitions * $0.effectiveSetCount })
        repetitions = Self.range(groups.map { $0.effectiveRepetitions * $0.effectiveSetCount })
        seconds = Self.total(groups.map { $0.totalPlannedDuration() }, countdown)
    }

    private static func range(_ values: [Int]) -> String {
        guard let low = values.min(), let high = values.max() else { return "—" }
        return low == high ? String(low) : "\(low)–\(high)"
    }

    private static func total(_ durations: [Double], _ countdown: Int) -> Double {
        guard let longest = durations.max() else { return 0 }
        return Double(max(1, countdown)) + longest
    }

    var clock: String {
        let tenths = Int((seconds * 10).rounded())
        let whole = tenths / 10
        let secondsText = String(format: "%02d:%02d", whole / 60 % 60, whole % 60)
        let prefix = whole >= 3600 ? "\(whole / 3600):" : ""
        return prefix + secondsText + (tenths % 10 == 0 ? "" : ".\(tenths % 10)")
    }
}

enum TrainingLaunchFactory {
    static func makePaceHistoryLaunchPlans(
        from plans: [SavedPlan],
        runtimeCountdownSeconds: Int,
        decode: (SavedPlan) -> PaceRunTraining?,
        fallbackTitle: (PaceRunTraining, SavedPlan) -> String
    ) -> [PaceRunLaunchPlan] {
        let countdown = max(1, runtimeCountdownSeconds)
        return plans.compactMap { plan in
            guard var training = decode(plan) else { return nil }
            training.countdownSeconds = countdown
            return PaceRunLaunchPlan(
                id: plan.id,
                title: fallbackTitle(training, plan),
                training: training
            )
        }
    }

    static func makeIntervalHistoryLaunchPlans(
        from plans: [SavedPlan],
        runtimeCountdownSeconds: Int,
        decode: (SavedPlan) -> IntervalTraining?,
        fallbackTitle: (IntervalTraining, SavedPlan) -> String
    ) -> [IntervalLaunchPlan] {
        let countdown = max(1, runtimeCountdownSeconds)
        return plans.compactMap { plan in
            guard var training = decode(plan) else { return nil }
            training.countdownSeconds = countdown
            return IntervalLaunchPlan(
                id: plan.id,
                title: fallbackTitle(training, plan),
                training: training
            )
        }
    }
}
