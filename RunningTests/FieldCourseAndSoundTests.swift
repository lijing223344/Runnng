import AVFoundation
import XCTest
@testable import Running

final class FieldCourseAndSoundTests: XCTestCase {
    @MainActor
    func testPreparedAndOnDemandCuesShareOneBufferPerSound() throws {
        let sound = SoundManager.shared
        sound.prepareCues([.trackStart, .trackStart, .whistleDouble], includingCountdown: true)
        for type in SoundType.allCases {
            let first = try XCTUnwrap(sound.cueBuffer(type), type.rawValue)
            XCTAssertGreaterThan(first.frameLength, 0, type.rawValue)
            XCTAssertEqual(first.format, sound.cueFormat, type.rawValue)
            XCTAssertTrue(first === sound.cueBuffer(type), type.rawValue)
        }
    }

    func testCueBankIsCompleteDistinctAndSafeAtBothMixerRates() throws {
        XCTAssertEqual(Set(SoundType.paletteOrder), Set(SoundType.allCases))
        XCTAssertEqual(SoundType.paletteOrder.count, SoundType.allCases.count)
        XCTAssertEqual(SoundType.synthesizedCases.count, 48)
        for rate in [44_100.0, 48_000.0] {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
            var unique = Set<Data>()
            for type in SoundType.synthesizedCases {
                let data = try JSONEncoder().encode(type)
                XCTAssertEqual(try JSONDecoder().decode(SoundType.self, from: data), type)
                let buffer = try XCTUnwrap(TrainingCueSynthesis.render(type, format: format))
                let channel = try XCTUnwrap(buffer.floatChannelData?[0])
                let frames = Int(buffer.frameLength)
                let samples = UnsafeBufferPointer(start: channel, count: frames)
                XCTAssertTrue(samples.allSatisfy(\.isFinite))
                XCTAssertEqual(samples.first, 0)
                XCTAssertEqual(samples.last, 0)
                let whistle = (SoundType.coachCases + SoundType.arenaCases).contains(type)
                XCTAssertEqual(samples.map(abs).max() ?? 0, whistle ? 0.92 : 0.88, accuracy: 0.001)
                let newPacks = SoundType.gateCases + SoundType.peaCases + SoundType.roundCases + SoundType.reedCases
                    + SoundType.rimCases + SoundType.malletCases + SoundType.glassCases
                if newPacks.contains(type) {
                    let onset = try XCTUnwrap(samples.firstIndex { abs($0) > 0.08 })
                    XCTAssertLessThan(Double(onset) / rate, 0.002, type.rawValue)
                }
                if whistle || newPacks.contains(type) {
                    let rms = sqrt(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(frames))
                    XCTAssertGreaterThan(rms, 0.44, type.rawValue)
                    XCTAssertLessThan(rms, 0.79, type.rawValue)
                }
                XCTAssertLessThanOrEqual(Double(frames) / rate, 0.71)
                XCTAssertTrue(unique.insert(Data(bytes: channel, count: frames * 4)).inserted)
            }
        }
    }

    func testRunnerPlantsWithoutSlidingAndHasAFlightPhaseOnlyWhileRunning() {
        for walking in [true, false] {
            let seconds = walking ? 5.0 : 4.5
            let distance = walking ? 67.0 : 230.0
            func pose(_ fraction: Double) -> RunnerStride {
                RunnerStride(fraction: fraction, seconds: seconds, distance: distance,
                             speed: 16, walking: walking, moving: true)
            }
            var flight = false
            var previous = pose(0)
            for i in 1...1000 {
                let now = pose(Double(i) / 1000)
                if !now.near.planted && !now.far.planted { flight = true }
                for (foot, last) in [(now.near, previous.near), (now.far, previous.far)] {
                    XCTAssertLessThanOrEqual(foot.ankle.y, -1.59)
                    XCTAssertGreaterThan(foot.knee.x, foot.ankle.x / 2 - 0.01)
                    XCTAssertEqual(hypot(foot.knee.x, foot.knee.y - now.hip.y), 11, accuracy: 0.001)
                    if foot.planted && last.planted {
                        XCTAssertEqual(foot.ankle.x - last.ankle.x, -distance / 1000, accuracy: 1e-8)
                    }
                }
                previous = now
            }
            XCTAssertNotEqual(flight, walking)
            XCTAssertTrue(pose(1).near.planted)
        }
    }

