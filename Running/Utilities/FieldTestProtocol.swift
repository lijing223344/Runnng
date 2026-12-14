import Foundation

// MARK: - Field test protocols
//
// Three families of shuttle test, each reduced to one flat list of timed
// segments so the audio schedule, the live screen and the score read the same
// data and cannot disagree:
//   Yo-Yo      2 x 20 m shuttles with a fixed rest, a beep every 20 m
//   30-15 IFT  30 s run + 15 s walk, a beep every half court
//   SRBT       continuous shuttles, a fixed time allowance per turn

nonisolated enum FieldTestFamily: String, Codable, CaseIterable, Sendable {
    case yoyo, intermittentFitness, shuttleBeep
}

/// One test as one audio track runs it. A kind is a protocol: it fixes the
/// starting speed and the steps, and, where there is a choice of court or of
/// turn allowance, that too. The 30-15 at 10 km/h is its own kind because the
/// official recordings are separate tracks and it is a different sitting.
nonisolated enum FieldTestKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case yoyoIR1 = "yoyo_ir1", yoyoIR2 = "yoyo_ir2", yoyoIE1 = "yoyo_ie1", yoyoIE2 = "yoyo_ie2"
    case ift28m = "ift_28m", ift28m10 = "ift_28m_10", ift40m = "ift_40m", ift40m10 = "ift_40m_10"
    case srbt28m = "srbt_28m", srbt287m = "srbt_28_7m", srbt20m = "srbt_20m", srbt20mSlow = "srbt_20m_1_2s",
         srbt20mPlain = "srbt_20m_original", srbt16m = "srbt_16m", srbt30m = "srbt_30m"

    var id: String { rawValue }

    var family: FieldTestFamily {
        switch self {
        case .yoyoIR1, .yoyoIR2, .yoyoIE1, .yoyoIE2: return .yoyo
        case .ift28m, .ift28m10, .ift40m, .ift40m10: return .intermittentFitness
        case .srbt28m, .srbt287m, .srbt20m, .srbt20mSlow, .srbt20mPlain, .srbt16m, .srbt30m: return .shuttleBeep
        }
    }

    var nameKey: String { "field_test_name_" + rawValue }

    /// The 30-15's starting speed in km/h: the official recordings offer 8 and 10.
    var iftStartSpeed: Int { self == .ift28m10 || self == .ift40m10 ? 10 : 8 }

    /// The 30-15's court, in metres.
    var iftCourtLength: Double { self == .ift28m || self == .ift28m10 ? 28 : 40 }

    /// Buchheit, 30-15 IFT protocol, figure 1. Both end and middle zones
    /// shrink for the basketball court, regardless of the starting speed.
    var iftZoneMetres: Int { iftCourtLength == 28 ? 2 : 3 }

    /// The beep test's court, the time allowed a turn, and the least a level lasts —
    /// which decides how many shuttles a level holds. These are the seven reference
    /// recordings' own; each was read back from its recording, shuttle by shuttle.
    var beepTest: (length: Double, turnAllowance: Double, minStage: TimeInterval) {
        switch self {
        case .srbt28m: return (28, 0.7, 68)
        case .srbt287m: return (28.7, 0.7, 68)
        case .srbt20m: return (20, 0.7, 66)
        case .srbt20mSlow: return (20, 1.2, 67)
        case .srbt20mPlain: return (20, 0, 66)
        case .srbt16m: return (16, 0.7, 66)
        case .srbt30m: return (30, 0.7, 70)
        default: return (20, 0.7, 66)
        }
    }
}

nonisolated struct FieldTestStage: Hashable, Sendable {
    /// The number printed on the record sheet: "15" or "13.5" for a Yo-Yo speed
    /// level, the speed in km/h for the beep tests.
    var label: String
    var speedKmh: Double
    var shuttles: Int
    /// Distance covered once every shuttle of this stage is done.
    var cumulativeDistance: Double
    var startLine: FieldTestIFTTable.Line?
    var lineTimes: [TimeInterval] = []
    var courseOrigin = 0
}

