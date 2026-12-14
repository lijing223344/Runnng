import XCTest
@testable import Running

@MainActor
final class FieldTestSessionModelTests: XCTestCase {
    private let a = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    private let b = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeModel(_ athletes: [Athlete]) -> FieldTestSessionModel {
        let model = FieldTestSessionModel()
        model.configure(kind: .yoyoIR1, athletes: athletes)
        return model
    }

    func testEndingWithoutScoringOnlyKeepsTheAthletesAlreadyOut() {
        for scoreRemaining in [false, true] {
            let model = makeModel([Athlete(id: a, name: "甲"), Athlete(id: b, name: "乙")])
            XCTAssertTrue(model.withdraw(a, at: 57.5))
            model.finish(at: 79, scoreRemaining: scoreRemaining)
            model.finish(at: 85) // A late audio completion must not overwrite this choice.
            let results = model.board.results(date: start)
            XCTAssertEqual(Set(results.map(\.athleteID)), scoreRemaining ? [a, b] : [a])
            XCTAssertTrue(model.isStopped)
        }
    }

    func testUndoLetsTheCoachCorrectATapImmediately() {
        let model = makeModel([Athlete(id: a, name: "A")])
        _ = model.miss(a, at: 79, now: start)
        XCTAssertEqual(model.undo(), a)
        XCTAssertEqual(model.miss(a, at: 79.4, now: start.addingTimeInterval(0.4)), .marked(total: 1, consecutive: 1))
    }

    func testABounceIsNotTheTapThatEndsThem() {
        let model = makeModel([Athlete(id: a, name: "甲"), Athlete(id: b, name: "乙")])

        XCTAssertEqual(model.miss(a, at: 79.0, now: start), .marked(total: 1, consecutive: 1))
        XCTAssertEqual(model.miss(a, at: 79.3, now: start.addingTimeInterval(0.3)), .ignored, "a thumb that bounced")
        XCTAssertEqual(model.board.running, [a, b])

        guard case .finished(let finish) = model.miss(a, at: 85.0, now: start.addingTimeInterval(1.0)) else {
            return XCTFail("expected the second tap to end them")
        }
        XCTAssertEqual(finish.score.levelShuttle, "11.1")
    }

    func testATapForAnotherAthleteRightAfterTheFirstOneStillCounts() {
        let model = makeModel([Athlete(id: a, name: "甲"), Athlete(id: b, name: "乙")])

        // Several athletes fell short of the same line; the coach taps them one after another.
        XCTAssertEqual(model.miss(a, at: 79.0, now: start), .marked(total: 1, consecutive: 1))
        XCTAssertEqual(model.miss(b, at: 79.2, now: start.addingTimeInterval(0.2)), .marked(total: 1, consecutive: 1))
    }

    func testTheSecondTapWithNothingCleanToScoreSaysSoAndKeepsThemIn() {
        let model = makeModel([Athlete(id: a, name: "甲")])

        _ = model.miss(a, at: 16.0, now: start)
        XCTAssertEqual(model.miss(a, at: 17.0, now: start.addingTimeInterval(1.0)), .ignored)

        XCTAssertEqual(model.board.running, [a])
        XCTAssertEqual(model.toast, "field_test_live_first_shuttle".localized)
    }

    func testTilesComeInJerseyOrder() {
        let model = makeModel([
            Athlete(id: UUID(), name: "Zed", number: "23"), Athlete(id: UUID(), name: "李明", number: "7"),
            Athlete(id: UUID(), name: "王强", number: "12"), Athlete(id: UUID(), name: "Ann"), Athlete(id: UUID(), name: "Bob"),
        ])

        XCTAssertEqual(model.athletes.map(\.label), ["7 李明", "12 王强", "23 Zed", "Ann", "Bob"])
    }
}
