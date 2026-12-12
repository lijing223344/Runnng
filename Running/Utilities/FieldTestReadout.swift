import Foundation

// MARK: - Live readout

/// What the live screen shows at one moment of a test.
nonisolated struct FieldTestReadout: Sendable {
    enum WaitsFor: Equatable, Sendable {
        /// The beep the athletes have to be on a line for.
        case lineBeep
        /// A 30-15 stage is running past its last line: its whistle ends the run.
        case stageEnd
        /// The next run starts.
        case nextStart
        /// Nothing left to wait for.
        case nothing
    }

    /// As printed: "15" or "13.5" for a Yo-Yo speed level, the stage number for the 30-15,
    /// the speed for the beep test.
    var stageLabel: String
    var speedKmh: Double
    var shuttle: (index: Int, count: Int)?
    var stage: (index: Int, count: Int)?
    /// Seconds run inside a 30-15 stage.
    var elapsedInRun: TimeInterval?
    var waitsFor: WaitsFor
    /// How long until it comes, out of `total`.
    var remaining: TimeInterval
    var total: TimeInterval

    static func make(test: FieldTestProtocol, progress: FieldTestProgress) -> FieldTestReadout {
        guard !test.segments.isEmpty else {
            return FieldTestReadout(stageLabel: "", speedKmh: 0, shuttle: nil, stage: nil, elapsedInRun: nil,
                                    waitsFor: .nothing, remaining: 0, total: 1)
        }
        let segment = test.segments[min(progress.segmentIndex, test.segments.count - 1)]
        let isIntermittent = test.kind.family == .intermittentFitness
        var readout = FieldTestReadout(
            stageLabel: isIntermittent ? "\(progress.stageIndex + 1)" : segment.stage.label,
            speedKmh: segment.stage.speedKmh,
            shuttle: isIntermittent ? nil : (segment.shuttleIndex, segment.stage.shuttles),
            stage: test.kind.family == .yoyo ? nil : (progress.stageIndex, test.stages.count),
            elapsedInRun: nil,
            waitsFor: .nothing,
            remaining: 0,
            total: 1
        )

        switch progress.phase {
        case .leadIn:
            readout.waitsFor = .nextStart
            readout.remaining = max(0, progress.remainingInPhase)
            readout.total = test.leadIn
        case .finished:
            break
        case .resting:
            readout.waitsFor = .nextStart
            readout.remaining = max(0, progress.remainingInPhase)
            readout.total = segment.rest
        case .running:
            let elapsed = progress.elapsedInPhase
            readout.waitsFor = .lineBeep
            switch test.kind.family {
            case .yoyo:
                // The turn is one beep, the finish the next.
                let turn = segment.turnOffset ?? segment.duration / 2
                if elapsed < turn {
                    readout.remaining = turn - elapsed
                    readout.total = turn
                } else {
                    readout.remaining = segment.duration - elapsed
                    readout.total = segment.duration - turn
                }
            case .shuttleBeep:
                readout.remaining = max(0, progress.remainingInPhase)
                readout.total = segment.duration
            case .intermittentFitness:
                readout.elapsedInRun = elapsed
                let time = segment.startTime + elapsed
                // The start tone is a cue too: the ring fills from the last sound to the next.
                let lines = [segment.startTime] + test.cues.compactMap { cue -> TimeInterval? in
                    guard case .beep = cue.kind,
                          cue.time >= segment.startTime, cue.time < segment.endTime else { return nil }
                    return cue.time
                }
                if let next = lines.first(where: { $0 > time + 1e-9 }) {
                    let previous = lines.last(where: { $0 <= time + 1e-9 }) ?? segment.startTime
                    readout.remaining = next - time
                    readout.total = next - previous
                } else {
                    readout.waitsFor = .stageEnd
                    readout.remaining = max(0, progress.remainingInPhase)
                    readout.total = readout.remaining
                }
            }
        }
        return readout
    }
}
