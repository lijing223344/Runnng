import Foundation

/// Position along the measured course. Zero is the start and one is the far
/// end. Negative positions are reserved for the Yo-Yo recovery lane.
nonisolated struct FieldTestCourse {
    /// What the runner does at each end of this leg. The recorded order of
    /// crossings decides this, including a 30-15 stage that begins at B.
    enum Boundary { case through, turn, ready }
    let entry, exit: Boundary
    var position: Double
    var target: Double
    var heading: Double
    var moving: Bool
    var legStart: Double
    var legFraction: Double
    var legDuration: TimeInterval

    private init(from: Double, to: Double, fraction: Double, duration: Double, moving: Bool = true,
                 entry: Boundary, exit: Boundary) {
        self.entry = entry
        self.exit = exit
        let fraction = min(1, max(0, fraction))
        legStart = from
        legFraction = fraction
        legDuration = duration
        position = from + (to - from) * fraction
        target = to
        heading = to >= from ? 1 : -1
        self.moving = moving && from != to && fraction < 1
    }

    static func recoveryDistance(for kind: FieldTestKind) -> Double {
        switch kind {
        case .yoyoIR1, .yoyoIR2: return 5
        case .yoyoIE1, .yoyoIE2: return 2.5
        default: return 0
        }
    }

    static func location(in test: FieldTestProtocol, at progress: FieldTestProgress) -> Self {
        let index = progress.segmentIndex
        let segment = test.segments[index]
        let running = progress.phase == .running
        let elapsed = running ? progress.elapsedInPhase : (progress.phase == .leadIn ? 0 : segment.duration)
        switch test.kind.family {
        case .yoyo:
            if progress.phase == .resting {
                let far = -recoveryDistance(for: test.kind) / 20
                let fraction = 2 * progress.elapsedInPhase / segment.rest
                return fraction < 1 ? Self(from: 0, to: far, fraction: fraction, duration: segment.rest / 2, entry: .ready, exit: .turn)
                    : Self(from: far, to: 0, fraction: fraction - 1, duration: segment.rest / 2, entry: .turn, exit: .ready)
            }
            let turn = segment.turnOffset ?? segment.duration / 2
            return elapsed < turn ? Self(from: 0, to: 1, fraction: elapsed / turn, duration: turn, moving: running, entry: .ready, exit: .turn)
                : Self(from: 1, to: 0, fraction: (elapsed - turn) / (segment.duration - turn),
                       duration: segment.duration - turn, moving: running, entry: .turn, exit: .ready)
        case .shuttleBeep:
            let start = Double(index % 2)
            return Self(from: start, to: 1 - start, fraction: elapsed / segment.duration,
                        duration: segment.duration, moving: running, entry: index == 0 ? .ready : .turn, exit: .turn)
        case .intermittentFitness:
            let stage = segment.stage
            let times = stage.lineTimes
            let leg = times.firstIndex(where: { $0 > elapsed + 1e-9 }) ?? times.count
            let prior = leg == 0 ? 0 : times[leg - 1]
            let start = line(at: stage.courseOrigin + leg)
            let end = line(at: stage.courseOrigin + leg + 1)
            let entry: Boundary = leg == 0 ? .ready : start == 0.5 ? .through : .turn
            if leg < times.count {
                return Self(from: start, to: end, fraction: (elapsed - prior) / (times[leg] - prior),
                            duration: times[leg] - prior, moving: running, entry: entry, exit: end == 0.5 ? .through : .turn)
            }
            // The chord stops a partial length. Estimate only that length;
            // it must not produce another line hit or alter the score.
            let seconds = test.kind.iftCourtLength * 1.8 / stage.speedKmh + (end == 0.5 ? 1 : 0)
            let partial = Self(from: start, to: end, fraction: min(0.98, (elapsed - prior) / seconds),
                               duration: seconds, moving: running, entry: entry, exit: .through)
            guard progress.phase == .resting, index + 1 < test.segments.count else { return partial }
            let next = line(at: test.segments[index + 1].stage.courseOrigin)
            return Self(from: partial.position, to: next, fraction: progress.elapsedInPhase / segment.rest,
                        duration: segment.rest, entry: .ready, exit: .ready)
        }
    }

    /// Unfold the shuttle to A, B, C, B. The recorded call determines the
    /// actual restart, which cannot be inferred by dividing speed by distance.
    static func line(at step: Int) -> Double {
        [0, 0.5, 1, 0.5][step % 4]
    }

    static func origin(for stage: FieldTestIFTTable.Stage, after prior: FieldTestStage?,
                       next: FieldTestIFTTable.Line?) -> Int {
        switch stage.line {
        case .a: return 0
        case .c: return 2
        case .b:
            // From B, an A or C call fixes which direction the last
            // length must take. The chord can fall before the next line.
            if let next, next != .b {
                let last = 1 + stage.beeps.count
                let endpoint = last.isMultiple(of: 2) ? last : last + 1
                return line(at: endpoint) == (next == .a ? 0 : 1) ? 1 : 3
            }
            guard stage.speed != 10, let prior else { return 1 }
            let last = prior.courseOrigin + prior.lineTimes.count
            return (last.isMultiple(of: 2) ? last + 1 : last) % 4
        }
    }
}
