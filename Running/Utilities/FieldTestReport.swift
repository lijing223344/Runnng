import Foundation

// MARK: - Field test reporting
//
// What the result screens, the history and the exports all read from raw
// results, in one place so they cannot disagree.

nonisolated enum FieldTestReport {
    /// Everyone who sat the same test on the same day — one record sheet.
    struct Session: Identifiable, Equatable, Sendable {
        var kind: FieldTestKind
        var day: Date
        /// Best first.
        var results: [FieldTestResult]

        var startedAt: Date { results.first?.date ?? day }
        var id: String { kind.rawValue + "@" + String(startedAt.timeIntervalSince1970) }

        var best: FieldTestResult? { results.first }
    }

    /// `athletes` only settles ties (see `ranked`); a result whose athlete is
    /// gone from the roster still lands, after the rest.
    static func sessions(from results: [FieldTestResult], athletes: [Athlete] = [],
                         calendar: Calendar = .current, separateSittings: Bool = false) -> [Session] {
        // Keep the day aggregate for reports. History actions apply to exactly
        // one start time, even if the same test was repeated that afternoon.
        let grouped = Dictionary(grouping: results) { result in
            let key = separateSittings ? result.date : calendar.startOfDay(for: result.date)
            return result.kind.rawValue + "@" + String(key.timeIntervalSince1970)
        }
        let order = Athlete.inTileOrder(athletes).map(\.id)
        return grouped.values.compactMap { group -> Session? in
            guard let kind = group.first?.kind, let day = group.first.map({ calendar.startOfDay(for: $0.date) }) else { return nil }
            return Session(kind: kind, day: day, results: ranked(group, order: order))
        }
        .sorted { lhs, rhs in
            if separateSittings && lhs.startedAt != rhs.startedAt { return lhs.startedAt > rhs.startedAt }
            return lhs.day == rhs.day ? lhs.kind.rawValue < rhs.kind.rawValue : lhs.day > rhs.day
        }
    }

    /// Best result first. A whole squad often stops on the same figure, and
    /// the coach reads that list against the tiles they were tapping: so ties
    /// keep the tiles' order (by jersey number, `order`), not the UUIDs.
    static func ranked(_ results: [FieldTestResult], order: [UUID] = []) -> [FieldTestResult] {
        let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return results.sorted { lhs, rhs in
            guard let left = headline(of: lhs.score), let right = headline(of: rhs.score) else {
                return headline(of: lhs.score) != nil
            }
            if left != right { return left > right }
            let leftPlace = place[lhs.athleteID] ?? order.count
            let rightPlace = place[rhs.athleteID] ?? order.count
            return leftPlace == rightPlace ? lhs.athleteID.uuidString < rhs.athleteID.uuidString : leftPlace < rightPlace
        }
    }

    /// The figure a test is read by: metres for the Yo-Yo, speed for the others.
    static func headline(of score: FieldTestScore) -> Double? {
        score.levelShuttle != nil ? score.distance : score.finalSpeedKmh
    }

    /// The athlete's previous sitting in the same test.
    static func previous(of result: FieldTestResult, in earlier: [FieldTestResult]) -> FieldTestResult? {
        earlier.filter { $0.athleteID == result.athleteID && $0.kind == result.kind && $0.date < result.date }
            .max { $0.date < $1.date }
    }

    /// Change against the previous sitting, in the headline figure; nil on a first sitting.
    static func change(of result: FieldTestResult, in earlier: [FieldTestResult]) -> Double? {
        guard let previous = previous(of: result, in: earlier),
              let now = headline(of: result.score), let before = headline(of: previous.score) else { return nil }
        return now - before
    }

    static func median(of values: [Double]) -> Double? {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}

extension FieldTestResult {
    /// The same result a segment further or back, scored the way the test scores it.
    /// The beep test moves by whole levels, because its result is a level speed.
    /// Nil when there is nothing to move: no score, or already at the first or last one.
    func adjustingSegments(by delta: Int) -> FieldTestResult? {
        guard delta != 0, score.isValid else { return nil }
        let test = FieldTestProtocol.of(kind)
        var next = self
        switch kind.family {
        case .yoyo, .intermittentFitness:
            let count = score.completedSegments + delta
            guard count >= 1, count <= test.segments.count else { return nil }
            next.score = test.score(completedSegments: count)
        case .shuttleBeep:
            let level = score.completedStages + delta
            guard level >= 1, level <= test.stages.count else { return nil }
            let shuttles = test.stages[..<level].reduce(0) { $0 + $1.shuttles }
            next.score = test.score(completedSegments: shuttles)
        }
        return next
    }
}