nonisolated struct FieldTestSegment: Hashable, Sendable {
    var stage: FieldTestStage
    var stageIndex: Int
    var shuttleIndex: Int
    var startTime: TimeInterval
    var duration: TimeInterval
    var rest: TimeInterval
    /// Metres run in this segment.
    var distance: Double
    /// A Yo-Yo shuttle is two 20 m legs: the turn beep falls this far into it.
    var turnOffset: TimeInterval?
    /// Distance covered once this segment is done.
    var cumulativeDistance: Double

    var endTime: TimeInterval { startTime + duration }
    var nextStartTime: TimeInterval { endTime + rest }
}

nonisolated struct FieldTestCue: Hashable, Sendable {
    nonisolated enum Kind: Hashable, Sendable {
        case beep, levelStart, shuttleStart, stageEnd, finished
        case countdown(Int)
        case speech(Speech)

        nonisolated enum Speech: Hashable, Sendable {
            case intro, level(String), speed(Double), countIn(Int), finished
            /// The speed in a word or two, for a level whose first shuttle is too short for the phrase.
            case quickSpeed(Double)
            case line(FieldTestIFTTable.Line)
        }
    }
    /// Earliest moment the cue may play (negative = during the lead-in).
    var time: TimeInterval
    var kind: Kind
    /// Speech has to be over by this moment; nil for tones.
    var deadline: TimeInterval?

    static func tone(_ kind: Kind, at time: TimeInterval) -> FieldTestCue {
        FieldTestCue(time: time, kind: kind, deadline: nil)
    }

    static func speech(_ speech: Kind.Speech, from time: TimeInterval, until deadline: TimeInterval) -> FieldTestCue {
        FieldTestCue(time: time, kind: .speech(speech), deadline: deadline)
    }
}

nonisolated struct FieldTestScore: Hashable, Sendable, Codable {
    var completedSegments: Int
    var completedStages: Int
    var distance: Double
    /// Yo-Yo: "15.4", the level and shuttle as written on the sheet.
    var levelShuttle: String?
    /// 30-15 IFT (VIFT) and SRBT: speed of the last stage fully completed.
    var finalSpeedKmh: Double?
    var vo2maxEstimate: Double?

    static let empty = FieldTestScore(completedSegments: 0, completedStages: 0, distance: 0,
                                      levelShuttle: nil, finalSpeedKmh: nil, vo2maxEstimate: nil)

    var isValid: Bool { levelShuttle != nil || finalSpeedKmh != nil }
}

nonisolated struct FieldTestProgress: Hashable, Sendable {
    nonisolated enum Phase: Hashable, Sendable { case leadIn, running, resting, finished }

    var phase: Phase
    var segmentIndex: Int
    var stageIndex: Int
    var shuttleIndex: Int
    var elapsedInPhase: TimeInterval
    var remainingInPhase: TimeInterval
    var timeToNextCue: TimeInterval?
    var completedSegments: Int
    /// Distance covered so far, including the partly run segment.
    var coveredDistance: Double
    var score: FieldTestScore
}

