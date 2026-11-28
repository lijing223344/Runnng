import XCTest
@testable import Running

final class FieldTestStorageTests: XCTestCase {
    private let storage = StorageManager.shared

    override func setUp() {
        super.setUp()
        storage.resetForUITests()
    }

    override func tearDown() {
        storage.resetForUITests()
        super.tearDown()
    }

    func testAthletesLoadSortedByNameWithWhitespaceRemoved() {
        storage.saveAthletes([
            Athlete(name: "  Cy ", number: " 9 "),
            Athlete(name: "Al", number: ""),
            Athlete(name: "Bo", number: "12")
        ])

        XCTAssertEqual(storage.loadAthletes().map(\.name), ["Al", "Bo", "Cy"])
        XCTAssertEqual(storage.loadAthletes().map(\.label), ["Al", "12 Bo", "9 Cy"])
    }

    func testUpsertReplacesTheAthleteInPlace() {
        let original = storage.upsertAthlete(Athlete(name: "Li", number: "7"))

        let renamed = storage.upsertAthlete(Athlete(id: original.id, name: "Li Ming", number: "8"))

        XCTAssertEqual(renamed.number, "8")
        XCTAssertEqual(storage.loadAthletes().map(\.id), [original.id])
        XCTAssertEqual(storage.loadAthletes().first?.name, "Li Ming")
    }

    func testDeletingAnAthleteRemovesTheirResultsAndOnlyTheirs() {
        let li = storage.upsertAthlete(Athlete(name: "Li"))
        let wang = storage.upsertAthlete(Athlete(name: "Wang"))
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        storage.addFieldTestResults([
            result(athleteID: li.id, date: date, levelShuttle: "15.4"),
            result(athleteID: wang.id, date: date, levelShuttle: "17.1")
        ])

        XCTAssertEqual(storage.fieldTestResultCount(athleteID: li.id), 1)
        storage.deleteAthlete(li.id)

        XCTAssertEqual(storage.loadAthletes().map(\.id), [wang.id])
        XCTAssertEqual(storage.loadFieldTestResults().map(\.athleteID), [wang.id])
    }

    func testResultsLoadNewestFirstWithTheirScoreIntact() throws {
        let li = storage.upsertAthlete(Athlete(name: "Li"))
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = older.addingTimeInterval(86_400)
        let score = FieldTestScore(completedSegments: 73, completedStages: 20, distance: 2560,
                                   levelShuttle: "17.5", finalSpeedKmh: nil, vo2maxEstimate: 57.9)
        storage.addFieldTestResults([
            result(athleteID: li.id, date: older, levelShuttle: "15.4"),
            FieldTestResult(kind: .yoyoIR1, athleteID: li.id, date: newer, score: score, createdAt: older)
        ])

        let loaded = storage.loadFieldTestResults()
        XCTAssertEqual(loaded.map(\.date), [newer, older])
        XCTAssertEqual(try XCTUnwrap(loaded.first).score, score)

        storage.deleteFieldTestResults([loaded[0].id])
        XCTAssertEqual(storage.loadFieldTestResults().map(\.score.levelShuttle), ["15.4"])
    }

    func testAddingNoResultsLeavesTheListAlone() {
        let li = storage.upsertAthlete(Athlete(name: "Li"))
        storage.addFieldTestResults([result(athleteID: li.id, date: Date(), levelShuttle: "15.4")])

        storage.addFieldTestResults([])

        XCTAssertEqual(storage.loadFieldTestResults().count, 1)
    }

    func testSettingsRoundTripAndFallBackToTheFirstYoYoWithVoiceOn() {
        XCTAssertEqual(storage.loadFieldTestSettings(), FieldTestSettings())

        storage.saveFieldTestSettings(FieldTestSettings(lastKind: .ift28m, voiceEnabled: false))

        XCTAssertEqual(storage.loadFieldTestSettings(), FieldTestSettings(lastKind: .ift28m, voiceEnabled: false))
    }

    func testTheRosterAndResultsAreScopedToTheLoggedInUser() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        storage.saveUser(User(id: "coach-a", appleId: "coach-a", nickname: "A"))
        let a1 = storage.upsertAthlete(Athlete(name: "A1"))
        storage.addFieldTestResults([result(athleteID: a1.id, date: date, levelShuttle: "15.4")])

        storage.saveUser(User(id: "coach-b", appleId: "coach-b", nickname: "B"))

        XCTAssertTrue(storage.loadAthletes().isEmpty)
        XCTAssertTrue(storage.loadFieldTestResults().isEmpty)
    }

    // MARK: Markers

    func testMASFollowsTheHIITManualForEachTest() throws {
        let athleteID = UUID()
        let ift = FieldTestResult(kind: .ift28m, athleteID: athleteID, date: Date(), score: speedScore(18))
        let srbt = FieldTestResult(kind: .srbt28m, athleteID: athleteID, date: Date(), score: speedScore(16))
        let yoyo = FieldTestResult(kind: .yoyoIR1, athleteID: athleteID, date: Date(), score: speedScore(18))

        // Assume MAS = IFT / 1.2.
        XCTAssertEqual(FieldTestMarker.masMps(for: ift) ?? 0, 18.0 / 3.6 / 1.2, accuracy: 1e-9)
        // The last level of the beep test is the MAS.
        XCTAssertEqual(FieldTestMarker.masMps(for: srbt) ?? 0, 16.0 / 3.6, accuracy: 1e-9)
        // A Yo-Yo speed is not turned into a MAS, whatever the score says.
        XCTAssertNil(FieldTestMarker.masMps(for: yoyo))
        XCTAssertNil(FieldTestMarker.masMps(for: FieldTestResult(kind: .ift28m, athleteID: athleteID, date: Date(), score: .empty)))
    }

    private func result(athleteID: UUID, date: Date, levelShuttle: String) -> FieldTestResult {
        FieldTestResult(kind: .yoyoIR1, athleteID: athleteID, date: date,
                        score: FieldTestScore(completedSegments: 61, completedStages: 17, distance: 1600,
                                              levelShuttle: levelShuttle, finalSpeedKmh: nil, vo2maxEstimate: 49.8))
    }

    private func speedScore(_ kmh: Double) -> FieldTestScore {
        FieldTestScore(completedSegments: 20, completedStages: 20, distance: 1600,
                       levelShuttle: nil, finalSpeedKmh: kmh, vo2maxEstimate: nil)
    }
}
