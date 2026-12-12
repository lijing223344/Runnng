import XCTest
@testable import Running

final class FieldTestProtocolTests: XCTestCase {
    private func expect(_ value: Double, _ expected: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(value, expected, accuracy: 1e-6, file: file, line: line)
    }

    private func tones(_ test: FieldTestProtocol) -> [FieldTestCue] {
        test.cues.filter { cue in
            if case .speech = cue.kind { return false }
            return true
        }
    }

    private func levelCalls(_ test: FieldTestProtocol) -> [(label: String, start: TimeInterval, deadline: TimeInterval)] {
        test.cues.compactMap { cue in
            if case .speech(.level(let label)) = cue.kind {
                return (label, cue.time, cue.deadline ?? 0)
            }
            return nil
        }
    }

    // MARK: Yo-Yo level tables (theyoyotest.com)

    func testRecoveryLevel1MatchesTheOfficialTable() {
        let yoyo = FieldTestProtocol.of(.yoyoIR1)
        XCTAssertEqual(yoyo.stages.map(\.label), ["5", "9", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21", "22", "23"])
        XCTAssertEqual(yoyo.stages.map(\.speedKmh), [10, 12, 13, 13.5, 14, 14.5, 15, 15.5, 16, 16.5, 17, 17.5, 18, 18.5, 19])
        XCTAssertEqual(yoyo.stages.map(\.shuttles), [1, 1, 2, 3, 4, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8])
        XCTAssertEqual(yoyo.segments.count, 91)
        XCTAssertEqual(yoyo.totalDistance, 3640)
    }

    func testRecoveryLevel2MatchesTheOfficialTable() {
        let yoyo = FieldTestProtocol.of(.yoyoIR2)
        XCTAssertEqual(yoyo.stages.map(\.label), ["11", "15", "17", "18", "19", "20", "21", "22", "23", "24", "25", "26"])
        XCTAssertEqual(yoyo.stages.map(\.speedKmh), [13, 15, 16, 16.5, 17, 17.5, 18, 18.5, 19, 19.5, 20, 20.5])
        XCTAssertEqual(yoyo.stages.map(\.shuttles), [1, 1, 2, 3, 4, 8, 8, 8, 8, 8, 8, 8])
        XCTAssertEqual(yoyo.segments.count, 67)
        XCTAssertEqual(yoyo.totalDistance, 2680)
    }

    func testEnduranceLevelsMatchAndRunOneLevelFurtherThanThePrintedTable() {
        let level1 = FieldTestProtocol.of(.yoyoIE1)
        XCTAssertEqual(level1.stages.first?.label, "1")
        expect(level1.stages.first?.speedKmh ?? 0, 8)
        XCTAssertEqual(level1.stages.map(\.shuttles), [2, 2, 2, 8, 8, 8, 3, 3, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6])
        XCTAssertEqual(level1.score(completedSegments: 108).levelShuttle, "14.6")
        XCTAssertEqual(level1.score(completedSegments: 108).distance, 4320)
        XCTAssertEqual(level1.totalDistance, 4560)

        let level2 = FieldTestProtocol.of(.yoyoIE2)
        XCTAssertEqual(level2.stages.first?.label, "8")
        XCTAssertEqual(level2.stages.map(\.speedKmh).prefix(3), [11.5, 12.5, 13.5])
        // Twenty stages of the printed table: speed level 21, sixth shuttle.
        XCTAssertEqual(level2.score(completedSegments: 108).levelShuttle, "21.6")
        XCTAssertEqual(level2.score(completedSegments: 108).distance, 4320)
        XCTAssertEqual(level2.stages.last?.label, "21.5")
        XCTAssertEqual(level2.totalDistance, 4560)
    }

    // MARK: Yo-Yo timing

    func testYoYoShuttlesAreBeepedEveryTwentyMetresWithTheOfficialRest() {
        let recovery = FieldTestProtocol.of(.yoyoIR1)
        expect(recovery.segments[0].duration, 14.4)
        expect(recovery.segments[0].turnOffset ?? 0, 7.2)
        expect(recovery.segments[0].rest, 10)
        expect(recovery.segments[1].startTime, 24.4)
        expect(recovery.segments[2].startTime, 46.4)
        expect(recovery.segments[2].turnOffset ?? 0, 72.0 / 13.0)
        XCTAssertEqual(recovery.segments.last?.rest, 0)

        let endurance = FieldTestProtocol.of(.yoyoIE2)
        expect(endurance.segments[0].duration, 144.0 / 11.5)
        expect(endurance.segments[0].rest, 5)
        expect(endurance.segments[1].startTime, 144.0 / 11.5 + 5)
    }

    func testYoYoTonesMarkTheStartTheTurnTheEndAndEachNewLevel() {
        let yoyo = FieldTestProtocol.of(.yoyoIR1)
        for kind in [FieldTestKind.yoyoIR1, .yoyoIR2, .yoyoIE1, .yoyoIE2] {
            let test = FieldTestProtocol.of(kind)
            let audible = tones(test).filter { $0.time >= 0 && $0.kind != .finished }
            XCTAssertEqual(audible.count, test.segments.count * 3)
            for (index, cue) in audible.enumerated() {
                let pattern: [FieldTestTone] = [.levelStart, .beep, .stageEnd]
                XCTAssertEqual(FieldTestTone.tone(for: cue), pattern[index % 3])
            }
        }
        XCTAssertEqual(FieldTestTone.levelStart.notes(for: .yoyo).map { $0.frequency }, [400, 460])
        XCTAssertEqual(FieldTestTone.beep.notes(for: .yoyo).map { $0.frequency }, [350])
        XCTAssertEqual(FieldTestTone.stageEnd.notes(for: .yoyo).map { $0.frequency }, [460, 400])
        let tones = tones(yoyo).filter { $0.time >= 0 }
        XCTAssertEqual(tones[0].kind, .levelStart)
        expect(tones[0].time, 0)
        XCTAssertEqual(tones[1].kind, .beep)
        expect(tones[1].time, 7.2)
        expect(tones[2].time, 14.4)
        XCTAssertEqual(tones[3].kind, .levelStart)
        expect(tones[3].time, 24.4)
        XCTAssertEqual(tones.filter { $0.kind == .levelStart }.count, 15)
    }

    func testEveryYoYoLevelIsCalledBeforeItsFirstTone() {
        for kind in [FieldTestKind.yoyoIR1, .yoyoIR2, .yoyoIE1, .yoyoIE2] {
            let yoyo = FieldTestProtocol.of(kind)
            let calls = levelCalls(yoyo)
            XCTAssertEqual(calls.map(\.label), yoyo.stages.map(\.label))
            for (index, call) in calls.enumerated() {
                let firstTone = yoyo.segments.first { $0.stageIndex == index }?.startTime ?? 0
                XCTAssertLessThan(call.deadline, firstTone, "\(kind) level \(call.label)")
                XCTAssertGreaterThan(call.deadline - call.start, 1.5, "\(kind) level \(call.label)")
            }
        }
    }

    func testYoYoScoreIsTheLastShuttleFinished() {
        let yoyo = FieldTestProtocol.of(.yoyoIR1)
        // 15.1 is the 20th shuttle: 1 + 1 + 2 + 3 + 4 + 8 come before it.
        let score = yoyo.score(completedSegments: 20)
        XCTAssertEqual(score.levelShuttle, "15.1")
        XCTAssertEqual(score.distance, 800)
        XCTAssertEqual(score.completedStages, 6)
        expect(score.vo2maxEstimate ?? 0, 0.0084 * 800 + 36.4)

        XCTAssertEqual(yoyo.score(completedSegments: 91).levelShuttle, "23.8")
        XCTAssertEqual(yoyo.score(completedSegments: 91).distance, 3640)
        XCTAssertFalse(yoyo.score(completedSegments: 0).isValid)
        XCTAssertNil(FieldTestProtocol.of(.yoyoIE1).score(completedSegments: 10).vo2maxEstimate)
        expect(FieldTestProtocol.of(.yoyoIR2).score(completedSegments: 67).vo2maxEstimate ?? 0, 0.0136 * 2680 + 45.3)
    }

    // MARK: 30-15 Intermittent Fitness Test

    /// The 30-15 as its official recordings time it: the line beeps of the
    /// recording — not the half-court time — the end sound just past 30 s, and
    /// the next stage 45 s after the last, to the last speed on each court.
    func testIntermittentFitnessTestFollowsTheOfficialRecordings() {
        let cases: [(FieldTestKind, Double)] = [(.ift28m, 28), (.ift40m, 40)]
        for (kind, court) in cases {
            let test = FieldTestProtocol.of(kind)
            let official = FieldTestIFTTable.stages(courtLength: court, startingAt: 8)
            expect(test.segments[0].stage.speedKmh, 8)
            expect(test.segments[0].duration, official[0].end)
            expect(test.segments[0].rest, official[0].cycle - official[0].end)
            expect(test.segments[11].stage.speedKmh, 13.5)
            expect(test.segments[1].startTime, official[0].cycle)
            XCTAssertEqual(test.stages.count, official.count, "\(kind)")
            XCTAssertEqual(test.stages.count, court == 28 ? 35 : 34, "\(kind)")
            XCTAssertEqual(test.stages.last?.speedKmh ?? 0, court == 28 ? 25 : 24.5, "\(kind)")

            let firstStageTones = test.cues
                .filter { FieldTestTone.tone(for: $0) != nil && $0.time >= 0 && $0.time <= official[0].end }
                .sorted { $0.time < $1.time }
            XCTAssertEqual(firstStageTones.map(\.time), [0] + official[0].beeps + [official[0].end], "\(kind)")

            // Every stage of the recording, in its place: the start tone, its line
            // beeps, its end sound, 45 s after the one before.
            for (index, stage) in official.enumerated() {
                let start = official.prefix(index).reduce(0) { $0 + $1.cycle }
                let tones = test.cues.filter { FieldTestTone.tone(for: $0) != nil && $0.time >= start && $0.time <= start + stage.end }
                    .sorted { $0.time < $1.time }
                XCTAssertEqual(tones.map(\.time), [start] + stage.beeps.map { $0 + start } + [stage.end + start], "\(kind) stage \(index + 1)")
                XCTAssertEqual(tones.first?.kind, index == 0 ? .levelStart : .beep, "\(kind)")
                XCTAssertEqual(tones.last?.kind, .stageEnd, "\(kind)")
            }
        }
    }

    func testViftIsTheLastStageCompletedNotTheOneStoppedIn() {
        let test = FieldTestProtocol.of(.ift28m)
        // Stopped inside the 13th stage: 12 stages done, 8 … 13.5 km/h.
        let score = test.score(completedSegments: 12)
        expect(score.finalSpeedKmh ?? 0, 13.5)
        XCTAssertEqual(score.completedStages, 12)
        XCTAssertEqual(score.distance, 1075, accuracy: 1e-6)
        XCTAssertNil(score.levelShuttle)
        XCTAssertFalse(test.score(completedSegments: 0).isValid)
    }

    // MARK: Shuttle run beep test

    func testShuttleBeepTestStagesMatchTheReferenceRecordings() {
        let test = FieldTestProtocol.of(.srbt28m)
        XCTAssertEqual(test.stages.map(\.shuttles), [6, 6, 6, 7, 7, 7, 8, 8, 8, 8, 9, 9, 9, 9, 10, 10, 10, 11, 11, 11, 11, 12, 12, 12, 12])
        XCTAssertEqual(test.stages.first?.label, "10")
        XCTAssertEqual(test.stages[9].label, "14.5")
        XCTAssertEqual(test.stages.last?.label, "22")
        expect(test.segments[0].duration, 28 / (10 / 3.6) + 0.7)
        XCTAssertEqual(test.segments.count, 229)
        XCTAssertEqual(test.totalDistance, 6412)

        // A level tone opens the test and closes every stage.
        let levelTones = test.cues.filter { $0.kind == .levelStart }.map(\.time)
        XCTAssertEqual(levelTones.count, 26)
        expect(levelTones[0], 0)
        expect(levelTones[1], 6 * (28 / (10 / 3.6) + 0.7))
    }

    func testShuttleBeepVariantsFollowTheGeneratorRule() {
        // 20 m at 10 km/h with 0.7 s a turn is 7.9 s a shuttle, so eight fit under 66 s.
        expect(FieldTestProtocol.of(.srbt20m).segments[0].duration, 7.9)
        XCTAssertEqual(FieldTestProtocol.of(.srbt20m).stages.first?.shuttles, 8)
        XCTAssertEqual(FieldTestProtocol.of(.srbt20m).stages.map(\.shuttles),
                       [8, 8, 9, 9, 9, 10, 10, 10, 11, 11, 11, 12, 12, 13, 13, 13, 14, 14, 14, 15, 15, 15, 15, 16, 16])
        XCTAssertEqual(FieldTestProtocol.of(.srbt287m).stages.first?.shuttles, 6)
        XCTAssertEqual(FieldTestProtocol.of(.srbt287m).segments[0].distance, 28.7)
    }

    func testShuttleBeepScoreIsTheLastStagePassed() {
        let test = FieldTestProtocol.of(.srbt28m)
        // One shuttle into the second stage: the athlete is credited with 10 km/h.
        let score = test.score(completedSegments: 7)
        expect(score.finalSpeedKmh ?? 0, 10)
        XCTAssertEqual(score.completedStages, 1)
        XCTAssertEqual(score.distance, 196)
        expect(test.score(completedSegments: 229).finalSpeedKmh ?? 0, 22)
    }

    // MARK: Live progress

    func testProgressCountsAFinishedShuttleDuringItsRest() {
        let yoyo = FieldTestProtocol.of(.yoyoIR1)
        // Third shuttle overall: the first of the two at 13 km/h, level 11.
        let third = yoyo.segments[2]
        XCTAssertEqual(third.stage.label, "11")
        XCTAssertEqual(third.shuttleIndex, 1)

        let running = yoyo.progress(at: third.startTime + 2)
        XCTAssertEqual(running.phase, .running)
        XCTAssertEqual(running.shuttleIndex, 1)
        XCTAssertEqual(running.completedSegments, 2)
        XCTAssertEqual(running.score.distance, 80)
        expect(running.coveredDistance, 80 + 2 / third.duration * 40)
        expect(running.remainingInPhase, third.duration - 2)
        expect(running.timeToNextCue ?? 0, (third.turnOffset ?? 0) - 2)

        let resting = yoyo.progress(at: third.endTime + 3)
        XCTAssertEqual(resting.phase, .resting)
        XCTAssertEqual(resting.completedSegments, 3)
        XCTAssertEqual(resting.score.levelShuttle, "11.1")
        XCTAssertEqual(resting.score.distance, 120)
        expect(resting.remainingInPhase, 7)
        XCTAssertEqual(resting.coveredDistance, 120)

        XCTAssertEqual(yoyo.progress(at: -2).phase, .leadIn)
        expect(yoyo.progress(at: -2).remainingInPhase, 2)
        let finished = yoyo.progress(at: yoyo.endTime)
        XCTAssertEqual(finished.phase, .finished)
        XCTAssertEqual(finished.score.levelShuttle, "23.8")
    }

    /// All instructions precede the three spoken seconds and the original start tone.
    func testLeadInNamesTheTestAndCallsTheFirstSpeedWithoutCoveringATone() {
        for kind in FieldTestKind.allCases {
            let test = FieldTestProtocol.of(kind)
            XCTAssertEqual(tones(test).filter { $0.time < 0 }.count, 0, "\(kind)")
            let calls = test.cues.filter { $0.time < 0 }.sorted { $0.time < $1.time }
            XCTAssertEqual(calls.count, 5, "\(kind)")
            guard calls.count == 5, let nameEnd = calls[0].deadline, let callEnd = calls[1].deadline else { return XCTFail("\(kind)") }
            XCTAssertEqual(calls[0].kind, .speech(.intro), "\(kind)")
            XCTAssertLessThanOrEqual(nameEnd, calls[1].time, "\(kind): the first call waits for the name")
            XCTAssertGreaterThanOrEqual(calls[0].time, -test.leadIn, "\(kind)")
            XCTAssertLessThan(callEnd, -3)
            let count = Array(calls.suffix(3))
            XCTAssertEqual(count.map(\.kind), [3, 2, 1].map { .speech(.countIn($0)) })
            let planned = FieldTestSchedule.plan(count, from: -10) { _ in 0.4 }
            XCTAssertEqual(planned.map(\.start), [-3, -2, -1])
            XCTAssertEqual(FieldTestSchedule.plan(count, from: -1.9) { _ in 0.3 }.map(\.start), [-1])
            XCTAssertTrue(FieldTestSchedule.plan(count, from: -10) { _ in 0.96 }.isEmpty)
            XCTAssertEqual(tones(test).first?.time, 0)
            switch kind.family {
            case .yoyo:
                guard case .speech(.level(let label)) = calls[1].kind else { return XCTFail("\(kind)") }
                XCTAssertEqual(label, test.stages[0].label, "\(kind)")
            case .intermittentFitness, .shuttleBeep:
                guard case .speech(.speed(let speed)) = calls[1].kind else { return XCTFail("\(kind)") }
                XCTAssertEqual(speed, test.stages[0].speedKmh, "\(kind)")
            }
        }
    }

    // MARK: Every protocol

    func testEveryKindBuildsAConsistentProtocol() {
        XCTAssertEqual(FieldTestKind.allCases.count, FieldTestProtocol.registry.count)
        for kind in FieldTestKind.allCases {
            let test = FieldTestProtocol.of(kind)
            XCTAssertEqual(test.kind, kind)
            XCTAssertEqual(test.stages.count, test.segments.filter { $0.shuttleIndex == 1 }.count, "\(kind)")
            XCTAssertEqual(test.totalDistance, test.stages.last?.cumulativeDistance ?? 0, "\(kind)")
            XCTAssertTrue(zip(test.cues, test.cues.dropFirst()).allSatisfy { $0.time <= $1.time }, "\(kind)")

            var covered: Double = 0
            for (index, segment) in test.segments.enumerated() {
                if index > 0 { expect(segment.startTime, test.segments[index - 1].nextStartTime) }
                covered += segment.distance
                XCTAssertEqual(segment.cumulativeDistance, covered, accuracy: 1e-9, "\(kind) shuttle \(index)")
                XCTAssertEqual(segment.stageIndex, test.stages.firstIndex { $0.label == segment.stage.label }, "\(kind)")
            }
        }
    }
}
