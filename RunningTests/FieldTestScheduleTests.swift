import AVFoundation
import XCTest
@testable import Running

final class FieldTestScheduleTests: XCTestCase {
    private func tone(_ kind: FieldTestCue.Kind, at time: TimeInterval) -> FieldTestCue {
        FieldTestCue(time: time, kind: kind, deadline: nil)
    }

    func testTonesKeepTheirMomentAndEarlierOnesAreLeftOut() {
        let cues = [tone(.beep, at: 0), tone(.beep, at: 7.2), tone(.beep, at: 14.4), tone(.levelStart, at: 24.4)]
        let planned = FieldTestSchedule.plan(cues, from: 10) { _ in 0 }
        XCTAssertEqual(planned.map(\.start), [14.4, 24.4])
        XCTAssertEqual(planned.map(\.cue.kind), [.beep, .levelStart])
    }

    func testACallEndsByItsDeadlineWhenTheWindowIsGenerous() {
        let call = FieldTestCue.speech(.level("15"), from: 50.4, until: 58.5)
        let planned = FieldTestSchedule.plan([call], from: 49) { _ in 1.8 }
        XCTAssertEqual(planned.count, 1)
        XCTAssertEqual(planned[0].start, 56.7, accuracy: 1e-9)
    }

    func testACallStartsAtItsCueWhenItWouldOtherwiseRunLate() {
        // A five-second rest leaves 3.1 s, and this call needs most of it.
        let call = FieldTestCue.speech(.level("15"), from: 50.4, until: 53.5)
        let planned = FieldTestSchedule.plan([call], from: 50) { _ in 4.0 }
        XCTAssertEqual(planned[0].start, 50.4, accuracy: 1e-9)
    }

    func testResumingInsideACallWindowStillEndsItByTheDeadlineAndSkipsPassedCalls() {
        let ahead = FieldTestCue.speech(.level("16"), from: 100, until: 106)
        let passed = FieldTestCue.speech(.level("15"), from: 50, until: 56)
        let planned = FieldTestSchedule.plan([passed, ahead], from: 102) { _ in 2 }
        XCTAssertEqual(planned.map(\.cue.kind), [.speech(.level("16"))])
        XCTAssertEqual(planned[0].start, 104, accuracy: 1e-9)
    }

    func testACallThatWouldRunPastItsDeadlineStartsAsEarlyAsAllowed() {
        // Resuming 0.5 s before the deadline: the call goes out now rather than never.
        let call = FieldTestCue.speech(.speed(15), from: 100, until: 106)
        let planned = FieldTestSchedule.plan([call], from: 105.5) { _ in 2 }
        XCTAssertEqual(planned[0].start, 105.5, accuracy: 1e-9)
    }

    func testEveryToneMapsToOneBufferKind() {
        XCTAssertEqual(FieldTestTone.tone(for: tone(.beep, at: 0)), .beep)
        XCTAssertEqual(FieldTestTone.tone(for: tone(.levelStart, at: 0)), .levelStart)
        XCTAssertEqual(FieldTestTone.tone(for: tone(.stageEnd, at: 0)), .stageEnd)
        XCTAssertEqual(FieldTestTone.tone(for: tone(.finished, at: 0)), .finished)
        XCTAssertEqual(FieldTestTone.tone(for: tone(.countdown(3), at: -3)), .countdown)
        XCTAssertNil(FieldTestTone.tone(for: FieldTestCue.speech(.intro, from: -5, until: -3)))
    }

    func testTonesAreBuiltAtTheirStatedLengthAndPeak() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else {
            return XCTFail("no audio format")
        }
        let buffers = FieldTestTones.make(format: format)
        XCTAssertEqual(buffers.count, FieldTestTone.allCases.count)
        for tone in FieldTestTone.allCases {
            let buffer = buffers[tone]
            XCTAssertNotNil(buffer, "\(tone)")
            let expected = tone.notes.reduce(0) { $0 + $1.duration }
            XCTAssertEqual(Double(buffer?.frameLength ?? 0) / 44_100, expected, accuracy: 0.001, "\(tone)")
            var peak: Float = 0
            if let buffer, let data = buffer.floatChannelData?[0] {
                for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[i])) }
            }
            XCTAssertEqual(peak, 0.9, accuracy: 0.01, "\(tone)")
        }
    }

    func testSpeechTextNamesTheLevelAndTheSpeed() {
        let level = FieldTestSpeechText.text(for: .level("13.5"), kind: .yoyoIR1)
        XCTAssertTrue(level.contains("13.5"))
        XCTAssertEqual(FieldTestSpeechText.speedText(14), "14")
        XCTAssertEqual(FieldTestSpeechText.speedText(14.5), "14.5")
        XCTAssertFalse(FieldTestSpeechText.text(for: .intro, kind: .yoyoIR1).isEmpty)
        XCTAssertFalse(FieldTestSpeechText.text(for: .finished, kind: .ift28m).isEmpty)
    }

    // MARK: Host clock

    func testTheHostClockAgreesWithTheAudioClockOnHowLongATickIs() {
        // A tick is not a nanosecond; AVAudioTime makes its own conversion and ours has to match it.
        let ticks: UInt64 = 5_000_000_000
        XCTAssertEqual(AVAudioTime.seconds(forHostTime: ticks),
                       Double(ticks) / FieldTestHostClock.ticksPerSecond, accuracy: 0.001)
    }

    func testTheHostClockMovesForward() {
        let before = FieldTestHostClock.now
        Thread.sleep(forTimeInterval: 0.2)
        let after = FieldTestHostClock.now

        XCTAssertGreaterThanOrEqual(after - before, 0.15)
        XCTAssertLessThan(after - before, 2)
        XCTAssertGreaterThan(FieldTestHostClock.ticks(after: 1, from: 1_000), 1_000)
    }

    // MARK: Clock

    @MainActor
    func testTimeStandsStillWhilePaused() async throws {
        let controller = FieldTestAudioController(test: .of(.yoyoIR1), language: "en", timeScale: 50,
                                                  speaks: false, sound: .shared)
        XCTAssertEqual(controller.currentTime, -6, "before the start")

        await controller.start()
        XCTAssertEqual(controller.phase, .running)
        XCTAssertGreaterThan(controller.currentTime, -6)

        controller.pause()
        let pausedAt = controller.currentTime
        try await Task.sleep(for: .seconds(0.1))

        // A tap made during a pause has to be read against the moment the coach saw.
        XCTAssertEqual(controller.currentTime, pausedAt, accuracy: 1e-9)

        controller.resume()
        try await Task.sleep(for: .seconds(0.05))
        XCTAssertGreaterThan(controller.currentTime, pausedAt)

        controller.stop()
        XCTAssertEqual(controller.currentTime, -6, "after the test")
    }
}
