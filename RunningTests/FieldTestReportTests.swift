import XCTest
@testable import Running

final class FieldTestReportTests: XCTestCase {
    private let a = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    private let b = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!

    private var ir1: FieldTestProtocol { .of(.yoyoIR1) }
    private var srbt: FieldTestProtocol { .of(.srbt28m) }

    private let calendar = Calendar(identifier: .gregorian)

    private func day(_ offset: Int) -> Date {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let start = calendar.startOfDay(for: base)
        return calendar.date(byAdding: .day, value: offset, to: start)!
    }

    private func yoyo(_ athleteID: UUID, on date: Date, segments: Int) -> FieldTestResult {
        FieldTestResult(kind: .yoyoIR1, athleteID: athleteID, date: date,
                        score: ir1.score(completedSegments: segments))
    }

    // MARK: Sessions

    func testASittingIsOneTestOnOneDayNewestDayFirst() {
        let results = [
            yoyo(a, on: day(0), segments: 40),
            FieldTestResult(kind: .ift28m, athleteID: a, date: day(0),
                            score: FieldTestProtocol.of(.ift28m).score(completedSegments: 12)),
            yoyo(b, on: day(30), segments: 50),
            yoyo(a, on: day(30).addingTimeInterval(3_600), segments: 45)
        ]

        let sessions = FieldTestReport.sessions(from: results, calendar: calendar)

        XCTAssertEqual(sessions.map(\.kind), [.yoyoIR1, .ift28m, .yoyoIR1])
        XCTAssertEqual(sessions.map(\.day), [day(30), day(0), day(0)])
        XCTAssertEqual(sessions.map(\.results.count), [2, 1, 1])
    }

    func testHistorySeparatesRetestsBeforeExportOrDelete() throws {
        let morning = day(0).addingTimeInterval(3600)
        let afternoon = day(0).addingTimeInterval(50_000)
        let results = [yoyo(a, on: morning, segments: 30), yoyo(b, on: morning, segments: 40),
                       yoyo(a, on: afternoon, segments: 50)]
        let sessions = FieldTestReport.sessions(from: results, calendar: calendar, separateSittings: true)
        XCTAssertEqual(sessions.map(\.startedAt), [afternoon, morning])
        XCTAssertEqual(sessions.map(\.results.count), [1, 2])
        XCTAssertEqual(Set(sessions.map(\.id)).count, 2)
    }

    func testResultsAreRankedBestFirst() {
        let results = [yoyo(a, on: day(0), segments: 40), yoyo(b, on: day(0), segments: 52)]

        XCTAssertEqual(FieldTestReport.ranked(results).map(\.athleteID), [b, a])
        XCTAssertEqual(FieldTestReport.sessions(from: results, calendar: calendar).first?.best?.athleteID, b)
    }

    func testTiesKeepTheTileOrderAndTheFigureStillDecidesFirst() {
        let c = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!
        // One distance for all three; `a` would win on the UUID alone.
        let results = [yoyo(c, on: day(0), segments: 40), yoyo(b, on: day(0), segments: 40), yoyo(a, on: day(0), segments: 40)]
        let roster = [Athlete(id: a, name: "Ann", number: "12"), Athlete(id: b, name: "Zed", number: "5"),
                      Athlete(id: c, name: "Bo", number: "")]
        let order = Athlete.inTileOrder(roster).map(\.id)

        XCTAssertEqual(order, [b, a, c], "by jersey number, the ones without a number after")
        XCTAssertEqual(FieldTestReport.ranked(results, order: order).map(\.athleteID), [b, a, c])
        XCTAssertEqual(FieldTestReport.sessions(from: results, athletes: roster, calendar: calendar).first?.results.map(\.athleteID),
                       [b, a, c])

        // Somebody who has left the roster still lands, after the rest.
        let gone = yoyo(UUID(), on: day(0), segments: 40)
        XCTAssertEqual(FieldTestReport.ranked(results + [gone], order: order).map(\.athleteID), [b, a, c, gone.athleteID])

        // A better figure beats the jersey number.
        let further = [yoyo(c, on: day(0), segments: 52), yoyo(a, on: day(0), segments: 40), yoyo(b, on: day(0), segments: 40)]
        XCTAssertEqual(FieldTestReport.ranked(further, order: order).map(\.athleteID), [c, b, a])
    }

    // MARK: Change

