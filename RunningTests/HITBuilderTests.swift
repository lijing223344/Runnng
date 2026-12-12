import XCTest
@testable import Running

final class HITBuilderTests: XCTestCase {
    private typealias D = HITDose

    private func plan(_ id: UUID, _ distance: Int) -> HITAthletePlan {
        HITAthletePlan(athleteID: id, velocity: 5, distance: distance)
    }

    private func template(_ code: String, _ variation: String) -> HITTemplate {
        HITLibrary.templates(in: code).first { $0.variation == variation }!
    }

    // MARK: Library

    func testTheLibraryIsTheWorkbooksSeventyFourRowsInSeventeenCategories() {
        XCTAssertEqual(HITLibrary.all.count, 74)
        XCTAssertEqual(HITLibrary.categories.count, 17)
        XCTAssertEqual(Set(HITLibrary.all.map(\.id)).count, 74, "no prescription twice")
        XCTAssertEqual(HITLibrary.all.map(\.code).removingDuplicates(), HITLibrary.categories, "rows keep the workbook's order")
        for template in HITLibrary.all {
            XCTAssertFalse(template.methods.isEmpty, template.id)
            XCTAssertGreaterThan(template.workSeconds, 0, template.id)
            XCTAssertTrue(template.restSeconds != nil || template.restGuide != nil, template.id)
        }
        XCTAssertEqual(HITLibrary.templates(in: "I-SIT").count, 4)
        XCTAssertEqual(HITLibrary.templates(in: "Tempo").count, 6)
    }

    func testTheFirstAndLastRowsReadAsPrinted() {
        let first = template("I-PLI", "1':2'")
        XCTAssertEqual(first.workSeconds, 60)
        XCTAssertEqual(first.mas, D(from: 100, to: 110))
        XCTAssertEqual(first.ift, D(from: 85, to: 95))
        XCTAssertEqual(first.asr, D(from: 0, to: 10))
        XCTAssertEqual(first.restSeconds, 120)
        XCTAssertEqual(first.restKind, .passive)

        let last = template("IR", "30sec")
        XCTAssertEqual(last.workSeconds, 30)
        XCTAssertNil(last.ift)
        XCTAssertNil(last.asr)
        XCTAssertEqual(last.defaultReps, 6, "ten minutes of 30:60 is six repetitions")

        let active = template("E-ASI", "20:10")
        XCTAssertEqual(active.restKind, .active)
        XCTAssertEqual(active.restIFT, D(from: 40, to: 50))
        XCTAssertEqual(active.restMAS, D(from: 50, to: 60))

        let allOut = template("I-SIT", "15sec")
        XCTAssertNil(allOut.mas)
        XCTAssertNil(allOut.ift)
        XCTAssertEqual(allOut.methods, [.asr])
        XCTAssertNil(allOut.restSeconds)
        XCTAssertEqual(allOut.restGuide, ">2min")
        XCTAssertEqual(allOut.defaultRestSeconds, 125)
        XCTAssertEqual(template("RST", "2sec").defaultRestSeconds, 19.5)
        XCTAssertEqual(template("E-SIT", "20sec").defaultRestSeconds, 115)
        XCTAssertEqual(template("IR", "10sec").asr, D(from: 0, to: 10))
    }

    func testVolumeSetsAndRestReadFromThePrintedText() {
        let long = template("N-PLI", "2':2'")
        XCTAssertEqual(long.repsRange, 6...10)
        XCTAssertNil(long.minutesRange)
        XCTAssertEqual(long.setsRange, 1...2)
        XCTAssertEqual(long.setRestRange, 4...6)
        XCTAssertEqual(long.defaultReps, 6)
        XCTAssertEqual(long.defaultSets, 1)
        XCTAssertEqual(long.defaultSetRest, 240)

        let short = template("N-PSI", "15:15")
        XCTAssertNil(short.repsRange)
        XCTAssertEqual(short.minutesRange, 4...8)
        XCTAssertEqual(short.defaultReps, 8, "four minutes of 15:15 is eight repetitions")
        XCTAssertEqual(short.setsRange, 2...6)
        XCTAssertEqual(template("E-PSI", "15:07").defaultReps, 10)

        let sprint = template("E-SIT", "15sec")
        XCTAssertEqual(sprint.repsRange, 5...12)
        XCTAssertEqual(sprint.defaultReps, 5)
        XCTAssertEqual(sprint.setRestRange, 4...6)
        XCTAssertEqual(template("Tempo", "10:30").minutesRange, 10...15)
    }

