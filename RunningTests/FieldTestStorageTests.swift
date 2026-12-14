import CoreGraphics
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

    func testAudioGapsSurviveSavingAndAdjustmentAlongsideLegacyScores() throws {
        let athlete = storage.upsertAthlete(Athlete(name: "Li"))
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let old = result(athleteID: athlete.id, date: date, levelShuttle: "15.4")
        let oldData = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: oldData, as: UTF8.self).contains("audioGaps"))
        var latest = FieldTestResult(kind: .ift40m, athleteID: athlete.id, date: date.addingTimeInterval(100),
                                     score: FieldTestProtocol.of(.ift40m).score(completedSegments: 3))
        latest.audioGaps = [.init(start: -2, end: 0.5, cues: 1), .init(start: 37, end: 39, cues: 0)]
        storage.addFieldTestResults([old, latest])
        let loaded = storage.loadFieldTestResults()
        XCTAssertEqual(loaded, [latest, old])
        XCTAssertEqual(try XCTUnwrap(loaded[0].adjustingSegments(by: -1)).audioGaps, latest.audioGaps)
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

    func testRemovingTestsOnlyRollsBackTheMatchingSpeedAndDate() throws {
        let a = storage.upsertAthlete(Athlete(name: "A", mss: 9))
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let later = day.addingTimeInterval(60)
        let old = FieldTestResult(kind: .srbt28m, athleteID: a.id, date: day, score: speedScore(12))
        let new = FieldTestResult(kind: .srbt28m, athleteID: a.id, date: later, score: speedScore(16))
        let ift = FieldTestResult(kind: .ift28m, athleteID: a.id, date: later, score: speedScore(18))
        storage.addFieldTestResults([new, old, ift])
        storage.deleteFieldTestResults([new.id])
        var saved = try XCTUnwrap(storage.loadAthletes().first)
        XCTAssertEqual(saved.mas, 12.0 / 3.6)
        XCTAssertEqual(saved.masTestedAt, day)
        XCTAssertEqual(saved.vift, 5.0)
        XCTAssertEqual(saved.mss, 9)
        storage.upsertAthlete(saved.measuring(.vift, 5.1, at: later))
        storage.deleteFieldTestResults([ift.id, old.id])
        saved = try XCTUnwrap(storage.loadAthletes().first)
        XCTAssertNil(saved.mas)
        XCTAssertNil(saved.masTestedAt)
        XCTAssertEqual(saved.vift, 5.1)
        XCTAssertEqual(saved.viftTestedAt, later)
    }

    @MainActor
    func testRegeneratingLanesPreservesPlanIdentityButChangesToDoseOrRosterDoNot() throws {
        func generate(_ reps: Int, _ name: String) throws -> UUID {
            let lane = IntervalGroup(name: "A", runDistance: 80, runTime: 15, restTime: 15,
                                     repetitions: reps, athletes: [name])
            let plan = IntervalTraining(name: "15:15", groups: [lane])
            return storage.upsertPlan(name: plan.name, trainingType: .intervalTraining,
                                      configData: try JSONEncoder().encode(plan)).id
        }
        let id = try generate(8, "Li")
        XCTAssertEqual(try generate(8, "Li"), id)
        XCTAssertNotEqual(try generate(7, "Li"), id)
        XCTAssertNotEqual(try generate(8, "Wang"), id)
        XCTAssertEqual(storage.loadPlans().count, 3)
    }

    // MARK: Markers

    @MainActor
    func testIR1InterpolatedEstimateRecomputesWithoutOverwritingMeasuredMAS() throws {
        let runner = Athlete(name: "Lee")
        let result = FieldTestResult(kind: .yoyoIR1, athleteID: runner.id, date: Date(),
                                     score: FieldTestProtocol.of(.yoyoIR1).score(completedSegments: 40))
        XCTAssertEqual(result.score.levelShuttle, "17.5")
        XCTAssertEqual(result.score.distance, 1600)
        XCTAssertEqual(FieldTestMarker.IR1Speed(result)?.lastShuttleKmh, 16)
        XCTAssertEqual(FieldTestMarker.IR1Speed(result)?.estimatedMASKmh, 15.8125)
        XCTAssertEqual(try XCTUnwrap(FieldTestMarker.masMps(for: result)), 15.8125 / 3.6, accuracy: 1e-8)
        let corrected = try XCTUnwrap(result.adjustingSegments(by: 1))
        XCTAssertEqual(try XCTUnwrap(FieldTestMarker.masMps(for: corrected)), 15.875 / 3.6, accuracy: 1e-8)
        let csv = FieldTestExport.csv(results: [result], athletes: [runner.id: runner])
        XCTAssertTrue(csv.contains("17.5,1600,16,49.8,4.39,"))
        XCTAssertTrue(csv.contains(",15.81"))
        let measured = runner.measuring(.mas, 5, at: Date.distantPast)
        XCTAssertEqual(FieldTestMarker.applying([result], to: [measured]).first?.speed(.mas), 5)
        for kind in [FieldTestKind.yoyoIR2, .yoyoIE1, .yoyoIE2] {
            let other = FieldTestResult(kind: kind, athleteID: runner.id, date: Date(), score: result.score)
            XCTAssertNil(FieldTestMarker.masMps(for: other))
        }
    }

    @MainActor
    func testIR1PrintSheetWithOpeningAndInterpolatedScores() throws {
        let test = FieldTestProtocol.of(.yoyoIR1)
        let date = Date()
        let runners = [Athlete(name: "A"), Athlete(name: "B"), Athlete(name: "C")]
        let scores = zip(runners, [40, 35, 11]).map { athlete, completed in
            FieldTestResult(kind: .yoyoIR1, athleteID: athlete.id, date: date, score: test.score(completedSegments: completed))
        }
        let roster = Dictionary(uniqueKeysWithValues: runners.map { ($0.id, $0) })
        let data = try XCTUnwrap(FieldTestExport.pdf(kind: .yoyoIR1, date: date, results: scores, athletes: roster))
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdf.numberOfPages, 1)
        XCTAssertEqual(pdf.page(at: 1)?.getBoxRect(.mediaBox).width, 595)
        let sample = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
        sample.name = "IR1-1600m.pdf"
        sample.lifetime = .keepAlways
        add(sample)
    }

    func testIR1UsesPreviousLevelAndCompletesEveryEighthShuttle() throws {
        let test = FieldTestProtocol.of(.yoyoIR1)
        var result = FieldTestResult(kind: .yoyoIR1, athleteID: UUID(), date: Date(), score: .empty)
        for completed in 0...test.segments.count {
            result.score = test.score(completedSegments: completed)
            if completed <= 11 {
                XCTAssertNil(FieldTestMarker.masMps(for: result))
            } else {
                let speed = try XCTUnwrap(FieldTestMarker.IR1Speed(result))
                XCTAssertEqual(speed.estimatedMASKmh, 14 + Double(completed - 11) / 16)
                XCTAssertEqual(speed.lastShuttleKmh, 14.5 + Double((completed - 12) / 8) * 0.5)
            }
        }
        result.score.levelShuttle = "17.1"
        XCTAssertNil(FieldTestMarker.masMps(for: result))
        result.score = test.score(completedSegments: 40)
        result.score.distance = 1580
        XCTAssertNil(FieldTestMarker.masMps(for: result))
    }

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

    func testSavingResultsStampsTheDayOnTheSpeedsTheyMeasure() throws {
        let athlete = storage.upsertAthlete(Athlete(name: "A"))
        let iftDay = Date(timeIntervalSince1970: 1_700_000_000)
        let srbtDay = iftDay.addingTimeInterval(60)
        storage.addFieldTestResults([
            FieldTestResult(kind: .ift28m, athleteID: athlete.id, date: iftDay, score: speedScore(18)),
            FieldTestResult(kind: .srbt28m, athleteID: athlete.id, date: srbtDay, score: speedScore(16)),
        ])

        let saved = try XCTUnwrap(storage.loadAthletes().first { $0.id == athlete.id })
        XCTAssertEqual(saved.vift ?? 0, 5.0, accuracy: 1e-9)
        XCTAssertEqual(saved.viftTestedAt, iftDay)
        XCTAssertEqual(saved.mas ?? 0, 16.0 / 3.6, accuracy: 1e-9)
        XCTAssertEqual(saved.masTestedAt, srbtDay)
        XCTAssertNil(saved.mssTestedAt, "nothing measured it")
    }

    func testAnOlderResultDoesNotBuryANewerMeasurement() {
        let newer = Date(timeIntervalSince1970: 1_700_000_000)
        let stale = newer.addingTimeInterval(-5 * 86_400)
        let athlete = Athlete(name: "A", vift: 5.0, viftTestedAt: newer)

        // Back-filling an old sitting leaves the newer speed and its day alone.
        let updated = FieldTestMarker.applying(
            [FieldTestResult(kind: .ift28m, athleteID: athlete.id, date: stale, score: speedScore(18))], to: [athlete])[0]

        XCTAssertEqual(updated.vift, 5.0)
        XCTAssertEqual(updated.viftTestedAt, newer)
    }

    func testAnAthleteSavedBeforeDaysWereKeptStillLoads() throws {
        let json = Data(#"{"id":"AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA","name":"A","number":"7","mas":4.0,"vift":5.0,"createdAt":0,"updatedAt":0}"#.utf8)
        let athlete = try JSONDecoder().decode(Athlete.self, from: json)
        XCTAssertEqual(athlete.mas, 4.0)
        XCTAssertNil(athlete.masTestedAt)
        XCTAssertNil(athlete.viftTestedAt)

        // And a day once set survives the round trip.
        let stamped = athlete.measuring(.vift, 5.2, at: Date(timeIntervalSince1970: 1_700_000_000))
        let back = try JSONDecoder().decode(Athlete.self, from: JSONEncoder().encode(stamped))
        XCTAssertEqual(back.vift ?? 0, 5.2, accuracy: 1e-9)
        XCTAssertEqual(back.viftTestedAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertFalse(stamped.updatedAt < Date(timeIntervalSince1970: 1_700_000_000), "touched now, so a sync takes it as newer")
    }

    func testTheOutRuleIsKeptPerFamilyAndSettingsSavedBeforeItStillLoad() throws {
        XCTAssertEqual(FieldTestSettings().missesBeforeOut(for: .yoyo), 2)
        XCTAssertEqual(FieldTestSettings().missesBeforeOut(for: .intermittentFitness), 3)
        XCTAssertEqual(FieldTestSettings().missesBeforeOut(for: .shuttleBeep), 3)

        let savedBeforeTheRule = try JSONDecoder().decode(FieldTestSettings.self, from: Data(#"{"lastKind":"ift_28m","voiceEnabled":true}"#.utf8))
        XCTAssertEqual(savedBeforeTheRule, FieldTestSettings(lastKind: .ift28m))
        XCTAssertEqual(savedBeforeTheRule.missesBeforeOut(for: .shuttleBeep), 3)

        // Whatever is stored, a rule stays between one and five.
        let wild = FieldTestSettings(missesBeforeOut: ["shuttleBeep": 9, "yoyo": 0])
        XCTAssertEqual(wild.missesBeforeOut(for: .shuttleBeep), 5)
        XCTAssertEqual(wild.missesBeforeOut(for: .yoyo), 1)

        storage.saveFieldTestSettings(FieldTestSettings(lastKind: .srbt28m, missesBeforeOut: ["shuttleBeep": 2]))
        XCTAssertEqual(storage.loadFieldTestSettings().missesBeforeOut(for: .shuttleBeep), 2)
        XCTAssertEqual(storage.loadFieldTestSettings().missesBeforeOut(for: .yoyo), 2, "the other family keeps its own")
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
