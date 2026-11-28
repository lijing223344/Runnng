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
        let outcome = board.miss(a, at: 89.5)

        guard case .finished(let finish) = outcome else { return XCTFail("expected the athlete to be out") }
        XCTAssertEqual(finish.athleteID, a)
        XCTAssertFalse(finish.withdrew)
        // Run 4 — level 11, the second 13.0 km/h shuttle — was failed, so 11.1 is as far as they got.
        XCTAssertEqual(finish.score.levelShuttle, "11.1")
        XCTAssertEqual(finish.score.distance, 120, accuracy: 1e-9)
        XCTAssertEqual(finish.score.completedStages, 2)
        XCTAssertEqual(board.running, [b])
    }

    func testAYoYoWarningDoesNotCostARunTheAthleteCompletesAfterIt() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a, b])

        board.miss(a, at: 79.0)
        let finish = board.withdraw(a, at: 100.0)

        XCTAssertEqual(finish?.score.levelShuttle, "12.1")
        XCTAssertEqual(finish?.withdrew, true)
    }

    func testTheSameLineIsNeverCountedTwice() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a])

        board.miss(a, at: 79.0)

        XCTAssertEqual(board.miss(a, at: 79.3), .ignored)
        XCTAssertEqual(board.misses(of: a)?.total, 1)
        XCTAssertEqual(board.misses(of: a)?.consecutive, 1)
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

        // Half a second before the first shuttle's beep.
        board.miss(a, at: 10.3)

        XCTAssertEqual(board.misses(of: a)?.total, 1)
    }

    // MARK: 30-15 IFT

    // 28 m: level 1 beeps every 6.3 s (6.3, 12.6, 18.9, 25.2), then 15 s of
    // walking; level 2 runs from 45 s and beeps every 5.93 s.

    func testThreeMissedZonesInARowEndTheAthleteWithThePreviousStage() {
        var board = FieldTestFinishBoard(test: ift, athleteIDs: [a, b])

        board.miss(a, at: 19.5)
        board.miss(a, at: 25.8)
        guard case .finished(let finish) = board.miss(a, at: 51.6) else { return XCTFail("expected the athlete to be out") }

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
        board.miss(a, at: 89.5)

        XCTAssertEqual(board.undo(), a)
        XCTAssertEqual(board.running, [a, b])
        XCTAssertEqual(board.misses(of: a)?.total, 1)
        XCTAssertNil(board.finish(of: a))
    }

    func testFinishingEveryoneScoresThoseStillRunning() {
        var board = FieldTestFinishBoard(test: ir1, athleteIDs: [a, b])

        board.miss(a, at: 79.0)
        board.miss(a, at: 89.5)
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
        board.miss(a, at: 89.5)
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
