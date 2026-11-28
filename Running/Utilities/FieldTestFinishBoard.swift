import Foundation

// MARK: - Finish board
//
// Who is still running and who is out, for one sitting of a test. A tap on an
// athlete means "they were not on the line when the beep sounded" — the event
// a paper recorder marks. A tap lands on the beep nearest to it, so a tap a
// little early or late still counts for the right line, and the same line is
// never counted twice. The rule of the test ends the athlete by itself:
//   Yo-Yo      out on the second infraction (theyoyotest.com)
//   30-15 IFT   out on the third missed zone in a row (Buchheit)
//   SRBT       out on the third missed line in a row (HIIT Manual)
// The score is the last run they got through clean — never the one they failed.

nonisolated struct FieldTestFinishBoard: Sendable {
    struct Finish: Hashable, Sendable {
        var athleteID: UUID
        var score: FieldTestScore
        /// They gave up or were taken off; otherwise the rule ended them.
        var withdrew: Bool
    }

    enum Outcome: Equatable, Sendable {
        case ignored
        /// Marked, still in the test.
        case marked(total: Int, consecutive: Int)
        case finished(Finish)
    }

    private enum Event: Sendable {
        case miss(UUID, Int)
        case withdraw(UUID)

        var athleteID: UUID {
            switch self {
            case .miss(let athleteID, _), .withdraw(let athleteID): return athleteID
            }
        }
    }

    private struct Entry: Sendable {
        var missed: Set<Int> = []
        var finish: Finish?
    }

    let athleteIDs: [UUID]
    private let test: FieldTestProtocol
    /// Every moment an athlete has to be on a line, in order, with the segment
    /// it belongs to.
    private let checkpoints: [(time: TimeInterval, segment: Int)]
    private var entries: [UUID: Entry]
    /// What the coach tapped, oldest first; undo walks back through it.
    private var events: [Event] = []

    private static let infractionsBeforeOut = 2
    private static let consecutiveBeforeOut = 3

    init(test: FieldTestProtocol, athleteIDs: [UUID]) {
        self.test = test
        self.athleteIDs = athleteIDs
        self.checkpoints = Self.checkpoints(for: test)
        var entries: [UUID: Entry] = [:]
        for athleteID in athleteIDs { entries[athleteID] = Entry() }
        self.entries = entries
    }

    private static func checkpoints(for test: FieldTestProtocol) -> [(time: TimeInterval, segment: Int)] {
        switch test.kind.family {
        case .yoyo:
            // Both lines of every run: the turn and the finish.
            return test.segments.enumerated().flatMap { index, segment in
                [segment.startTime + (segment.turnOffset ?? 0), segment.endTime].map { ($0, index) }
            }
        case .intermittentFitness:
            // A beep every half court inside the 30 s run. The beep that starts
            // a run is a start signal, not a line to be reached.
            return test.segments.enumerated().flatMap { index, segment in
                test.cues.compactMap { cue in
                    guard case .beep = cue.kind,
                          cue.time > segment.startTime, cue.time < segment.endTime else { return nil }
                    return (cue.time, index)
                }
            }
        case .shuttleBeep:
            return test.segments.enumerated().map { ($0.element.endTime, $0.offset) }
        }
    }

    // MARK: State

    private func isRunning(_ athleteID: UUID) -> Bool {
        entries[athleteID]?.finish == nil
    }

    /// Roster order, kept so tiles never jump under a thumb.
    var running: [UUID] { athleteIDs.filter { isRunning($0) } }

    var isEveryoneDone: Bool { athleteIDs.allSatisfy { !isRunning($0) } }

    var canUndo: Bool { !events.isEmpty }

    /// Misses so far: in total, and in a row counting back from the last one.
    func misses(of athleteID: UUID) -> (total: Int, consecutive: Int)? {
        guard let entry = entries[athleteID], entry.finish == nil, let last = entry.missed.max() else { return nil }
        return (entry.missed.count, Self.consecutiveMisses(endingAt: last, in: entry.missed))
    }

    func finish(of athleteID: UUID) -> Finish? {
        entries[athleteID]?.finish
    }

    // MARK: Taps

    /// The athlete was not on the line for a beep. `time` is the moment of the tap.
    @discardableResult
    mutating func miss(_ athleteID: UUID, at time: TimeInterval) -> Outcome {
        guard var entry = entries[athleteID], entry.finish == nil,
              time >= 0, let checkpoint = nearestCheckpoint(to: time) else { return .ignored }
        // A second tap for the same line — a thumb that bounced — changes nothing.
        guard !entry.missed.contains(checkpoint) else { return .ignored }

        entry.missed.insert(checkpoint)
        events.append(.miss(athleteID, checkpoint))
        let consecutive = Self.consecutiveMisses(endingAt: checkpoint, in: entry.missed)
        let total = entry.missed.count

        let isOut = test.kind.family == .yoyo
            ? total >= Self.infractionsBeforeOut
            : consecutive >= Self.consecutiveBeforeOut
        if isOut {
            let finish = Finish(athleteID: athleteID, score: score(at: time, missed: entry.missed), withdrew: false)
            entry.finish = finish
            entries[athleteID] = entry
            return .finished(finish)
        }
        entries[athleteID] = entry
        return .marked(total: total, consecutive: consecutive)
    }

    /// The athlete gives up, or the coach takes them off. Nil while nothing
    /// has been completed that could be scored.
    @discardableResult
    mutating func withdraw(_ athleteID: UUID, at time: TimeInterval) -> Finish? {
        guard var entry = entries[athleteID], entry.finish == nil else { return nil }
        let score = score(at: time, missed: entry.missed)
        guard score.isValid else { return nil }
        let finish = Finish(athleteID: athleteID, score: score, withdrew: true)
        entry.finish = finish
        entries[athleteID] = entry
        events.append(.withdraw(athleteID))
        return finish
    }

    /// The protocol has run out: everyone still going has done all of it.
    @discardableResult
    mutating func finishAll(at time: TimeInterval) -> [Finish] {
        var finishes: [Finish] = []
        for athleteID in running {
            let entry = entries[athleteID] ?? Entry()
            let finish = Finish(athleteID: athleteID, score: score(at: time, missed: entry.missed), withdrew: false)
            entries[athleteID]?.finish = finish
            finishes.append(finish)
        }
        return finishes
    }

    /// Takes back the last tap and puts the athlete back in the test.
    @discardableResult
    mutating func undo() -> UUID? {
        guard let event = events.popLast() else { return nil }
        switch event {
        case .miss(let athleteID, let checkpoint):
            guard var entry = entries[athleteID] else { return athleteID }
            entry.missed.remove(checkpoint)
            // A tap that ended them takes them out with it.
            if entry.finish?.withdrew == false { entry.finish = nil }
            entries[athleteID] = entry
        case .withdraw(let athleteID):
            entries[athleteID]?.finish = nil
        }
        return event.athleteID
    }

    /// One result per athlete who ended with a score, in roster order.
    func results(date: Date) -> [FieldTestResult] {
        athleteIDs.compactMap { athleteID in
            guard let finish = entries[athleteID]?.finish, finish.score.isValid else { return nil }
            return FieldTestResult(kind: test.kind, athleteID: athleteID, date: date, score: finish.score)
        }
    }

    // MARK: Scoring

    private func score(at time: TimeInterval, missed: Set<Int>) -> FieldTestScore {
        let done = test.completedSegments(at: time)
        guard done > 0 else { return .empty }
        switch test.kind.family {
        case .intermittentFitness:
            // Scored by the last stage the athlete got through; one or two
            // missed zones inside a stage do not take the stage away.
            return test.score(completedSegments: done)
        case .yoyo:
            guard let last = lastCleanSegment(before: done, missed: missed) else { return .empty }
            return test.score(completedSegments: last + 1)
        case .shuttleBeep:
            // The speed is the one of the last level every shuttle of which
            // was clean; the shuttles are what they actually ran.
            guard let last = lastCleanSegment(before: done, missed: missed) else { return .empty }
            var score = test.score(completedSegments: last + 1)
            score.completedSegments = done
            return score
        }
    }

    /// The last closed segment no line of which was missed, or nil when there is none.
    private func lastCleanSegment(before done: Int, missed: Set<Int>) -> Int? {
        guard done > 0 else { return nil }
        return stride(from: done - 1, through: 0, by: -1).first { segment in
            !missed.contains { checkpoints[$0].segment == segment }
        }
    }

    /// The beep a tap refers to: the one nearest in time.
    private func nearestCheckpoint(to time: TimeInterval) -> Int? {
        guard !checkpoints.isEmpty else { return nil }
        var low = 0
        var high = checkpoints.count
        while low < high {
            let mid = (low + high) / 2
            if checkpoints[mid].time < time { low = mid + 1 } else { high = mid }
        }
        // `low` is the first beep at or after the tap; the one before it may be nearer.
        guard low > 0 else { return 0 }
        guard low < checkpoints.count else { return checkpoints.count - 1 }
        return time - checkpoints[low - 1].time <= checkpoints[low].time - time ? low - 1 : low
    }

    private static func consecutiveMisses(endingAt checkpoint: Int, in missed: Set<Int>) -> Int {
        var count = 0
        var index = checkpoint
        while missed.contains(index) {
            count += 1
            index -= 1
        }
        return count
    }
}
