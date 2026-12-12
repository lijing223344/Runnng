import XCTest
@testable import Running

@MainActor
final class WatchTrainingTimelineTests: XCTestCase {
    func testMalformedSyncedGroupsCannotOverflowOrCreateUnboundedTimers() {
        var group = PaceRunGroup()
        group.totalDistance = Int.max
        XCTAssertNil(WatchTrainingTimeline(pace: group, countdown: 3))
        let invalid = IntervalGroup(runDistance: Int.max, repetitions: Int.max)
        XCTAssertNil(WatchTrainingTimeline(interval: invalid, countdown: 3))
        let empty = IntervalGroup(runTime: 0, restTime: 30, repetitions: 2)
        XCTAssertNil(WatchTrainingTimeline(interval: empty, countdown: 3))
    }

    func testRestWarningsFollowDisplayedSecondsWithoutBurst() throws {
        let group = IntervalGroup(runTime: 8, restTime: 10, repetitions: 3, countdownSeconds: 6)
        let clock = try XCTUnwrap(WatchTrainingTimeline(interval: group, countdown: 3))
        XCTAssertEqual(clock.duration, 44)
        for second in 1...6 {
            let boundary = 18 - Double(second)
            let first = clock.reading(at: boundary - 0.05)
            let next = clock.reading(at: boundary + 0.05)
            XCTAssertEqual(next.seconds, second)
            XCTAssertEqual(clock.cue(from: first, to: next), .warning(second))
            XCTAssertNil(clock.cue(from: next, to: clock.reading(at: boundary + 0.1)))
        }
        let early = clock.reading(at: 8.1)
        XCTAssertEqual(clock.cue(from: early, to: clock.reading(at: 16.7)), .warning(2))
        XCTAssertEqual(clock.cue(from: early, to: clock.reading(at: 23.2)), .start(group.startSound))
        let end = clock.reading(at: 300)
        XCTAssertEqual(clock.cue(from: early, to: end), .finish(group.endSound))
        XCTAssertNil(clock.cue(from: end, to: end))
    }

    func testNoRestTransitionsDirectlyToRunEvenAfterManyMissedSteps() throws {
        let group = IntervalGroup(runTime: 2, restTime: 0, repetitions: 200, setCount: 2, setRestTime: 0)
        let clock = try XCTUnwrap(WatchTrainingTimeline(interval: group, countdown: 3))
        let next = clock.reading(at: 2)
        XCTAssertEqual(next.phase, .run)
        XCTAssertEqual(next.rep, 2)
        XCTAssertEqual(clock.cue(from: clock.reading(at: 1.9), to: next), .start(group.startSound))
        XCTAssertEqual(clock.reading(at: 400).set, 2)
        XCTAssertEqual(clock.reading(at: 798.5).rep, 200)
        XCTAssertEqual(clock.reading(at: 800).phase, .complete)
    }

    func testParallelGroupsAreChoicesWithIndependentClocks() throws {
        let groups = [6, 12, 20].map { IntervalGroup(name: String($0), runTime: $0, repetitions: 1) }
        let data = try JSONEncoder().encode(IntervalTraining(groups: groups))
        let choices = WatchTrainingTimeline.choices(for: SavedPlan(trainingType: .intervalTraining, configData: data))
        XCTAssertEqual(choices.map(\.duration), [6, 12, 20])
        var lane = groups[0]
        lane.athletes = ["7 Li"]
        let roster = try JSONEncoder().encode(IntervalTraining(groups: [lane]))
        XCTAssertTrue(WatchTrainingTimeline.choices(for: SavedPlan(trainingType: .intervalTraining, configData: roster)).isEmpty)
    }

    func testCustomPaceCountsSegmentRecoveryAndSkipsZeroSetRest() throws {
        let group = PaceRunGroup(totalDistance: 999, setCount: 2, setRestTime: 0, customSegments: [
            CustomSegment(distance: 100, time: 10, restAfter: 7.5),
            CustomSegment(distance: 50, time: 5, restAfter: 60)
        ])
        let clock = try XCTUnwrap(WatchTrainingTimeline(pace: group, countdown: 3))
        XCTAssertEqual(clock.totalDistance, 300)
        XCTAssertEqual(clock.duration, 45)
        XCTAssertEqual(clock.reading(at: 13.75).fraction, 0.5)
        XCTAssertEqual(clock.reading(at: 17.5).distance, 50)
        XCTAssertEqual(clock.reading(at: 22.5).entry, .start(group.startSound))
        XCTAssertEqual(clock.reading(at: 22.5).set, 2)
    }

    func testSetRestAndPartialFinalSegment() throws {
        let group = PaceRunGroup(totalDistance: 250, segmentDistance: 100, totalTime: 30, setCount: 3, setRestTime: 4)
        let clock = try XCTUnwrap(WatchTrainingTimeline(pace: group, countdown: 3))
        XCTAssertEqual(clock.duration, 98)
        XCTAssertEqual(clock.reading(at: 24).distance, 50)
        XCTAssertEqual(clock.reading(at: 30).phase, .setRest)
        XCTAssertEqual(clock.reading(at: 34).phase, .run)
        XCTAssertEqual(clock.reading(at: 98).phase, .complete)
    }
}
