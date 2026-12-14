import XCTest
@testable import Running

final class FieldTestFinishBoardTests: XCTestCase {
    private let a = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    private let b = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!

    private var ir1: FieldTestProtocol { .of(.yoyoIR1) }
    private var srbt: FieldTestProtocol { .of(.srbt28m) }
    private var ift: FieldTestProtocol { .of(.ift28m) }

    // IR1: 10.0 km/h for 14.4 s, 10 s rest, 12.0 for 12 s, 10 s rest, 13.0 (11.08 s a run)...
    // runs end at 14.4, 36.4, 57.48, 78.55, 99.22; run 5 turns at 93.89.

    // MARK: Yo-Yo

    func testAYoYoTapAfterTheFinishBeepIsAWarningForThatRun() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a, b])

        XCTAssertEqual(board.miss(a, at: 79.0), .marked(total: 1, consecutive: 1))
        XCTAssertEqual(board.running, [a, b])
    }

    func testAYoYoAthleteGoesOutOnTheSecondInfractionWithTheLastCleanRun() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a, b])

        board.miss(a, at: 79.0)
        // Run 5's turn beep has sounded and they were not on the line.
        let outcome = board.miss(a, at: 95.0)

        guard case .finished(let finish) = outcome else { return XCTFail("expected the athlete to be out") }
        XCTAssertEqual(finish.athleteID, a)
        XCTAssertFalse(finish.withdrew)
        // Run 4 — level 11, the second 13.0 km/h shuttle — was failed, so 11.1 is as far as they got.
        XCTAssertEqual(finish.score.levelShuttle, "11.1")
        XCTAssertEqual(finish.score.distance, 120, accuracy: 1e-9)
        XCTAssertEqual(finish.score.completedStages, 2)
        XCTAssertEqual(board.running, [b])
    }

    func testASecondTapForTheSameLineEndsThemWithoutCountingItTwice() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a, b])

        board.miss(a, at: 79.0)
        // They missed the line and stayed standing there: that is the end of their test.
        let outcome = board.miss(a, at: 85.0)

        guard case .finished(let finish) = outcome else { return XCTFail("expected the athlete to be done") }
        XCTAssertTrue(finish.withdrew)
        XCTAssertEqual(finish.score.levelShuttle, "11.1")
        XCTAssertEqual(board.running, [b])
        XCTAssertEqual(board.results(date: Date()).count, 1)
    }

    func testASecondTapBeforeAnyCleanRunKeepsThemInTheTest() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a])

        board.miss(a, at: 16.0)

        XCTAssertEqual(board.miss(a, at: 17.0), .ignored, "nothing to score yet")
        XCTAssertEqual(board.running, [a])
        XCTAssertEqual(board.misses(of: a)?.total, 1)
    }

    func testALateTapStillBelongsToTheLineThatWasMissed() throws {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a])
        // 15 km/h: a run is 9.6 s, so the next turn beep is 14.8 s after this
        // run ends. Several athletes fell short together; this is the last tap.
        let index = try XCTUnwrap(ir1.segments.firstIndex { $0.stage.speedKmh == 15 })
        let end = ir1.segments[index].endTime

        XCTAssertEqual(board.miss(a, at: end + 8.5), .marked(total: 1, consecutive: 1))
        guard case .finished(let finish) = board.miss(a, at: end + 9.5) else { return XCTFail("expected the athlete to be done") }

        // Had the tap gone to the next run's turn, this run would have counted as clean.
        XCTAssertEqual(finish.score.levelShuttle, ir1.score(completedSegments: index).levelShuttle)
        XCTAssertNotEqual(finish.score.levelShuttle, ir1.score(completedSegments: index + 1).levelShuttle)
    }

    func testAYoYoWarningDoesNotCostARunTheAthleteCompletesAfterIt() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a, b])

        board.miss(a, at: 79.0)
        let finish = board.withdraw(a, at: 100.0)

        XCTAssertEqual(finish?.score.levelShuttle, "12.1")
        XCTAssertEqual(finish?.withdrew, true)
    }

    func testAYoYoTapDuringTheRestBelongsToTheRunJustRun() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a])

        board.miss(a, at: 16.0)

        // Run 2 has not been run, so if the tap had landed on it run 1 would
        // still be a score. It is not: the tap went to run 1.
        XCTAssertNil(board.withdraw(a, at: 20.0))
        XCTAssertEqual(board.misses(of: a)?.total, 1)
    }

    // MARK: Shuttle beep

    // 28 m: level 1 is 6 shuttles of 10.78 s, ending at 10.78 ... 64.68;
    // level 2 is 6 of 10.30 s, level 3 starts at 126.48 with 9.86 s shuttles.

    func testAShuttleBeepAthleteGoesOutOnTheThirdMissInARow() {
        var board = FieldTestFinishBoard(test: srbt, athleteIDs: [a, b])

        XCTAssertEqual(board.miss(a, at: 22.5), .marked(total: 1, consecutive: 1))
        // A shuttle made in between starts the count over.
        XCTAssertEqual(board.miss(a, at: 44.0), .marked(total: 2, consecutive: 1))
        XCTAssertEqual(board.miss(a, at: 54.8), .marked(total: 3, consecutive: 2))

        // Out inside level 1 with no clean shuttle to their name: no score.
        guard case .finished(let finish) = board.miss(a, at: 65.5) else { return XCTFail("expected the athlete to be out") }
        XCTAssertFalse(finish.score.isValid)
        XCTAssertEqual(board.running, [b])
    }

    func testAShuttleBeepScoreIsTheSpeedOfTheLastCleanLevelAndEveryShuttleRun() {
        var board = FieldTestFinishBoard(test: srbt, athleteIDs: [a, b])

        // Shuttles 13, 14 and 15 — all of level 3 — are missed in a row.
        board.miss(a, at: 137.0)
        board.miss(a, at: 146.9)
        guard case .finished(let finish) = board.miss(a, at: 156.8) else { return XCTFail("expected the athlete to be out") }

        XCTAssertEqual(finish.score.finalSpeedKmh ?? 0, 10.5, accuracy: 1e-9)
        XCTAssertEqual(finish.score.completedStages, 2)
        XCTAssertEqual(finish.score.completedSegments, 15)
        XCTAssertEqual(finish.score.distance, 336, accuracy: 1e-9)
        XCTAssertTrue(finish.score.isValid)
    }

    func testAnEarlyTapStillCountsForTheBeepItAnticipates() {
        var board = FieldTestFinishBoard(test: srbt, athleteIDs: [a])

        // Before the first shuttle's beep, when it is clear they will not make it.
        board.miss(a, at: 8.5)

        XCTAssertEqual(board.misses(of: a)?.total, 1)
    }

    func testATapWellBeforeTheBeepIsIgnored() {
        var board = FieldTestFinishBoard(test: srbt, athleteIDs: [a])

        XCTAssertEqual(board.miss(a, at: 7.5), .ignored, "no line has been missed yet")
        XCTAssertNil(board.misses(of: a))
    }

    func testAnEarlyTapForTheLineToComeDoesNotCostTheRunBefore() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a])

        // Two seconds before run 2's turn beep the athlete has stopped. The tap
        // is for that turn; run 1, which they completed, stays theirs.
        XCTAssertEqual(board.miss(a, at: 28.4), .marked(total: 1, consecutive: 1))
        XCTAssertEqual(board.standing(of: a, at: 28.4).levelShuttle, "5.1")

        // They do not make the turn, and the coach taps again once it has sounded.
        guard case .finished(let finish) = board.miss(a, at: 31.0) else { return XCTFail("expected the athlete to be done") }
        XCTAssertEqual(finish.score.levelShuttle, "5.1")
        XCTAssertTrue(finish.withdrew)
    }

    func testALateTapForAGroupStillGoesToTheLineJustBeeped() throws {
        // 14 km/h: 5.14 s a leg, so the next turn beep is 15.14 s after this run ends.
        let index = try XCTUnwrap(ir1.segments.firstIndex { $0.stage.speedKmh == 14 })
        let end = ir1.segments[index].endTime
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a])

        // The fourth of a group that all fell short together, seconds after the beep.
        XCTAssertEqual(board.miss(a, at: end + 3.0), .marked(total: 1, consecutive: 1))
        XCTAssertEqual(board.standing(of: a, at: end + 3.0).levelShuttle, ir1.score(completedSegments: index).levelShuttle)
    }

    func testOnShortLegsATapStaysALateOneForTheLineJustBeeped() throws {
        // 20 m at 20 km/h with 0.7 s for the turn: a shuttle every 4.3 s, so
        // a second before a beep is still under four seconds after the last one.
        let test = FieldTestProtocol.of(.srbt20m)
        let index = try XCTUnwrap(test.segments.firstIndex { $0.stage.speedKmh == 20 })
        let end = test.segments[index].endTime
        XCTAssertLessThan(end - test.segments[index - 1].endTime, 4.5)
        var board = FieldTestFinishBoard(test: test, athleteIDs: [a])

        XCTAssertEqual(board.miss(a, at: end - 1.0), .marked(total: 1, consecutive: 1))
        // It went to the shuttle just run — the last of the 19.5 km/h level, so
        // that level is lost — not to the one still being run.
        let speed = board.standing(of: a, at: end - 1.0).finalSpeedKmh
        XCTAssertEqual(speed, test.score(completedSegments: index - 1).finalSpeedKmh)
        XCTAssertNotEqual(speed, test.score(completedSegments: index).finalSpeedKmh)
    }

    // MARK: 30-15 IFT

    // 28 m: the first stage's line beeps as its recording has them, 7.40, 13.57,
    // 20.93 and 27.13 s in, its end sound at 30.173; the second stage runs from
    // 45 s and beeps at 51.97, 58.83, 64.70 and 71.63.

    func testLateLastZoneCannotAwardAFailedIFTStage() {
        var board = FieldTestFinishBoard(test: ift, athleteIDs: [a])
        board.miss(a, at: 14)
        board.miss(a, at: 21)
        guard case .finished(let finish) = board.miss(a, at: 30.3) else { return XCTFail() }
        XCTAssertEqual(finish.score, .empty)
        XCTAssertTrue(board.results(date: .now).isEmpty)
        XCTAssertEqual(board.undo(), a)
        XCTAssertEqual(board.standing(of: a, at: 31).finalSpeedKmh, 8)
    }

    func testOnlyConsecutiveWarningsClearWhenTheNextLineIsMade() {
        var board = FieldTestFinishBoard(test: ift, athleteIDs: [a])
        board.miss(a, at: 14)
        XCTAssertEqual(board.warningCount(of: a, at: 20), 1)
        XCTAssertEqual(board.warningCount(of: a, at: 21), 0)
        board.miss(a, at: 21.2)
        XCTAssertEqual(board.warningCount(of: a, at: 22), 2)
        var ir = FieldTestFinishBoard(test: .of(.yoyoIR1), athleteIDs: [a])
        ir.miss(a, at: 8)
        XCTAssertEqual(ir.warningCount(of: a, at: 40), 1)
    }

    func testThreeMissedZonesInARowEndTheAthleteWithThePreviousStage() {
        var board = FieldTestFinishBoard(test: ift, athleteIDs: [a, b])

        board.miss(a, at: 28.0)
        board.miss(a, at: 53.0)
        guard case .finished(let finish) = board.miss(a, at: 60.0) else { return XCTFail("expected the athlete to be out") }

        XCTAssertEqual(finish.score.finalSpeedKmh ?? 0, 8.0, accuracy: 1e-9)
        XCTAssertEqual(finish.score.completedStages, 1)
        XCTAssertEqual(finish.score.completedSegments, 1)
    }

    func testMissedZonesThatAreNotInARowKeepTheAthleteInTheTest() {
        var board = FieldTestFinishBoard(test: ift, athleteIDs: [a])

        board.miss(a, at: 19.5)
        board.miss(a, at: 25.8)

        // The first zone of level 2 was reached; the second was not.
        XCTAssertEqual(board.miss(a, at: 57.5), .marked(total: 3, consecutive: 1))
        XCTAssertEqual(board.running, [a])
    }

    func testWithdrawingDuringTheWalkAfterAStageScoresThatStage() {
        var board = FieldTestFinishBoard(test: ift, athleteIDs: [a, b])

        XCTAssertNil(board.withdraw(a, at: 20.0), "nothing has been completed yet")
        XCTAssertEqual(board.withdraw(b, at: 40.0)?.score.finalSpeedKmh, 8.0)
        XCTAssertEqual(board.running, [a])
    }

    // MARK: Bookkeeping

    func testTheRuleFollowsTheTest() {
        XCTAssertEqual(FieldTestFinishBoard(test: ir1, athleteIDs: [a]).rule, .init(counting: .total, beforeOut: 2))
        XCTAssertEqual(FieldTestFinishBoard(test: ift, athleteIDs: [a]).rule, .init(counting: .consecutive, beforeOut: 3))
        XCTAssertEqual(FieldTestFinishBoard(test: srbt, athleteIDs: [a]).rule, .init(counting: .consecutive, beforeOut: 3))
    }

    func testTheCoachsNumberReplacesTheTestsOwnButNotItsWayOfCounting() {
        var board = FieldTestFinishBoard(test: srbt, athleteIDs: [a], beforeOut: 2)
        XCTAssertEqual(board.rule, .init(counting: .consecutive, beforeOut: 2))
        board.miss(a, at: 22.5)
        guard case .finished = board.miss(a, at: 33.3) else { return XCTFail("out on the second miss in a row") }

        var lenient = FieldTestFinishBoard(test: ir1, athleteIDs: [a], beforeOut: 3)
        XCTAssertEqual(lenient.rule, .init(counting: .total, beforeOut: 3))
        lenient.miss(a, at: 79.0)
        lenient.miss(a, at: 95.0)
        XCTAssertEqual(lenient.running, [a], "still in after two of three")

        // A number out of range is kept within one and five.
        XCTAssertEqual(FieldTestFinishBoard(test: ir1, athleteIDs: [a], beforeOut: 99).rule.beforeOut, 5)
        XCTAssertEqual(FieldTestFinishBoard(test: ir1, athleteIDs: [a], beforeOut: 0).rule.beforeOut, 1)
    }

    func testAStandingIsWhatAStopRightNowWouldRecord() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a])

        XCTAssertFalse(board.standing(of: a, at: 10.0).isValid, "mid-run: nothing clean yet")
        XCTAssertEqual(board.standing(of: a, at: 20.0).levelShuttle, "5.1", "run 1 is in the rest after it")

        board.miss(a, at: 38.0)
        XCTAssertEqual(board.standing(of: a, at: 50.0).levelShuttle, "5.1", "run 2 was failed")
        // Run 3 is clean until the coach says otherwise.
        XCTAssertEqual(board.standing(of: a, at: 60.0).levelShuttle, "11.1")

        board.miss(a, at: 85.0)
        XCTAssertEqual(board.standing(of: a, at: 300.0), board.finish(of: a)?.score)
    }

    func testAStandingIsTheLastStagePassedForTheBeepTests() {
        let iftBoard = FieldTestFinishBoard(test: ift, athleteIDs: [a])
        XCTAssertFalse(iftBoard.standing(of: a, at: 20.0).isValid, "inside the first stage: none passed yet")
        XCTAssertEqual(iftBoard.standing(of: a, at: 50.0).finalSpeedKmh ?? 0, 8.0, accuracy: 1e-9, "stage 1 only")
        XCTAssertEqual(iftBoard.standing(of: a, at: 80.0).finalSpeedKmh ?? 0, 8.5, accuracy: 1e-9, "stage 2 is closed")

        // The beep test is scored by the level, so shuttles inside a level are worth no speed until it is done.
        let srbtBoard = FieldTestFinishBoard(test: srbt, athleteIDs: [a])
        XCTAssertFalse(srbtBoard.standing(of: a, at: 20.0).isValid, "three shuttles into level 1")
        XCTAssertEqual(srbtBoard.standing(of: a, at: 70.0).finalSpeedKmh ?? 0, 10.0, accuracy: 1e-9, "level 1 is done")
        XCTAssertFalse(srbtBoard.standing(of: UUID(), at: 70.0).isValid)
    }

    func testUndoTakesBackTapsOneAtATime() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a, b])

        board.miss(a, at: 79.0)
        board.withdraw(a, at: 100.0)

        XCTAssertEqual(board.undo(), a)
        XCTAssertEqual(board.running, [a, b])
        XCTAssertEqual(board.misses(of: a)?.total, 1, "the warning stays; only the withdrawal is taken back")

        XCTAssertEqual(board.undo(), a)
        XCTAssertNil(board.misses(of: a))
        XCTAssertFalse(board.canUndo)
        XCTAssertNil(board.undo())
    }

    func testUndoPutsAnAthleteBackAfterTheRuleTookThemOut() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a, b])

        board.miss(a, at: 79.0)
        board.miss(a, at: 95.0)

        XCTAssertEqual(board.undo(), a)
        XCTAssertEqual(board.running, [a, b])
        XCTAssertEqual(board.misses(of: a)?.total, 1)
        XCTAssertNil(board.finish(of: a))
    }

    func testUndoPutsBackAnAthleteTheCoachTappedTwice() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a, b])

        board.miss(a, at: 79.0)
        board.miss(a, at: 85.0)

        XCTAssertEqual(board.undo(), a)
        XCTAssertEqual(board.running, [a, b])
        XCTAssertEqual(board.misses(of: a)?.total, 1, "the tap that was meant stays")
        XCTAssertNil(board.finish(of: a))
    }

    func testFinishingEveryoneScoresThoseStillRunning() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a, b])

        board.miss(a, at: 79.0)
        board.miss(a, at: 95.0)
        board.finishAll(at: 57.5)

        XCTAssertTrue(board.isEveryoneDone)
        XCTAssertEqual(board.finish(of: b)?.score.levelShuttle, "11.1")
    }

    func testTapsThatCannotMeanAnythingAreIgnored() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a])

        XCTAssertEqual(board.miss(UUID(), at: 79.0), .ignored)
        XCTAssertEqual(board.miss(a, at: -2.0), .ignored, "during the lead-in")
        XCTAssertNil(board.withdraw(a, at: -2.0))

        board.miss(a, at: 79.0)
        board.miss(a, at: 95.0)
        XCTAssertEqual(board.miss(a, at: 100.0), .ignored, "already out")
        XCTAssertNil(board.withdraw(a, at: 100.0))
    }

    func testResultsHoldEveryAthleteWhoEndedWithAScore() throws {
        var board = FieldTestFinishBoard(test: srbt, athleteIDs: [a, b])
        let date = Date(timeIntervalSince1970: 1_700_000_000)

        // a is out inside level 1 with no clean shuttle to their name.
        board.miss(a, at: 11.5)
        board.miss(a, at: 22.3)
        board.miss(a, at: 33.1)
        board.finishAll(at: srbt.endTime + 1)

        let results = board.results(date: date)
        XCTAssertEqual(results.map(\.athleteID), [b])
        let result = try XCTUnwrap(results.first)
        XCTAssertEqual(result.kind, .srbt28m)
        XCTAssertEqual(result.date, date)
        XCTAssertEqual(result.score.completedSegments, srbt.segments.count)
    }
}
