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