    // MARK: Prescribing — the workbook's own example row

    func testVelocityIsTheMarkerAtTheIntensity() {
        // HIT Builder, row 3: MSS 10.26, MAS 5.28, IFT 6.336, E-ASI 20:10 prescribed with IFT at 75–85 %.
        let markers = HITMarkers(mas: 5.28, mss: 10.26, vift: 6.336)
        XCTAssertEqual(HITEngine.velocity(for: .ift, markers: markers, intensityPercent: 75) ?? 0, 4.752, accuracy: 1e-9)
        XCTAssertEqual(HITEngine.velocity(for: .ift, markers: markers, intensityPercent: 85) ?? 0, 5.3856, accuracy: 1e-9)
        XCTAssertEqual(HITEngine.velocity(for: .mas, markers: markers, intensityPercent: 90) ?? 0, 4.752, accuracy: 1e-9)
        XCTAssertEqual(HITEngine.velocity(for: .asr, markers: markers, intensityPercent: 50) ?? 0, 7.77, accuracy: 1e-9)
    }

    func testShuttleDistanceIsTheRunningTimeLeftAtThatSpeed() {
        // The same row: 20 s of work, no losses, one shuttle, at 4.752 and at 5.3856 m/s.
        XCTAssertEqual(HITEngine.shuttleDistance(workSeconds: 20, velocity: 4.752, shuttles: 1, startLoss: 0, turnLoss: 0), 95)
        XCTAssertEqual(HITEngine.shuttleDistance(workSeconds: 20, velocity: 5.3856, shuttles: 1, startLoss: 0, turnLoss: 0), 108)
        // Two shuttles cost a start and a turn: (15 − 1 − 1) × 5 / 2 = 32.5, rounded away from zero.
        XCTAssertEqual(HITEngine.shuttleDistance(workSeconds: 15, velocity: 5, shuttles: 2, startLoss: 1, turnLoss: 1), 33)
        XCTAssertEqual(HITEngine.shuttleDistance(workSeconds: 5, velocity: 5, shuttles: 1, startLoss: 9, turnLoss: 0), 0)
    }

    func testOnlyAthletesWithWhatTheMethodNeedsArePlanned() {
        let full = UUID(), noVift = UUID(), nothing = UUID()
        let athletes = [(id: full, markers: HITMarkers(mas: 4.44, mss: 7.3, vift: 5.62)),
                        (id: noVift, markers: HITMarkers(mas: 4.0, mss: nil, vift: nil)),
                        (id: nothing, markers: HITMarkers(mas: nil, mss: nil, vift: nil))]

        let result = HITEngine.plans(athletes: athletes, method: .ift, intensityPercent: 95,
                                     workSeconds: 15, shuttles: 1, startLoss: 0, turnLoss: 0)

        XCTAssertEqual(result.plans.map(\.athleteID), [full])
        XCTAssertEqual(result.plans[0].distance, 80, "5.62 × 95 % × 15 s = 80.1 m")
        XCTAssertEqual(result.missing, [noVift, nothing])
    }

    // MARK: Grouping