    func testRunnerDrivesTheOppositeArmAndSettlesOnlyAtTurns() {
        func pose(_ fraction: Double, turn: Bool = false, launch: Bool = false, active: Bool = true) -> RunnerStride {
            RunnerStride(fraction: fraction, seconds: 0.66, distance: 28, speed: 16, walking: false, moving: active,
                         entry: launch ? .ready : turn ? .turn : .through, exit: turn ? .turn : .through)
        }
        let drive = pose(0.26)
        XCTAssertLessThan(drive.near.knee.x, drive.far.knee.x)
        XCTAssertGreaterThan(drive.near.hand.x, drive.far.hand.x)
        XCTAssertGreaterThan(drive.near.pitch, drive.far.pitch)
        let next = pose(0.76)
        XCTAssertEqual(drive.near.knee.x, next.far.knee.x, accuracy: 0.001)
        XCTAssertEqual(drive.near.hand.y, next.far.hand.y, accuracy: 0.001)
        XCTAssertEqual(pose(0, launch: true).near.ankle, pose(0, active: false).near.ankle)
        XCTAssertEqual(pose(0, launch: true).shoulder, pose(0, active: false).shoulder)
        XCTAssertEqual(pose(1).pivot, 0)
        XCTAssertEqual(pose(1, turn: true).pivot, 1)
        XCTAssertEqual(pose(1, turn: true).hip, pose(0, turn: true).hip)
        XCTAssertEqual(pose(1, turn: true).shoulder.x, 0)
    }

    func testRestCuesDoNotStackOrPlayExpiredSeconds() {
        var cues = TrainingTickAudio()
        cues.playRestCountdownCues(from: 3, to: 2.99, lead: 3)
        XCTAssertNil(cues.warning)
        cues.playRestCountdownCues(from: 3.1, to: 3, lead: 3)
        XCTAssertEqual(cues.warning, 3)
        cues.playRestCountdownCues(from: 2.2, to: 0.6, lead: 3)
        XCTAssertEqual(cues.warning, 1)
        cues.playSound(.trackStart)
        cues.playSound(.trackStart)
        cues.playRestCountdownCues(from: 2.1, to: 1.99, lead: 3)
        XCTAssertNil(cues.warning)
        XCTAssertEqual(cues.sounds, [.trackStart])
        var expired = TrainingTickAudio()
        expired.playRestCountdownCues(from: 1.1, to: 0, lead: 3)
        XCTAssertNil(expired.warning)
    }

