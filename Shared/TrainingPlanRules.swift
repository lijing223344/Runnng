// Limits and distance calculations used by the coaching and watch apps.
nonisolated enum PacePlanLimits {
    static let maxCountdown = 60
    static let maxSetCount = 200
    static let maxTotalDistance = 100_000
    static let maxSegmentDistance = 5_000
    static let maxCustomSegments = 200
    static let maxSetRestSeconds: Double = 3_600
    static let maxTotalTimeSeconds: Double = 24 * 60 * 60
    static let minSegmentTimeSeconds: Double = 0.1
}

nonisolated enum IntervalPlanLimits {
    static let maxCountdown = 60
    static let maxSetCount = 200
    static let maxRepetitions = 300
    static let maxCustomRepeats = 300
    static let maxRunDistance = 100_000
    static let maxRunTimeSeconds = 24 * 60 * 60
    static let maxRestTimeSeconds = 24 * 60 * 60
    static let maxSetRestSeconds: Double = 3_600
}

extension PaceRunGroup {
    static func uniformSegmentCount(total: Int, step: Int) -> Int {
        1 + (max(1, total) - 1) / max(1, step)
    }

    /// Uniform pace means constant speed, even when the last split is short.
    /// Old plans cached total time / split count. Never schedule off that cache.
    static func splitSeconds(distance: Int, total: Int, seconds: Double) -> Double {
        guard total > 0, seconds.isFinite, seconds > 0 else { return 0 }
        return seconds * Double(min(total, max(0, distance))) / Double(total)
    }

    func timeForSegment(_ index: Int) -> Double {
        guard index >= 0, index < segmentCount else { return 0 }
        if let segments = customSegments, !segments.isEmpty { return segments[index].time }
        return Self.splitSeconds(distance: Int(distanceForSegment(index)), total: totalDistance, seconds: totalTime)
    }

    /// Get distance for segment at index
    func distanceForSegment(_ index: Int) -> Double {
        guard index >= 0, index < segmentCount else { return 0 }
        if let segments = customSegments, !segments.isEmpty {
            return Double(max(0, segments[index].distance))
        }
        let step = max(1, segmentDistance)
        return Double(min(step, max(0, totalDistance) - index * step))
    }

    var plannedRunningDistance: Int {
        if let segments = customSegments, !segments.isEmpty {
            let metersPerSet = segments.reduce(0) { $0 + max(0, $1.distance) }
            return metersPerSet * effectiveSetCount
        }
        return max(0, totalDistance) * effectiveSetCount
    }
}

extension IntervalGroup {
    var uniformRunSeconds: Double {
        guard let exact = preciseRunTime, exact.isFinite, exact >= 1,
              exact <= Double(IntervalPlanLimits.maxRunTimeSeconds),
              exact.rounded() == Double(runTime) else { return Double(max(0, runTime)) }
        return exact
    }

    mutating func setUniformRun(seconds: Double) {
        let duration = min(Double(IntervalPlanLimits.maxRunTimeSeconds), max(1, seconds))
        runTime = Int(duration.rounded())
        preciseRunTime = duration == Double(runTime) ? nil : duration
    }

    var meanRunSeconds: Double {
        guard let repeats = customRepeats, !repeats.isEmpty else { return uniformRunSeconds }
        return repeats.reduce(0) { $0 + $1.runTime } / Double(repeats.count)
    }
}