nonisolated struct FieldTestProtocol: Hashable, Sendable {
    let kind: FieldTestKind
    let stages: [FieldTestStage]
    let segments: [FieldTestSegment]
    /// Sorted by time, including the lead-in cues at negative times.
    let cues: [FieldTestCue]
    let leadIn: TimeInterval

    /// Built once per kind; every list is small enough to keep in memory.
    static let registry: [FieldTestKind: FieldTestProtocol] =
        Dictionary(uniqueKeysWithValues: FieldTestKind.allCases.map { ($0, FieldTestProtocol(of: $0)) })

    static func of(_ kind: FieldTestKind) -> FieldTestProtocol {
        registry[kind] ?? FieldTestProtocol(of: .yoyoIR1)
    }

    var endTime: TimeInterval { segments.last?.endTime ?? 0 }
    var totalDistance: Double { segments.last?.cumulativeDistance ?? 0 }

    // MARK: Building

    /// All instructions and the spoken count-in fit before the unchanged start signal.
    static let leadInSeconds: TimeInterval = 10
    private static let introUntil: TimeInterval = -6.05
    private static let firstCallFrom: TimeInterval = -5.9
    private static let firstCallUntil: TimeInterval = -3.15

    private init(of kind: FieldTestKind) {
        let lead = Self.leadInSeconds
        let built: ([FieldTestStage], [FieldTestSegment], [FieldTestCue])
        switch kind.family {
        case .yoyo:
            built = Self.buildYoYo(table: Self.yoyoTable(kind), rest: Self.yoyoRest(kind), leadIn: lead)
        case .intermittentFitness:
            built = Self.buildIFT(courtLength: kind.iftCourtLength, startingAt: kind.iftStartSpeed, leadIn: lead)
        case .shuttleBeep:
            built = Self.buildSRBT(config: kind.beepTest, stageCount: 25, leadIn: lead)
        }
        self.kind = kind
        stages = built.0
        segments = built.1
        cues = built.2
        leadIn = lead
    }

    /// Speed levels, km/h and shuttles. Half levels advance by 0.25 km/h.
    private static func yoyoTable(_ kind: FieldTestKind) -> [(String, Double, Int)] {
        switch kind {
        case .yoyoIR1: return [("5", 10.0, 1), ("9", 12.0, 1), ("11", 13.0, 2), ("12", 13.5, 3), ("13", 14.0, 4),
                               ("14", 14.5, 8), ("15", 15.0, 8), ("16", 15.5, 8), ("17", 16.0, 8), ("18", 16.5, 8),
                               ("19", 17.0, 8), ("20", 17.5, 8), ("21", 18.0, 8), ("22", 18.5, 8), ("23", 19.0, 8)]
        case .yoyoIR2: return [("11", 13.0, 1), ("15", 15.0, 1), ("17", 16.0, 2), ("18", 16.5, 3), ("19", 17.0, 4),
                               ("20", 17.5, 8), ("21", 18.0, 8), ("22", 18.5, 8), ("23", 19.0, 8), ("24", 19.5, 8),
                               ("25", 20.0, 8), ("26", 20.5, 8)]
        // The endurance recordings run one level past the printed table.
        case .yoyoIE1: return [("1", 8.0, 2), ("3", 9.0, 2), ("5", 10.0, 2), ("6", 10.5, 8), ("6.5", 10.75, 8),
                               ("7", 11.0, 8), ("7.5", 11.25, 3), ("8", 11.5, 3), ("8.5", 11.75, 6), ("9", 12.0, 6),
                               ("9.5", 12.25, 6), ("10", 12.5, 6), ("10.5", 12.75, 6), ("11", 13.0, 6),
                               ("11.5", 13.25, 6), ("12", 13.5, 6), ("12.5", 13.75, 6), ("13", 14.0, 6),
                               ("13.5", 14.25, 6), ("14", 14.5, 6), ("14.5", 14.75, 6)]
        case .yoyoIE2: return [("8", 11.5, 2), ("10", 12.5, 2), ("12", 13.5, 2), ("13", 14.0, 8), ("13.5", 14.25, 8),
                               ("14", 14.5, 8), ("14.5", 14.75, 3), ("15", 15.0, 3), ("15.5", 15.25, 6),
                               ("16", 15.5, 6), ("16.5", 15.75, 6), ("17", 16.0, 6), ("17.5", 16.25, 6),
                               ("18", 16.5, 6), ("18.5", 16.75, 6), ("19", 17.0, 6), ("19.5", 17.25, 6),
                               ("20", 17.5, 6), ("20.5", 17.75, 6), ("21", 18.0, 6), ("21.5", 18.25, 6)]
        default: return []
        }
    }

    private static func yoyoRest(_ kind: FieldTestKind) -> TimeInterval {
        switch kind {
        case .yoyoIR1, .yoyoIR2: return 10
        default: return 5
        }
    }

    private static func buildYoYo(table: [(String, Double, Int)], rest: TimeInterval, leadIn: TimeInterval)
        -> ([FieldTestStage], [FieldTestSegment], [FieldTestCue]) {
        var stages: [FieldTestStage] = [], segments: [FieldTestSegment] = [], cues: [FieldTestCue] = []
        var t: TimeInterval = 0, distance: Double = 0
        addLeadIn(into: &cues, leadIn: leadIn)
        for (si, row) in table.enumerated() {
            let (label, speed, shuttles) = row
            distance += Double(shuttles) * 40
            let stage = FieldTestStage(label: label, speedKmh: speed, shuttles: shuttles, cumulativeDistance: distance)
            stages.append(stage)
            for k in 1...shuttles {
                let after = si == table.count - 1 && k == shuttles ? 0 : rest
                segments.append(FieldTestSegment(
                    stage: stage, stageIndex: si, shuttleIndex: k, startTime: t,
                    duration: 144 / speed, rest: after, distance: 40, turnOffset: 72 / speed,
                    cumulativeDistance: distance - Double(shuttles - k) * 40))
                cues.append(.tone(k == 1 ? .levelStart : .shuttleStart, at: t))
                cues.append(.tone(.beep, at: t + 72 / speed))
                cues.append(.tone(.stageEnd, at: t + 144 / speed))
                if k == 1 {
                    // The level is called during the rest before it starts; with a
                    // 5 s rest the call has to fit between the beep and the tone.
                    cues.append(.speech(.level(label), from: si == 0 ? Self.firstCallFrom : t - rest + 0.4,
                                        until: si == 0 ? Self.firstCallUntil : t - 1.5))
                }
                t += 144 / speed + after
            }
        }
        // A second after the last beep: on top of it, the closing tone would only blur it.
        addFinish(into: &cues, at: t + 1)
        return (stages, segments, sorted(cues))
    }

    /// The 30-15 as its official recordings time it: a start tone, the line beeps
    /// of `FieldTestIFTTable`, the end sound, then the walk to the next line.
    private static func buildIFT(courtLength: Double, startingAt start: Int, leadIn: TimeInterval)
        -> ([FieldTestStage], [FieldTestSegment], [FieldTestCue]) {
        var stages: [FieldTestStage] = [], segments: [FieldTestSegment] = [], cues: [FieldTestCue] = []
        var t: TimeInterval = 0, distance: Double = 0
        addLeadIn(into: &cues, leadIn: leadIn)
        let official = FieldTestIFTTable.stages(courtLength: courtLength, startingAt: FieldTestIFTTable.startSpeed(start))
        for (n, stage) in official.enumerated() {
            let speed = stage.speed
            let runDistance = speed / 3.6 * 30
            let isLast = n == official.count - 1
            let next = isLast ? nil : official[n + 1]
            distance += runDistance
            let entry = FieldTestStage(label: speedLabel(speed), speedKmh: speed, shuttles: 1, cumulativeDistance: distance,
                                       startLine: stage.line, lineTimes: stage.beeps,
                                       courseOrigin: FieldTestCourse.origin(for: stage, after: stages.last, next: next?.line))
            stages.append(entry)
            segments.append(FieldTestSegment(
                stage: entry, stageIndex: n, shuttleIndex: 1, startTime: t,
                duration: stage.end, rest: isLast ? 0 : stage.cycle - stage.end,
                distance: runDistance, turnOffset: nil, cumulativeDistance: distance))
            // The start tone opens the run; every line gets its beep; the end sound closes it.
            cues.append(.tone(n == 0 ? .levelStart : .beep, at: t))
            for beep in stage.beeps { cues.append(.tone(.beep, at: t + beep)) }
            cues.append(.tone(.stageEnd, at: t + stage.end))
            // The first speed is called after the intro so the two never overlap.
            if n == 0 { cues.append(.speech(.speed(speed), from: Self.firstCallFrom, until: Self.firstCallUntil)) }
            // The next speed is called once the end sound is over, while the athletes
            // walk on to the line they start from, and is done before the next start.
            if let next {
                cues.append(.speech(.line(next.line), from: t + stage.end + 1.1, until: t + stage.end + 4.8))
                cues.append(.speech(.speed(next.speed), from: t + stage.end + 5.2, until: t + stage.cycle - 1.5))
            }
            // A stage lasts as long as its recording does: the walk is the rest of it.
            t += isLast ? stage.end : stage.cycle
        }
        addFinish(into: &cues, at: t + 1)
        return (stages, segments, sorted(cues))
    }

    private static func buildSRBT(config: (length: Double, turnAllowance: Double, minStage: TimeInterval), stageCount: Int, leadIn: TimeInterval)
        -> ([FieldTestStage], [FieldTestSegment], [FieldTestCue]) {
        var stages: [FieldTestStage] = [], segments: [FieldTestSegment] = [], cues: [FieldTestCue] = []
        var t: TimeInterval = 0, distance: Double = 0
        addLeadIn(into: &cues, leadIn: leadIn)
        for si in 0..<stageCount {
            let speed = 10 + 0.5 * Double(si)
            let shuttleTime = config.length / (speed / 3.6) + config.turnAllowance
            // Whole shuttles only: the stage holds every shuttle that ends inside
            // the minimum stage time, as in the reference generator.
            var count = 0
            while Double(count + 1) * shuttleTime < config.minStage - 0.001 { count += 1 }
            distance += Double(count) * config.length
            let stage = FieldTestStage(label: speedLabel(speed), speedKmh: speed, shuttles: count, cumulativeDistance: distance)
            stages.append(stage)
            for j in 1...count {
                segments.append(FieldTestSegment(
                    stage: stage, stageIndex: si, shuttleIndex: j, startTime: t + Double(j - 1) * shuttleTime,
                    duration: shuttleTime, rest: 0, distance: config.length, turnOffset: nil,
                    cumulativeDistance: distance - Double(count - j) * config.length))
                cues.append(.tone(j == count ? .levelStart : .beep, at: t + Double(j) * shuttleTime))
            }
            // The level tone and the first speed call open the test; afterwards the
            // new speed is called after a moment of silence, and is done before the
            // level's first shuttle ends. Where that shuttle is too short for the
            // phrase — 16 m at 20 km/h is under 3 s — the speed is said shortly.
            if si == 0 { cues.append(.tone(.levelStart, at: 0)) }
            let call: FieldTestCue.Kind.Speech = shuttleTime < 3.9 ? .quickSpeed(speed) : .speed(speed)
            cues.append(.speech(si == 0 ? .speed(speed) : call, from: si == 0 ? Self.firstCallFrom : t + 0.85,
                                until: si == 0 ? Self.firstCallUntil : t + shuttleTime - 0.2))
            t += Double(count) * shuttleTime
        }
        // The final level horn is doubled on the SRBT tracks.
        addFinish(into: &cues, at: t + 0.715)
        return (stages, segments, sorted(cues))
    }

    private static func addLeadIn(into cues: inout [FieldTestCue], leadIn: TimeInterval) {
        cues.append(.speech(.intro, from: -leadIn + 0.32, until: introUntil))
        for number in [3, 2, 1] {
            let start = -Double(number)
            cues.append(.speech(.countIn(number), from: start, until: start + 0.82))
        }
    }

    private static func addFinish(into cues: inout [FieldTestCue], at time: TimeInterval) {
        cues.append(.tone(.finished, at: time))
        cues.append(.speech(.finished, from: time + 0.85, until: time + 4))
    }

    private static func sorted(_ cues: [FieldTestCue]) -> [FieldTestCue] {
        cues.enumerated().sorted { lhs, rhs in
            lhs.element.time != rhs.element.time ? lhs.element.time < rhs.element.time : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// "10" and "10.5", the way speeds are printed on the beep test sheets.
    private static func speedLabel(_ speed: Double) -> String {
        speed.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(speed)) : String(speed)
    }

    // MARK: Use

    /// What the athlete has done by `time`, measured from the first start cue.
    func progress(at time: TimeInterval) -> FieldTestProgress {
        let done = completedSegments(at: time)
        let score = score(completedSegments: done)
        guard let first = segments.first, let last = segments.last, !segments.isEmpty else {
            return FieldTestProgress(phase: .finished, segmentIndex: 0, stageIndex: 0, shuttleIndex: 0,
                                     elapsedInPhase: 0, remainingInPhase: 0, timeToNextCue: nil,
                                     completedSegments: done, coveredDistance: 0, score: score)
        }
        if time < 0 {
            return FieldTestProgress(phase: .leadIn, segmentIndex: 0, stageIndex: first.stageIndex,
                                     shuttleIndex: first.shuttleIndex, elapsedInPhase: leadIn + time,
                                     remainingInPhase: -time, timeToNextCue: timeToNextCue(after: time),
                                     completedSegments: done, coveredDistance: 0, score: score)
        }
        if time >= last.endTime {
            return FieldTestProgress(phase: .finished, segmentIndex: segments.count - 1, stageIndex: last.stageIndex,
                                     shuttleIndex: last.shuttleIndex, elapsedInPhase: time - last.endTime,
                                     remainingInPhase: 0, timeToNextCue: nil, completedSegments: done,
                                     coveredDistance: totalDistance, score: score)
        }
        let index = segmentIndex(at: time)
        let segment = segments[index]
        if time < segment.endTime {
            let elapsed = time - segment.startTime
            return FieldTestProgress(phase: .running, segmentIndex: index, stageIndex: segment.stageIndex,
                                     shuttleIndex: segment.shuttleIndex, elapsedInPhase: elapsed,
                                     remainingInPhase: segment.endTime - time, timeToNextCue: timeToNextCue(after: time),
                                     completedSegments: done,
                                     coveredDistance: segment.cumulativeDistance - segment.distance + elapsed / segment.duration * segment.distance,
                                     score: score)
        }
        return FieldTestProgress(phase: .resting, segmentIndex: index, stageIndex: segment.stageIndex,
                                 shuttleIndex: segment.shuttleIndex, elapsedInPhase: time - segment.endTime,
                                 remainingInPhase: segment.nextStartTime - time, timeToNextCue: timeToNextCue(after: time),
                                 completedSegments: done, coveredDistance: segment.cumulativeDistance, score: score)
    }

    /// Segments whose closing beep has sounded; a rest counts the shuttle just run.
    func completedSegments(at time: TimeInterval) -> Int {
        guard time >= 0, let last = segments.last else { return 0 }
        guard time < last.endTime else { return segments.count }
        let index = segmentIndex(at: time)
        return index + (time >= segments[index].endTime ? 1 : 0)
    }

    func score(completedSegments done: Int) -> FieldTestScore {
        let done = max(0, min(done, segments.count))
        guard done > 0 else { return .empty }
        let last = segments[done - 1]
        let completedStages = last.shuttleIndex == last.stage.shuttles ? last.stageIndex + 1 : last.stageIndex
        switch kind.family {
        case .yoyo:
            return FieldTestScore(completedSegments: done, completedStages: completedStages, distance: last.cumulativeDistance,
                                  levelShuttle: "\(last.stage.label).\(last.shuttleIndex)", finalSpeedKmh: nil,
                                  vo2maxEstimate: vo2maxEstimate(forDistance: last.cumulativeDistance))
        case .intermittentFitness, .shuttleBeep:
            // Both are scored by the last stage the athlete got through, not by
            // the one they stopped in.
            return FieldTestScore(completedSegments: done, completedStages: completedStages, distance: last.cumulativeDistance,
                                  levelShuttle: nil, finalSpeedKmh: completedStages > 0 ? stages[completedStages - 1].speedKmh : nil,
                                  vo2maxEstimate: nil)
        }
    }

    /// Bangsbo et al. (2008), as published on theyoyotest.com; nil where no official formula exists.
    func vo2maxEstimate(forDistance distance: Double) -> Double? {
        switch kind {
        case .yoyoIR1: return 0.0084 * distance + 36.4
        case .yoyoIR2: return 0.0136 * distance + 45.3
        default: return nil
        }
    }

    private func segmentIndex(at time: TimeInterval) -> Int {
        var low = 0, high = segments.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if segments[mid].startTime <= time { low = mid } else { high = mid - 1 }
        }
        return low
    }

    private func timeToNextCue(after time: TimeInterval) -> TimeInterval? {
        cues.first {
            guard $0.time > time + 1e-9 else { return false }
            if case .speech = $0.kind { return false }
            return true
        }.map { $0.time - time }
    }
}