    func testLanesAreCountedFromTheLongestDistance() {
        // The workbook's own grouping: 95 m to 64 m at 7.5 % makes four lanes 7.75 m wide.
        XCTAssertEqual(HITEngine.groupCount(maxDistance: 95, minDistance: 64, allowedDiff: 0.075), 4)
        XCTAssertEqual(HITEngine.groupCount(maxDistance: 100, minDistance: 101, allowedDiff: 0.075), 1)
        XCTAssertEqual(HITEngine.groupCount(maxDistance: 100, minDistance: 100, allowedDiff: 0.075), 1)
        XCTAssertEqual(HITEngine.groupCount(maxDistance: 100, minDistance: 98, allowedDiff: 0), 1)
    }

    func testEachLaneRunsTheMeanOfItsAthletesToTheMetre() {
        let ids = (0..<8).map { _ in UUID() }
        let plans = zip(ids, [95, 92, 90, 88, 80, 76, 70, 64]).map { plan($0.0, $0.1) }

        let lanes = HITEngine.groups(for: plans, allowedDiff: 0.075)

        XCTAssertEqual(lanes.map(\.letter), ["A", "B", "C", "D"])
        XCTAssertEqual(lanes.map(\.target), [91, 80, 76, 67])
        XCTAssertEqual(lanes.map { $0.members.map(\.distance) }, [[95, 92, 90, 88], [80], [76], [70, 64]])
        XCTAssertEqual(lanes[0].maxDeviation, 4.0 / 95, accuracy: 1e-9)
        XCTAssertEqual(lanes[3].maxDeviation, 3.0 / 64, accuracy: 1e-9)
    }

    func testEachAthleteIsWithinTheSelectedToleranceAfterRounding() {
        let runners = [100, 100, 100, 100, 88].map { plan(UUID(), $0) }
        let lanes = HITEngine.groups(for: runners, allowedDiff: 0.075)
        XCTAssertEqual(lanes.map(\.target), [100, 88])
        XCTAssertTrue(lanes.allSatisfy { $0.maxDeviation <= 0.075 })
        XCTAssertEqual(Set(lanes.flatMap(\.members)), Set(runners))
    }

    func testAnEmptyBandGetsNoLaneAndACloseSquadSharesOne() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let spread = HITEngine.groups(for: [plan(a, 64), plan(b, 95), plan(c, 95), plan(d, 95)], allowedDiff: 0.075)
        XCTAssertEqual(spread.map(\.letter), ["A", "B"], "two lanes, lettered in order")
        XCTAssertEqual(spread.map(\.target), [95, 64])

        let close = HITEngine.groups(for: [plan(a, 100), plan(b, 101)], allowedDiff: 0.075)
        XCTAssertEqual(close.count, 1)
        XCTAssertEqual(close[0].target, 101, "the mean 100.5 rounds away from zero")

