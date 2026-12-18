import XCTest
@testable import Running

@MainActor
final class WatchTrainingTimelineTests: XCTestCase {
    func testWakeupsLandOnPlanBoundariesEvenAfterLateUpdatesAndResumes() throws {
        typealias Timeline = WatchTrainingTimeline
        XCTAssertEqual(Timeline.nextUpdate(afterRemaining: 4, showingProgress: false), 1)
        XCTAssertEqual(Timeline.nextUpdate(afterRemaining: 3.842, showingProgress: false), 0.842, accuracy: 1e-9)
        XCTAssertEqual(Timeline.nextUpdate(afterRemaining: 8.07, showingProgress: true), 0.07, accuracy: 1e-9)
        XCTAssertEqual(Timeline.nextUpdate(afterRemaining: 0.12, showingProgress: true), 0.12, accuracy: 1e-9)
        XCTAssertEqual(Timeline.nextUpdate(afterRemaining: 7.9, showingProgress: true), 0.2)
        XCTAssertGreaterThan(Timeline.nextUpdate(afterRemaining: 0.0001, showingProgress: true), 0)
        let group = IntervalGroup(runTime: 2, restTime: 4, repetitions: 2)
        XCTAssertEqual(try XCTUnwrap(Timeline(interval: group, countdown: 0)).firstCue, .start(group.startSound))
        XCTAssertEqual(try XCTUnwrap(Timeline(interval: group, countdown: 5)).firstCue, .countdown(nil))
    }

    func testDelayedCallbackOnlyPlaysTheCurrentUnexpiredEvent() throws {
        // Replay the 400 m model run during a plan refresh. A 0.843 s gap
        // crossed the second split at 13.8852 s by just 0.285 s.
        let group = PaceRunGroup(totalDistance: 150, customSegments: [
            CustomSegment(distance: 50, time: 7.6437, restAfter: 0),
            CustomSegment(distance: 50, time: 6.2415, restAfter: 0),
            CustomSegment(distance: 50, time: 6.4866, restAfter: 0)
        ])
        let pace = try XCTUnwrap(WatchTrainingTimeline(pace: group, countdown: 3))
        let before = pace.reading(at: 13.326573)
        let split = pace.reading(at: 14.170016)
        XCTAssertEqual(pace.liveCue(from: before, to: split), .split(group.segmentSound))
        XCTAssertNil(pace.liveCue(from: split, to: pace.reading(at: 14.2)))
        XCTAssertNil(pace.liveCue(from: before, to: pace.reading(at: 14.4)))
        XCTAssertEqual(pace.liveCue(from: split, to: pace.reading(at: pace.duration + 0.1)), .finish(group.endSound))
        XCTAssertNil(pace.liveCue(from: before, to: pace.reading(at: pace.duration + 5)))

        let interval = IntervalGroup(runTime: 8, restTime: 10, repetitions: 2, countdownSeconds: 3)
        let clock = try XCTUnwrap(WatchTrainingTimeline(interval: interval, countdown: 3))
        let rest = clock.reading(at: 12)
        XCTAssertEqual(clock.liveCue(from: rest, to: clock.reading(at: 16.2)), .warning(2))
        XCTAssertNil(clock.liveCue(from: rest, to: clock.reading(at: 16.8)))
        XCTAssertEqual(clock.liveCue(from: rest, to: clock.reading(at: 18.2)), .start(interval.startSound))
    }

    func testNextBeatWarmsOnlyTheUpcomingCueAfterLongSilence() throws {
        let group = IntervalGroup(runTime: 15, restTime: 45, repetitions: 2, countdownSeconds: 3)
        let clock = try XCTUnwrap(WatchTrainingTimeline(interval: group, countdown: 5))
        func upcoming(_ t: Double) -> WatchTrainingTimeline.Cue? {
            clock.nextBeat(after: clock.reading(at: t), at: t)
        }
        XCTAssertNil(upcoming(12))
        XCTAssertEqual(upcoming(14.002), .rest(group.restSound))
        XCTAssertNil(upcoming(14.8))
        XCTAssertNil(upcoming(55))
        XCTAssertEqual(upcoming(56.003), .warning(3))
        XCTAssertEqual(upcoming(57.001), .warning(2))
        XCTAssertEqual(upcoming(58.01), .warning(1))
        XCTAssertEqual(upcoming(59.01), .start(group.startSound))
        XCTAssertEqual(upcoming(74.01), .finish(group.endSound))
        XCTAssertNil(upcoming(75.01))
    }