    func testChangeIsAgainstTheAthletesPreviousSittingInTheSameTest() {
        let earlier = [yoyo(a, on: day(0), segments: 40), yoyo(b, on: day(0), segments: 60)]
        let today = yoyo(a, on: day(30), segments: 44)

        // Four more shuttles of 40 m.
        XCTAssertEqual(FieldTestReport.change(of: today, in: earlier) ?? 0, 160, accuracy: 1e-9)
        XCTAssertNil(FieldTestReport.change(of: earlier[0], in: earlier), "nothing came before it")
    }

    func testMedian() {
        XCTAssertNil(FieldTestReport.median(of: []))
        XCTAssertEqual(FieldTestReport.median(of: [3, 1, 2]) ?? 0, 2)
        XCTAssertEqual(FieldTestReport.median(of: [4, 1, 3, 2]) ?? 0, 2.5)
    }

    @MainActor
    func testAChangePrintsWithoutALooseDecimalAndAFileIsNamedByItsLocalDay() {
        XCTAssertEqual(FieldTestLook.signed(-2960), "−2960")
        XCTAssertEqual(FieldTestLook.signed(240), "+240")
        XCTAssertEqual(FieldTestLook.signed(0.5), "+0.5")
        XCTAssertEqual(FieldTestLook.signed(-0.5), "−0.5")

        // A calendar day, not a UTC moment with a clock time in it.
        let name = FieldTestExport.fileName(kind: .ift28m, date: Date(timeIntervalSince1970: 1_700_000_000), ext: "csv")
        XCTAssertTrue(name.hasPrefix("PaceCoach ift_28m "), name)
        XCTAssertNotNil(name.range(of: #"\d{4}-\d{2}-\d{2}\.csv$"#, options: .regularExpression), name)
    }

    // MARK: Correcting a result

    func testAYoYoResultMovesOneShuttle() throws {
        let result = yoyo(a, on: day(0), segments: 20)   // 15.1

        XCTAssertEqual(try XCTUnwrap(result.adjustingSegments(by: 1)).score.levelShuttle, "15.2")
        XCTAssertEqual(try XCTUnwrap(result.adjustingSegments(by: -1)).score.levelShuttle, "14.8")
        XCTAssertEqual(try XCTUnwrap(result.adjustingSegments(by: -1)).score.distance, 760, accuracy: 1e-9)
        XCTAssertNil(result.adjustingSegments(by: 0))
        XCTAssertNil(yoyo(a, on: day(0), segments: 1).adjustingSegments(by: -1))
        XCTAssertNil(yoyo(a, on: day(0), segments: ir1.segments.count).adjustingSegments(by: 1))
    }

    func testABeepTestResultMovesAWholeLevel() throws {
        // Twelve shuttles is all of levels 1 and 2: 10.5 km/h.
        let result = FieldTestResult(kind: .srbt28m, athleteID: a, date: day(0),
                                     score: srbt.score(completedSegments: 12))

        let up = try XCTUnwrap(result.adjustingSegments(by: 1))
        XCTAssertEqual(up.score.finalSpeedKmh ?? 0, 11.0, accuracy: 1e-9)
        XCTAssertEqual(up.score.completedSegments, 18, "level 3 holds six shuttles")
        XCTAssertEqual(try XCTUnwrap(result.adjustingSegments(by: -1)).score.finalSpeedKmh ?? 0, 10.0, accuracy: 1e-9)
        XCTAssertNil(FieldTestResult(kind: .srbt28m, athleteID: a, date: day(0), score: .empty).adjustingSegments(by: 1))
    }

    // MARK: Pasted roster

    func testAPastedRosterReadsOneAthleteALineWithANumberInEitherPlace() {
        let parsed = Athlete.parse("12 李明\n王强 23\n\n  #5 赵磊  \nLi Ming 8\n张,伟", existing: [])

        XCTAssertEqual(parsed.athletes.map(\.label), ["12 李明", "23 王强", "5 赵磊", "8 Li Ming", "张 伟"])
        XCTAssertEqual(parsed.skipped, 0)
    }

    func testALineThatRepeatsSomeoneOnTheRosterIsPassedOver() {
        let existing = [Athlete(name: "李明", number: "12"), Athlete(name: "Li Ming", number: "8")]
        // Same name and number, in any case; another number is another athlete.
        let parsed = Athlete.parse("李明 12\n李明 7\nLI MING 8\nli ming 8\n王强", existing: existing)

        XCTAssertEqual(parsed.athletes.map(\.label), ["7 李明", "王强"])
        XCTAssertEqual(parsed.skipped, 3)
    }

    func testOnlyTheFirstNumberOnALineIsTheJersey() {
        let parsed = Athlete.parse("Li 7\n小 7 7", existing: [])

        XCTAssertEqual(parsed.athletes.map(\.label), ["7 Li", "7 小 7"])
    }

    // MARK: Live readout

    func testAYoYoReadoutCountsToTheTurnThenTheFinishThenTheNextRun() {
        var readout = FieldTestReadout.make(test: ir1, progress: ir1.progress(at: 3.0))
        XCTAssertEqual(readout.stageLabel, "5")
        XCTAssertEqual(readout.speedKmh, 10.0)
        XCTAssertEqual(readout.shuttle?.index, 1)
        XCTAssertEqual(readout.waitsFor, .lineBeep)
        XCTAssertEqual(readout.remaining, 4.2, accuracy: 1e-9)
        XCTAssertEqual(readout.total, 7.2, accuracy: 1e-9)

        readout = FieldTestReadout.make(test: ir1, progress: ir1.progress(at: 10.0))
        XCTAssertEqual(readout.remaining, 4.4, accuracy: 1e-9)
        XCTAssertEqual(readout.total, 7.2, accuracy: 1e-9)

        readout = FieldTestReadout.make(test: ir1, progress: ir1.progress(at: 18.0))
        XCTAssertEqual(readout.waitsFor, .nextStart)
        XCTAssertEqual(readout.remaining, 6.4, accuracy: 1e-9)
        XCTAssertEqual(readout.total, 10.0, accuracy: 1e-9)
        XCTAssertEqual(readout.shuttle?.index, 1, "the rest belongs to the run just done")

        readout = FieldTestReadout.make(test: ir1, progress: ir1.progress(at: -2.0))
        XCTAssertEqual(readout.waitsFor, .nextStart)
        XCTAssertEqual(readout.remaining, 2.0, accuracy: 1e-9)

        readout = FieldTestReadout.make(test: ir1, progress: ir1.progress(at: ir1.endTime + 5))
        XCTAssertEqual(readout.waitsFor, .nothing)
    }

    func testAnIntermittentReadoutCountsToTheNextZoneThenTheStageEnd() {
        // 28 m: the first stage's beeps as its recording has them, 7.40, 13.57, 20.93 and
        // 27.13 s in; the end sound at 30.173; the next stage at 45.
        let ift = FieldTestProtocol.of(.ift28m)
        var readout = FieldTestReadout.make(test: ift, progress: ift.progress(at: 7.0))
        XCTAssertEqual(readout.stageLabel, "1")
        XCTAssertEqual(readout.stage?.count, 35)
        XCTAssertNil(readout.shuttle)
        XCTAssertEqual(readout.elapsedInRun, 7.0)
        XCTAssertEqual(readout.waitsFor, .lineBeep)
        XCTAssertEqual(readout.remaining, 0.4, accuracy: 1e-9)
        XCTAssertEqual(readout.total, 7.4, accuracy: 1e-9)

        // Between two beeps the ring spans just those two.
        readout = FieldTestReadout.make(test: ift, progress: ift.progress(at: 10.0))
        XCTAssertEqual(readout.remaining, 3.567, accuracy: 1e-9)
        XCTAssertEqual(readout.total, 6.167, accuracy: 1e-9)

        readout = FieldTestReadout.make(test: ift, progress: ift.progress(at: 28.0))
        XCTAssertEqual(readout.waitsFor, .stageEnd)
        XCTAssertEqual(readout.remaining, 2.173, accuracy: 1e-9)

        readout = FieldTestReadout.make(test: ift, progress: ift.progress(at: 40.0))
        XCTAssertEqual(readout.waitsFor, .nextStart)
        XCTAssertEqual(readout.total, 14.827, accuracy: 1e-9)
    }

    func testABeepTestReadoutCountsDownTheShuttle() {
        let progress = srbt.progress(at: 5.0)
        let readout = FieldTestReadout.make(test: srbt, progress: progress)

        XCTAssertEqual(readout.stageLabel, "10")
        XCTAssertEqual(readout.shuttle?.count, 6)
        XCTAssertEqual(readout.stage?.count, 25)
        XCTAssertEqual(readout.remaining, progress.remainingInPhase, accuracy: 1e-9)
        XCTAssertEqual(readout.total, srbt.segments[0].duration, accuracy: 1e-9)
    }
}