    func testClassicAndDirectionalYoYoHaveDifferentAttacksAndTheSameClock() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let classic = FieldTestTones.make(format: format, family: .yoyo, classicYoYo: true)
        let directional = FieldTestTones.make(format: format, family: .yoyo)
        XCTAssertEqual(classic[.levelStart]?.frameLength, 14_400)
        XCTAssertEqual(classic[.stageEnd]?.frameLength, 6_720)
        XCTAssertEqual(directional[.levelStart]?.frameLength, 12_000)
        XCTAssertEqual(directional[.stageEnd]?.frameLength, 12_000)
        for (kind, shuttles, recovery) in [(FieldTestKind.yoyoIR1, 91, 5.0), (.yoyoIR2, 67, 5),
                                          (.yoyoIE1, 114, 2.5), (.yoyoIE2, 114, 2.5)] {
            let test = FieldTestProtocol.of(kind)
            XCTAssertEqual(test.segments.count, shuttles)
            for (index, run) in test.segments.enumerated() {
                let turn = run.startTime + (try XCTUnwrap(run.turnOffset))
                XCTAssertEqual(position(test, run.startTime), 0, accuracy: 1e-8)
                XCTAssertEqual(position(test, turn), 1, accuracy: 1e-8)
                XCTAssertEqual(position(test, run.endTime), 0, accuracy: 1e-8)
                if index + 1 < shuttles {
                    XCTAssertEqual(position(test, run.endTime + run.rest / 2) * 20, -recovery, accuracy: 1e-8)
                    XCTAssertEqual(run.rest, recovery * 2, accuracy: 1e-9)
                }
            }
        }
    }

    func testRecordedIFTOnsetsAndEveryLineCrossing() throws {
        let versions: [(FieldTestKind, Int, Double, Double)] = [
            (.ift28m, 332, 1557.675, 25), (.ift28m10, 308, 1377.907, 25),
            (.ift40m, 254, 1516.241, 24.5), (.ift40m10, 234, 1336.289, 24.5)
        ]
        for (kind, count, end, peak) in versions {
            let test = FieldTestProtocol.of(kind)
            let tones = test.cues.filter { $0.time <= test.endTime && FieldTestTone.tone(for: $0) != nil }
            XCTAssertEqual(tones.count, count)
            XCTAssertEqual(test.endTime, end, accuracy: 0.002)
            XCTAssertEqual(test.score(completedSegments: test.segments.count).finalSpeedKmh, peak)
            let calls = test.cues.compactMap { cue -> FieldTestIFTTable.Line? in
                if case .speech(.line(let line)) = cue.kind { return line }
                return nil
            }
            XCTAssertEqual(calls, test.stages.dropFirst().compactMap(\.startLine))
            for (i, run) in test.segments.enumerated() {
                let line = try XCTUnwrap(run.stage.startLine)
                var last = position(test, run.startTime)
                XCTAssertEqual(last, line == .a ? 0 : (line == .b ? 0.5 : 1), accuracy: 1e-8)
                if i > 0 {
                    XCTAssertEqual(position(test, run.startTime - 1e-6), last, accuracy: 1e-6)
                    let previousEnd = test.segments[i - 1].endTime
                    XCTAssertLessThanOrEqual(abs(position(test, previousEnd) - last), 0.5 + 1e-6)
                }
                let departure = FieldTestCourse.location(in: test, at: test.progress(at: run.startTime))
                XCTAssertEqual(departure.entry, .ready)
                for delta in run.stage.lineTimes {
                    let t = run.startTime + delta
                    let approach = FieldTestCourse.location(in: test, at: test.progress(at: t - 1e-6))
                    let leave = FieldTestCourse.location(in: test, at: test.progress(at: t))
                    XCTAssertEqual(approach.exit, approach.target == 0.5 ? .through : .turn)
                    if t < run.endTime - 1e-6 { XCTAssertEqual(leave.entry, approach.exit) }
                    let now = position(test, run.startTime + delta)
                    XCTAssertEqual(abs(now - last), 0.5, accuracy: 1e-8)
                    last = now
                }
            }
        }
        let small = FieldTestProtocol.of(.ift28m10)
        XCTAssertEqual(position(small, 0), 0.5)
        XCTAssertEqual(position(small, 5.966), 1, accuracy: 0.001)
        let final = try XCTUnwrap(small.segments.last)
        XCTAssertEqual(final.stage.lineTimes.count, 11)
        XCTAssertEqual(final.stage.lineTimes.last ?? 0, 28.1, accuracy: 0.001)
    }

    func testContinuousBeepChangesEndsAcrossLevels() {
        XCTAssertEqual(FieldTestTone.beep.notes(for: .shuttleBeep).first?.frequency, 463.2)
        XCTAssertEqual(FieldTestTone.levelStart.length(for: .shuttleBeep), 0.715)
        for kind in FieldTestKind.allCases where kind.family == .shuttleBeep {
            let test = FieldTestProtocol.of(kind)
            for (i, run) in test.segments.enumerated() {
                XCTAssertEqual(position(test, run.startTime), Double(i % 2), accuracy: 1e-8)
                XCTAssertEqual(position(test, run.endTime), Double(1 - i % 2), accuracy: 1e-8)
            }
        }
    }

    private func position(_ test: FieldTestProtocol, _ time: TimeInterval) -> Double {
        FieldTestCourse.location(in: test, at: test.progress(at: time)).position
    }
}