    func testWakeKeepsOnlyTheCurrentIntervalCueAndSharesItsDeadlineWithAudio() throws {
        let group = IntervalGroup(runTime: 8, restTime: 10, repetitions: 2, countdownSeconds: 3)
        let clock = try XCTUnwrap(WatchTrainingTimeline(interval: group, countdown: 3))
        let awake = clock.reading(at: 0.75)
        XCTAssertEqual(clock.liveCue(from: nil, to: awake), .start(group.startSound))
        XCTAssertEqual(clock.remainingWindow(for: awake.entry, at: awake), 0.25)
        XCTAssertNil(clock.liveCue(from: awake, to: clock.reading(at: 0.8)))
        XCTAssertNil(clock.liveCue(from: nil, to: clock.reading(at: 1)))
        XCTAssertEqual(clock.liveCue(from: awake, to: clock.reading(at: 8.75)), .rest(group.restSound))
        XCTAssertEqual(clock.liveCue(from: awake, to: clock.reading(at: 18.75)), .start(group.startSound))
        XCTAssertEqual(clock.liveCue(from: awake, to: clock.reading(at: 26.75)), .finish(group.endSound))
        XCTAssertNil(clock.liveCue(from: awake, to: clock.reading(at: 27)))
        let short = try XCTUnwrap(WatchTrainingTimeline(interval: IntervalGroup(runTime: 1), countdown: 3))
        XCTAssertNil(short.liveCue(from: nil, to: short.reading(at: 0.75)))
    }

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

    func testPreviewAndLivePaceRoundOnceAtTheMinuteBoundary() {
        XCTAssertEqual(TrainingIntensity.pacePerKilometre(seconds: 35.96, metres: 100), "6:00")
        XCTAssertEqual(TrainingIntensity.pacePerKilometre(seconds: 15 / 0.9, metres: 100), "2:47")
        XCTAssertEqual(TrainingIntensity.pacePerKilometre(seconds: 6, metres: 50), "2:00")
        XCTAssertEqual(TrainingIntensity.pacePerKilometre(seconds: 6, metres: 0), "--")
        XCTAssertNil(TrainingIntensity.parsePercent("inf"))
        XCTAssertTrue(TrainingIntensity.durationText(15.07).hasPrefix("15.07"))
        XCTAssertEqual(TrainingIntensity.durationText(59.999), "1'00\"")
    }

    func testPaceSplitTimesIgnoreOldEqualTimeCacheAndKeepCustomTimes() throws {
        var group = PaceRunGroup(totalDistance: 250, segmentDistance: 100, totalTime: 30)
        group.segmentTime = 10
        let plan = try JSONDecoder().decode(PaceRunGroup.self, from: JSONEncoder().encode(group))
        XCTAssertEqual(plan.segmentTime, 12)
        XCTAssertEqual((0..<3).map(plan.timeForSegment), [12, 12, 6])
        group.customSegments = [.init(distance: 100, time: 11), .init(distance: 150, time: 19)]
        XCTAssertEqual((0..<2).map(group.timeForSegment), [11, 19])
        let metric = PaceRunGroup(totalDistance: 1500, segmentDistance: 200, totalTime: 300)
        XCTAssertEqual(metric.timeForSegment(7), 20)
        XCTAssertEqual((0..<8).map(metric.timeForSegment).reduce(0, +), 300)
    }