        XCTAssertTrue(HITEngine.groups(for: [], allowedDiff: 0.075).isEmpty)
        XCTAssertEqual(HITGroup(index: 27, target: 50, members: []).letter, "B2", "lane identifiers must remain unique after Z")
    }

    // MARK: Markers

    func testAnAthleteWithOnlyTheThirtyFifteenIsGivenAnEstimatedMAS() {
        let onlyIft = HITMarkers(mas: nil, mss: nil, vift: 5.62)
        XCTAssertEqual(onlyIft.effectiveMAS ?? 0, 5.62 / 1.2, accuracy: 1e-9)
        XCTAssertTrue(onlyIft.masIsEstimated)
        XCTAssertTrue(onlyIft.supports(.mas))
        XCTAssertTrue(onlyIft.supports(.ift))
        XCTAssertFalse(onlyIft.supports(.asr), "no sprint speed, no anaerobic reserve")
        XCTAssertEqual(onlyIft.missing(for: .asr), .mss)
        XCTAssertEqual(onlyIft.missing(for: .ift), nil)
        XCTAssertEqual(onlyIft.missing(for: .mas), nil)

        let slowSprint = HITMarkers(mas: 4.4, mss: 4.0, vift: nil)
        XCTAssertFalse(slowSprint.supports(.asr), "a sprint speed below the aerobic one is a typo, not a reserve")
        XCTAssertEqual(slowSprint.missing(for: .asr), .mss)
        XCTAssertEqual(HITMarkers(mas: nil, mss: nil, vift: nil).missing(for: .asr), .mas)
        XCTAssertEqual(HITMarkers(mas: nil, mss: nil, vift: nil).missing(for: .mas), .mas)
        XCTAssertEqual(HITMarker.vift.title, "VIFT")
        XCTAssertEqual(HITMarker.mss.title, "MSS")
    }

    func testASittingMarksTheAthletesWithWhatItMeasured() {
        let a = UUID(), b = UUID(), c = UUID()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let beep = { (kmh: Double) in
            FieldTestResult(kind: .srbt28m, athleteID: a, date: base, score: FieldTestScore(
                completedSegments: 20, completedStages: 10, distance: 500, levelShuttle: nil, finalSpeedKmh: kmh, vo2maxEstimate: nil))
        }
        var old = beep(15)
        old.date = base
        var new = beep(16)
        new.date = base.addingTimeInterval(86_400)
        let ift = FieldTestResult(kind: .ift28m, athleteID: b, date: base, score: FieldTestScore(
            completedSegments: 20, completedStages: 20, distance: 1600, levelShuttle: nil, finalSpeedKmh: 18, vo2maxEstimate: nil))
        let yoyo = FieldTestResult(kind: .yoyoIR1, athleteID: c, date: base, score: FieldTestScore(
            completedSegments: 70, completedStages: 19, distance: 2800, levelShuttle: "21.3", finalSpeedKmh: nil, vo2maxEstimate: 60))

        let updated = FieldTestMarker.applying([new, yoyo, old, ift], to: [Athlete(id: a, name: "A", mss: 7), Athlete(id: b, name: "B", mas: 3), Athlete(id: c, name: "C")])

        XCTAssertEqual(updated[0].mas ?? 0, 16.0 / 3.6, accuracy: 1e-9, "the newest sitting wins")
        XCTAssertEqual(updated[0].mss, 7, "a speed the sitting did not measure is left alone")
        XCTAssertEqual(updated[1].vift ?? 0, 5, accuracy: 1e-9)
        XCTAssertEqual(updated[1].mas, 3)
        XCTAssertNil(updated[2].mas, "a Yo-Yo is not turned into a speed")
    }

    // MARK: Calculating markers — the workbook's "Calculate MAS and MSS" examples

    func testMarkersComeOutAsTheyDoInTheWorkbook() throws {
        // #5: 1500 m in 5:00.
        XCTAssertEqual(HITCalculator.mas(timeTrialMetres: 1500, seconds: 300) ?? 0, 4.7075, accuracy: 1e-9)
        // #4: 40 m in 5.10 s; the prediction range widens with τ.
        XCTAssertEqual(HITCalculator.mss(sprintMetres: 40, seconds: 5.1) ?? 0, 9.23569, accuracy: 1e-4)
        XCTAssertEqual(HITCalculator.mss(sprintMetres: 40, seconds: 5.1, tau: 0.65) ?? 0, 8.99, accuracy: 0.01)
        XCTAssertEqual(HITCalculator.mss(sprintMetres: 40, seconds: 5.1, tau: 0.85) ?? 0, 9.41, accuracy: 0.01)
        // #3: MAS 4.1, 100 m in 12 s with a 1 s start loss.
        XCTAssertEqual(HITCalculator.mss(mas: 4.1, sprintMetres: 100, seconds: 12, startLoss: 1) ?? 0, 9.85816, accuracy: 1e-4)
        // #2: 100 m in 12 s and 400 m in 60 s.
        let pair = try XCTUnwrap(HITCalculator.markers(firstSprintMetres: 100, seconds: 12, secondSprintMetres: 400, seconds: 60))
        XCTAssertEqual(pair.mas, 4.74295, accuracy: 1e-4)
        XCTAssertEqual(pair.mss, 8.93948, accuracy: 1e-4)
        // #6: VO₂max = 3.5 × MAS in km/h.
        XCTAssertEqual(HITCalculator.vo2max(mas: 4.4), 55.44, accuracy: 1e-9)

        XCTAssertNil(HITCalculator.mas(timeTrialMetres: 1500, seconds: 0))
        XCTAssertNil(HITCalculator.mss(sprintMetres: 40, seconds: 5.1, reactionLoss: 6))
        XCTAssertNil(HITCalculator.markers(firstSprintMetres: 100, seconds: 12, secondSprintMetres: 400, seconds: 12))
    }

    func testMarkerInputsRespectTheSelectedTestAndRejectInvalidResults() {
        for distance in ["1199", "2201", "NaN"] {
            XCTAssertNil(HITCalculatorEntry(distance: distance, minutes: "5").speed(for: .mas))
        }
        for seconds in ["-1", "abc", "inf"] {
            XCTAssertNil(HITCalculatorEntry(distance: "1500", minutes: "5", seconds: seconds).speed(for: .mas))
        }
        for distance in ["9", "41", "100"] {
            XCTAssertNil(HITCalculatorEntry(distance: distance, seconds: "5.1").sprintRange())
        }
        XCTAssertNil(HITCalculatorEntry(distance: "40", seconds: "NaN").sprintRange())
        XCTAssertNil(HITCalculator.mss(mas: 5, sprintMetres: 100, seconds: 30))
        XCTAssertNil(HITCalculator.markers(firstSprintMetres: 100, seconds: 12, secondSprintMetres: 100, seconds: 16))
    }

    func testTheCalculatorReadsItsBoxesTheWayEachTestNeeds() {
        // A time trial of exactly five minutes has no seconds to speak of.
        let trial = HITCalculatorEntry(distance: "1500", minutes: "5", seconds: "0")
        XCTAssertEqual(trial.speed(for: .mas) ?? 0, 4.7075, accuracy: 1e-9)
        XCTAssertEqual(HITCalculatorEntry(distance: "1500", minutes: "", seconds: "300").speed(for: .mas) ?? 0, 4.7075, accuracy: 1e-9)
        XCTAssertNil(HITCalculatorEntry(distance: "1500", minutes: "0", seconds: "0").speed(for: .mas))
        XCTAssertNil(HITCalculatorEntry(distance: "", minutes: "5", seconds: "").speed(for: .mas), "no distance, no test")
        XCTAssertNil(HITCalculatorEntry(distance: "abc", minutes: "5", seconds: "").speed(for: .mas))

        // A sprint needs seconds with a decimal, and gives a range too.
        let sprint = HITCalculatorEntry(distance: "40", seconds: "5.1")
        XCTAssertEqual(sprint.speed(for: .mss) ?? 0, 9.23569, accuracy: 1e-4)
        XCTAssertEqual(sprint.sprintRange()?.lowerBound ?? 0, 8.99, accuracy: 0.01)
        XCTAssertEqual(sprint.sprintRange()?.upperBound ?? 0, 9.41, accuracy: 0.01)
        XCTAssertNil(HITCalculatorEntry(distance: "40", seconds: "0").speed(for: .mss))
        XCTAssertNil(HITCalculatorEntry(distance: "40", minutes: "5", seconds: "").speed(for: .mss), "minutes are not a sprint")

        // The long sprint builds on a MAS that has to be there.
        let long = HITCalculatorEntry(distance: "100", seconds: "12", startLoss: 1)
        XCTAssertNil(long.speed(for: .mss, sprint: .longSprint, knownMAS: nil))
        XCTAssertEqual(long.speed(for: .mss, sprint: .longSprint, knownMAS: 4.1) ?? 0, 9.85816, accuracy: 1e-4)
    }

    // MARK: Lanes into the interval training

    @MainActor
    func testInvalidShuttleDistanceCannotCreateAZeroMetreLane() {
        for speed in [0.1, Double.greatestFiniteMagnitude, 1e15] {
            let distance = HITEngine.shuttleDistance(workSeconds: 2, velocity: speed, shuttles: 1, startLoss: 0, turnLoss: 0)
            XCTAssertEqual(distance, 0)
            let plan = HITAthletePlan(athleteID: UUID(), velocity: speed, distance: distance)
            XCTAssertTrue(HITEngine.groups(for: [plan], allowedDiff: 0.1).isEmpty)
        }
        XCTAssertEqual(HITPlanBuilder.clock(67.25), "1:07.25")
    }

    @MainActor
    func testHalfSecondRecoverySurvivesGenerationAndReload() throws {
        let id = UUID()
        let lanes = HITEngine.groups(for: [plan(id, 80)], allowedDiff: 0.075)
        let training = HITPlanBuilder.training(lanes: lanes, template: template("E-PSI", "15:07"),
                                               names: [id: "A"], reps: 8, sets: 2, setRestSeconds: 90,
                                               restSeconds: 7.5, shuttles: 1)
        let decoded = try JSONDecoder().decode(IntervalTraining.self, from: JSONEncoder().encode(training))
        XCTAssertEqual(decoded.groups.first?.restTimeForRep(2), 7.5)
        XCTAssertEqual(decoded.plannedSessionDuration(), 438.0)
        XCTAssertEqual(HITPlanBuilder.clock(67.5), "1:07.5")
    }

    @MainActor
    func testLanesBecomeOneIntervalGroupEachOnTheSameClock() throws {
        let a = UUID(), b = UUID(), c = UUID()
        let lanes = HITEngine.groups(for: [plan(a, 98), plan(b, 96), plan(c, 70)], allowedDiff: 0.075)
        let template = template("N-PSI", "15:15")
        let training = HITPlanBuilder.training(lanes: lanes, template: template, names: [a: "王强", b: "李明", c: "张伟"],
                                               reps: 8, sets: 2, setRestSeconds: 180, restSeconds: 15, shuttles: 1)

        XCTAssertEqual(training.groups.count, 2)
        let first = training.groups[0]
        XCTAssertEqual(first.name, String(format: "hit_lane_name".localized, "A"))
        XCTAssertEqual(first.runDistance, 97, "the mean of 98 and 96")
        XCTAssertEqual(first.runTime, 15)
        XCTAssertEqual(first.restTime, 15)
        XCTAssertEqual(first.repetitions, 8)
        XCTAssertEqual(first.setCount, 2)
        XCTAssertEqual(first.setRestTime, 180)
        XCTAssertEqual(first.athletes, ["王强", "李明"])
        XCTAssertNil(first.shuttleLength, "a single shuttle needs no cones of its own")
        XCTAssertEqual(training.groups[1].athletes, ["张伟"])
        XCTAssertEqual(first.colorHex, GroupColor.allCases[0].rawValue)
        XCTAssertEqual(training.groups[1].colorHex, GroupColor.allCases[1].rawValue)
        XCTAssertEqual(training.name, HITPlanBuilder.trainingName(for: template, restSeconds: 15))
        // Two sets of eight 15:15, no rest after the last, three minutes between, three to count down.
        XCTAssertEqual(training.plannedSessionDuration(), (8 * 30.0 - 15) * 2 + 180 + 3, accuracy: 1e-9)

        let shuttled = HITPlanBuilder.groups(lanes, template: template, names: [:], reps: 8, sets: 2, setRestSeconds: 180,
                                             restSeconds: 15, shuttles: 2)
        XCTAssertEqual(shuttled[0].runDistance, 194, "two shuttles of 97 m")
        XCTAssertEqual(shuttled[0].shuttleLength, 97)
        XCTAssertEqual(shuttled[0].shuttleCount, 2)
        XCTAssertTrue(shuttled[0].athletes?.isEmpty ?? false)
    }

    @MainActor
    func testNamesFollowTheWorkbooksNotation() {
        XCTAssertEqual(HITPlanBuilder.workRestLabel(workSeconds: 15, restSeconds: 15), "15:15")
        XCTAssertEqual(HITPlanBuilder.workRestLabel(workSeconds: 10, restSeconds: 5), "10:05")
        XCTAssertEqual(HITPlanBuilder.workRestLabel(workSeconds: 15, restSeconds: 7.5), "15:07.5")
        XCTAssertEqual(HITPlanBuilder.workRestLabel(workSeconds: 60, restSeconds: 120), "1:00 / 2:00")
        XCTAssertEqual(HITPlanBuilder.workRestLabel(workSeconds: 90, restSeconds: 45), "1:30 / 0:45")
    }

    @MainActor
    func testTheWorkbooksShorthandIsReadOncePerWord() {
        let sets = "hit_unit_sets".localized, minutes = "hit_unit_min".localized
        let seconds = "hit_unit_sec".localized, reps = "hit_unit_reps".localized
        // "2-6" has no unit of its own; one is supplied, and "sets" is not read again as "set".
        XCTAssertEqual(HITPlanBuilder.describe("2-6", unit: "sets"), "2-6" + sets)
        XCTAssertEqual(HITPlanBuilder.describe("1-2sets"), "1-2" + sets)
        XCTAssertEqual(HITPlanBuilder.describe("2-5 set"), "2-5 " + sets)
        XCTAssertEqual(HITPlanBuilder.describe("10-15 x 1min"), "10-15 × 1" + minutes)
        XCTAssertEqual(HITPlanBuilder.describe("4-8min"), "4-8" + minutes)
        XCTAssertEqual(HITPlanBuilder.describe("5-10 min"), "5-10" + minutes)
        XCTAssertEqual(HITPlanBuilder.describe("8-12 x 90sec"), "8-12 × 90" + seconds)
        XCTAssertEqual(HITPlanBuilder.describe("3-8 reps"), "3-8 " + reps)
        XCTAssertEqual(HITPlanBuilder.describe("2-6", unit: "sets"), "2-6" + sets, "a unit is only added where none is written")
    }

    @MainActor
    func testAGroupSavedBeforeLanesCarriedAthletesStillOpens() throws {
        let legacy = ##"{"id":"11111111-1111-1111-1111-111111111111","name":"A","colorHex":"#FF5733","runDistance":100,"runTime":15,"restTime":45}"##
        let group = try JSONDecoder().decode(IntervalGroup.self, from: Data(legacy.utf8))
        XCTAssertNil(group.athletes)
        XCTAssertNil(group.shuttleLength)
        XCTAssertNil(group.shuttleCount)

        var made = IntervalGroup(name: "A", runDistance: 97, runTime: 15)
        made.athletes = ["王强", "李明"]
        made.shuttleLength = 97
        made.shuttleCount = 2
        let round = try JSONDecoder().decode(IntervalGroup.self, from: JSONEncoder().encode(made))
        XCTAssertEqual(round.athletes, ["王强", "李明"])
        XCTAssertEqual(round.shuttleLength, 97)
        XCTAssertEqual(round.shuttleCount, 2)
    }

    @MainActor
    func testAScaledCopyRunsTheSameDistanceAtAnotherSpeed() throws {
        let group = IntervalGroup(name: "Lane A", runDistance: 97, runTime: 15, restTime: 45, repetitions: 8, setCount: 2, setRestTime: 180,
                                  customRepeats: [IntervalRepeatConfig(runTime: 15, restTime: 45)],
                                  athletes: ["王强"], shuttleLength: 97, shuttleCount: 2)

        let slower = try XCTUnwrap(group.scaledCopy(percent: 90))

        XCTAssertEqual(slower.runDistance, 97, "the same cones")
        XCTAssertEqual(slower.runTime, 17, "15 s at 90 % takes 16.7 s")
        XCTAssertEqual(slower.restTime, 50)
        XCTAssertEqual(slower.setRestTime ?? 0, 200, accuracy: 1e-9)
        XCTAssertEqual(slower.customRepeats?.first?.runTime ?? 0, 15.0 / 0.9, accuracy: 1e-9)
        XCTAssertEqual(slower.name, "Lane A 90%")
        XCTAssertNil(slower.athletes, "another speed means other athletes")
        XCTAssertNotEqual(slower.id, group.id)
        XCTAssertEqual(group.runTime, 15, "the original is untouched")
        XCTAssertEqual(group.scaledCopy(percent: 110)?.runTime, 14)
        XCTAssertNil(group.scaledCopy(percent: 0))
    }

    // MARK: Pasting a roster with speeds

    func testSpeedsOnALineAreMASMSSAndVIFTInThatOrder() {
        let parsed = Athlete.parse("李明 4.44 9.0 5.62\n12 王强 4.90\t8.10\t5.80\n张伟 3.75", existing: [])

        XCTAssertEqual(parsed.athletes.map(\.name), ["李明", "王强", "张伟"])
        XCTAssertEqual(parsed.athletes[0].mas, 4.44)
        XCTAssertEqual(parsed.athletes[0].mss, 9.0)
        XCTAssertEqual(parsed.athletes[0].vift, 5.62)
        XCTAssertEqual(parsed.athletes[1].number, "12")
        XCTAssertEqual(parsed.athletes[1].vift, 5.8)
        XCTAssertEqual(parsed.athletes[2].mas, 3.75)
        XCTAssertNil(parsed.athletes[2].mss)
    }

    func testAHeaderLineSetsTheColumnsSoASheetPastesAsItIs() {
        let text = "Name\tMSS\tMAS\tIFT\nLi Ming\t9.0\t4.44\t5.62\n周杰\t6.9\t3.58\t\n赵磊\t7.2\t4.64\t5.57"
        let parsed = Athlete.parse(text, existing: [])

        XCTAssertEqual(parsed.athletes[0].name, "Li Ming", "a name of two words")
        XCTAssertEqual(parsed.athletes[0].mss, 9.0)
        XCTAssertEqual(parsed.athletes[0].mas, 4.44)
        XCTAssertEqual(parsed.athletes[0].vift, 5.62)
        XCTAssertEqual(parsed.athletes[1].mas, 3.58)
        XCTAssertNil(parsed.athletes[1].vift)
        XCTAssertEqual(parsed.athletes[2].vift, 5.57)

        let chinese = Athlete.parse("姓名 号码 MAS MSS VIFT\n李明 12 4.44 9.0 5.62", existing: []).athletes
        XCTAssertEqual(chinese[0].number, "12")
        XCTAssertEqual(chinese[0].mas, 4.44)
        XCTAssertEqual(chinese[0].vift, 5.62)
    }

    func testANameOnItsOwnIsStillAnAthleteAndAJerseyIsNotASpeed() {
        let parsed = Athlete.parse("MAS\n李明 7\n小 7 7\n李明 12 4.44", existing: [])
        let names = parsed.athletes.map(\.name)

        XCTAssertEqual(names.first, "MAS", "a header has to name a speed and a name column")
        XCTAssertEqual(parsed.athletes[1].number, "7")
        XCTAssertEqual(parsed.athletes[2].label, "7 小 7")
        XCTAssertEqual(parsed.athletes[3].number, "12")
        XCTAssertEqual(parsed.athletes[3].mas, 4.44)
        XCTAssertEqual(parsed.skipped, 0)
    }
}

private extension Array where Element: Equatable {
    func removingDuplicates() -> [Element] {
        reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }
}