    func testFractionalIntervalAndRecoverySurviveSyncWithoutRoundingDrift() throws {
        var group = IntervalGroup(runTime: 15, restTime: 10, repetitions: 6)
        let copy = try XCTUnwrap(group.scaledCopy(percent: 90))
        let duration = (6 * 15.0 + 5 * 10.0) / 0.9
        XCTAssertEqual(copy.totalPlannedDuration(), duration, accuracy: 1e-8)
        group.setUniformRun(seconds: 15.0 / 0.9)
        let synced = try JSONDecoder().decode(IntervalGroup.self, from: JSONEncoder().encode(group))
        XCTAssertEqual(synced.runTime, 17)
        XCTAssertEqual(synced.runTimeForRep(0), 15.0 / 0.9, accuracy: 1e-9)
        let clock = try XCTUnwrap(WatchTrainingTimeline(interval: synced, countdown: 3))
        XCTAssertEqual(clock.duration, 150, accuracy: 1e-8)
        XCTAssertEqual(clock.reading(at: 16.6).phase, .run)
        XCTAssertNotEqual(clock.reading(at: 16.7).phase, .run)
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

extension WatchTrainingTimelineTests {
    func testTransferredQuickIntervalKeepsZeroPreparationAndSetBreaks() throws {
        let timer = QuickInterval(work: 4, rest: 2, rounds: 2, sets: 2, setRest: 3, prepare: 0)
        let saved = SavedPlan(trainingType: .intervalTraining, configData: try JSONEncoder().encode(timer.training))
        let timeline = try XCTUnwrap(WatchTrainingTimeline.choices(for: saved).first)
        XCTAssertEqual(timeline.countdown, 0)
        XCTAssertEqual(Data(timeline.recordSnapshot(for: saved).utf8), saved.configData)
        XCTAssertEqual(timeline.duration, 23)
        XCTAssertEqual(timeline.reading(at: 10).phase, .setRest)
        XCTAssertEqual(timeline.reading(at: 13).set, 2)
        XCTAssertEqual(timeline.reading(at: 23).phase, .complete)
    }
}

extension WatchTrainingTimelineTests {
    func testQuickTimerCountsEveryPreparationSecondButOnlyLastThreeOfRecovery() throws {
        for seconds in [0, 1, 3, 5, 6, 60] {
            let timer = QuickInterval(work: 8, rest: 6, rounds: 2, prepare: seconds)
            let phone = try XCTUnwrap(QuickIntervalSchedule(timer))
            let plan = SavedPlan(trainingType: .intervalTraining, configData: try JSONEncoder().encode(timer.training))
            let watch = try XCTUnwrap(WatchTrainingTimeline.choices(for: plan).first)
            let preparation = (-seconds..<0).map { Double($0) }
            XCTAssertEqual(phone.signals.map(\.time), preparation + [0, 8, 11, 12, 13, 14, 22])
            XCTAssertNil(watch.preparationCue(seconds + 1))
            XCTAssertNil(watch.preparationCue(0))
            for beat in 0..<seconds {
                XCTAssertEqual(watch.preparationCue(seconds - beat), .countdown(timer.sounds[1]))
            }
            XCTAssertEqual(watch.firstCue, seconds == 0 ? .start(timer.sounds[0]) : .countdown(timer.sounds[1]))
        }
    }

    func testEveryQuickPackMatchesPhoneFromPreparationToFinish() throws {
        for pack in SoundType.sets {
            let timer = QuickInterval(work: 4, rest: 5, rounds: 2, sets: 2, setRest: 2,
                                      prepare: 6, pack: pack.title)
            let phone = try XCTUnwrap(QuickIntervalSchedule(timer))
            let plan = SavedPlan(trainingType: .intervalTraining, configData: try JSONEncoder().encode(timer.training))
            let watch = try XCTUnwrap(WatchTrainingTimeline.choices(for: plan).first)
            XCTAssertEqual(watch.previewCue, .start(pack.sounds[0]))
            var previous: WatchTrainingTimeline.Reading?
            var signals: [QuickIntervalSchedule.Signal] = []
            for second in -timer.prepare...Int(watch.duration) {
                let cue: WatchTrainingTimeline.Cue?
                if second < 0 {
                    cue = watch.preparationCue(-second)
                } else {
                    let state = watch.reading(at: Double(second))
                    cue = watch.cue(from: previous, to: state)
                    previous = state
                }
                guard let cue else { continue }
                switch cue {
                case .countdown(let sound?), .start(let sound), .rest(let sound), .finish(let sound):
                    signals.append(.init(time: Double(second), sound: sound))
                default:
                    XCTFail("Unexpected cue for \(pack.title): \(cue)")
                }
            }
            XCTAssertEqual(signals, phone.signals, pack.title)
        }
    }

    func testRunningPlansKeepFirstBeepAndCustomSoundsAcrossSetBreaks() throws {
        let group = IntervalGroup(runTime: 2, restTime: 4, repetitions: 2, countdownSeconds: 3,
                                  setCount: 2, setRestTime: 5, startSound: .malletStart,
                                  restSound: .glassRest, endSound: .roundFinish)
        let timeline = try XCTUnwrap(WatchTrainingTimeline(interval: group, countdown: 5))
        XCTAssertEqual(timeline.preparationCue(5), .countdown(nil))
        XCTAssertNil(timeline.preparationCue(0))
        XCTAssertEqual(timeline.previewCue, .start(.malletStart))
        XCTAssertEqual(timeline.reading(at: 2).entry, .rest(.glassRest))
        XCTAssertEqual(timeline.reading(at: 8).entry, .rest(.glassRest))
        for s in 1...3 {
            let time = 13 - Double(s)
            XCTAssertEqual(timeline.cue(from: timeline.reading(at: time - 0.1), to: timeline.reading(at: time)), .warning(s))
        }
        XCTAssertEqual(timeline.reading(at: 13).entry, .start(.malletStart))
        XCTAssertEqual(timeline.reading(at: 21).entry, .finish(.roundFinish))
    }
}
