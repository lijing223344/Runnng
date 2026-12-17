import AVFoundation
import XCTest
@testable import Running

final class FieldTestScheduleTests: XCTestCase {
    func testClockSampleDiscardsAReadInterruptedBetweenClocks() {
        let second = UInt64(FieldTestHostClock.ticksPerSecond)
        var host = [second, 2 * second, 3 * second, 3 * second + 4].makeIterator()
        var running = [7 * second, 9 * second].makeIterator()
        let result = FieldTestHostClock.sample(host: { host.next()! }, running: { running.next()! })
        XCTAssertEqual(result.base, 3 * second + 2)
        XCTAssertEqual(result.continuous, 9, accuracy: 1e-9)
        XCTAssertEqual(FieldTestHostClock.ticks(after: 0.5, from: result.base), 3 * second + 2 + second / 2)
    }

    private func tone(_ kind: FieldTestCue.Kind, at time: TimeInterval) -> FieldTestCue {
        FieldTestCue(time: time, kind: kind, deadline: nil)
    }

    func testTonesKeepTheirMomentAndEarlierOnesAreLeftOut() {
        let cues = [tone(.beep, at: 0), tone(.beep, at: 7.2), tone(.beep, at: 14.4), tone(.levelStart, at: 24.4)]
        let planned = FieldTestSchedule.plan(cues, from: 10) { _ in 0 }
        XCTAssertEqual(planned.map(\.start), [14.4, 24.4])
        XCTAssertEqual(planned.map(\.cue.kind), [.beep, .levelStart])
    }

    func testZonesAndNextSignalExcludeSpeech() {
        for kind in [FieldTestKind.ift28m, .ift28m10, .ift40m, .ift40m10] {
            XCTAssertEqual(kind.iftZoneMetres, [.ift28m, .ift28m10].contains(kind) ? 2 : 3)
            let plan = FieldTestProtocol.of(kind)
            XCTAssertEqual(plan.progress(at: -10).timeToNextCue, 10)
            let first = plan.segments[0]
            XCTAssertEqual(plan.progress(at: first.endTime).timeToNextCue, first.rest)
        }
        XCTAssertTrue(FieldTestSchedule.plan([tone(.beep, at: 1)], from: 1.0001) { _ in 0 }.isEmpty)
    }

    func testACallEndsByItsDeadlineWhenTheWindowIsGenerous() {
        let call = FieldTestCue.speech(.level("15"), from: 50.4, until: 58.5)
        let planned = FieldTestSchedule.plan([call], from: 49) { _ in 1.8 }
        XCTAssertEqual(planned.count, 1)
        XCTAssertEqual(planned[0].start, 56.7, accuracy: 1e-9)
    }

    func testOversizeCallDoesNotMaskTheNextBeep() {
        let call = FieldTestCue.speech(.level("15"), from: 50.4, until: 53.5)
        let planned = FieldTestSchedule.plan([call], from: 50) { _ in 4.0 }
        XCTAssertTrue(planned.isEmpty)
    }

    func testResumingInsideACallWindowStillEndsItByTheDeadlineAndSkipsPassedCalls() {
        let ahead = FieldTestCue.speech(.level("16"), from: 100, until: 106)
        let passed = FieldTestCue.speech(.level("15"), from: 50, until: 56)
        let planned = FieldTestSchedule.plan([passed, ahead], from: 102) { _ in 2 }
        XCTAssertEqual(planned.map(\.cue.kind), [.speech(.level("16"))])
        XCTAssertEqual(planned[0].start, 104, accuracy: 1e-9)
    }

    func testResumeSkipsCallThatNoLongerFits() {
        let call = FieldTestCue.speech(.speed(15), from: 100, until: 106)
        let planned = FieldTestSchedule.plan([call], from: 105.5) { _ in 2 }
        XCTAssertTrue(planned.isEmpty)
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
        for family in FieldTestFamily.allCases {
            let buffers = FieldTestTones.make(format: format, family: family)
            XCTAssertEqual(buffers.count, FieldTestTone.allCases.count, "\(family)")
            for tone in FieldTestTone.allCases {
                let buffer = buffers[tone]
                XCTAssertNotNil(buffer, "\(tone)")
                let expected = tone.chord(for: family)?.duration ?? tone.notes(for: family).reduce(0) { $0 + $1.duration }
                XCTAssertEqual(Double(buffer?.frameLength ?? 0) / 44_100, expected, accuracy: 0.001, "\(tone)")
                var peak: Float = 0
                if let buffer, let data = buffer.floatChannelData?[0] {
                    for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[i])) }
                }
                XCTAssertEqual(peak, 0.95, accuracy: 0.01, "\(tone)")
            }
        }
    }

    func testTheThirtyFifteenSoundsAsItsRecordingsDo() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else {
            return XCTFail("no audio format")
        }
        let buffers = FieldTestTones.make(format: format, family: .intermittentFitness)
        // One long note for the start and for every line; the other tests keep their short beeps.
        XCTAssertEqual(FieldTestTone.beep.notes(for: .intermittentFitness).first?.0, 571.7)
        XCTAssertEqual(FieldTestTone.beep.notes(for: .intermittentFitness).first?.1 ?? 0, 0.61, accuracy: 0.001)
        XCTAssertEqual(FieldTestTone.levelStart.notes(for: .intermittentFitness).first?.0, 571.7)
        XCTAssertEqual(FieldTestTone.levelStart.notes(for: .intermittentFitness).count, 1)
        XCTAssertNotNil(FieldTestTone.stageEnd.chord(for: .intermittentFitness))
        XCTAssertNil(FieldTestTone.stageEnd.chord(for: .yoyo))
        XCTAssertEqual(Double(buffers[.stageEnd]?.frameLength ?? 0) / 44_100, 0.9, accuracy: 0.001)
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
    func testRouteLossRequeuesWithoutHoldingTheClock() async throws {
        let controller = FieldTestAudioController(test: .of(.ift40m), language: "en", speaks: false, sound: .shared)
        await controller.start()
        defer { controller.stop() }
        let before = controller.currentTime
        let expected = try XCTUnwrap(controller.scheduledTones.first).host
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil,
                                        userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
        let recovered = await waitUntil(3) { !controller.audioGaps.isEmpty }
        XCTAssertTrue(recovered)
        XCTAssertEqual(controller.phase, .running)
        XCTAssertTrue(controller.cuePlayersArePlaying)
        XCTAssertGreaterThan(controller.currentTime, before)
        let actual = try XCTUnwrap(controller.scheduledTones.first).host
        XCTAssertEqual(Double(expected), Double(actual), accuracy: FieldTestHostClock.ticksPerSecond * 0.002)
    }

    private func interrupt(_ type: AVAudioSession.InterruptionType) {
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                                        userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue])
    }

    @MainActor
    func testCallThroughRunAndRestSkipsExpiredBeepsAndKeepsOriginalDeadlines() async throws {
        let c = FieldTestAudioController(test: .of(.ift40m), language: "zh", timeScale: 40, speaks: false, sound: .shared)
        await c.start()
        defer { c.stop() }
        let original = Dictionary(c.scheduledTones.map { ($0.cue, $0.host) }, uniquingKeysWith: { first, _ in first })
        let started = await waitUntil(3) { c.currentTime >= 2 }
        XCTAssertTrue(started)
        interrupt(.began)
        let lost = await waitUntil(2) { !c.isAudible }
        XCTAssertTrue(lost)
        XCTAssertEqual(c.phase, .running)
        let advanced = await waitUntil(4) { c.currentTime >= 46 }
        XCTAssertTrue(advanced)
        XCTAssertGreaterThanOrEqual(c.progress.completedSegments, 1)
        XCTAssertFalse(c.activityState.isPaused)
        XCTAssertNotNil(c.activityState.endDate)
        let now = c.currentTime
        interrupt(.ended)
        let restored = await waitUntil(3) { c.isAudible && c.cuePlayersArePlaying }
        XCTAssertTrue(restored)
        let gap = try XCTUnwrap(c.audioGaps.first)
        XCTAssertGreaterThan(gap.cues, 0)
        XCTAssertGreaterThanOrEqual(gap.end, now)
        XCTAssertFalse(c.scheduledTones.isEmpty)
        for tone in c.scheduledTones {
            XCTAssertGreaterThanOrEqual(tone.cue.time, gap.end)
            XCTAssertEqual(Double(try XCTUnwrap(original[tone.cue])), Double(tone.host),
                           accuracy: FieldTestHostClock.ticksPerSecond * 0.002)
        }
        let state = c.activityState
        XCTAssertEqual(state.presented(isStale: true).remainingText, "—")
        XCTAssertNil(state.presented(isStale: true).endDate)
        var warning = state
        warning.audioWarning = "Lost"
        XCTAssertTrue(warning.needsUpdate(after: state))
        XCTAssertEqual(warning.presented(isStale: false).endDate, state.endDate)
        XCTAssertEqual(warning.indicator, "speaker.slash.fill")
        c.pause()
        let held = c.activityState
        XCTAssertTrue(held.isPaused)
        XCTAssertNil(held.endDate)
        XCTAssertEqual(held.phaseLabel, (c.progress.phase == .resting ? "activity_rest_block" : "activity_run_block").localized)
        XCTAssertEqual(held.statusLabel, "paused".localized)
    }

    @MainActor
    func testHangingUpDoesNotUndoAnExplicitPauseOrStop() async throws {
        let c = FieldTestAudioController(test: .of(.yoyoIR1), language: "en", speaks: false, sound: .shared)
        await c.start()
        defer { c.stop() }
        interrupt(.began)
        let lost = await waitUntil(2) { !c.isAudible }
        XCTAssertTrue(lost)
        c.pause()
        let frozen = c.currentTime
        interrupt(.ended)
        let recovered = await waitUntil(2) { SoundManager.shared.trainingAudioReady }
        XCTAssertTrue(recovered)
        XCTAssertEqual(c.phase, .paused)
        XCTAssertFalse(c.cuePlayersArePlaying)
        XCTAssertEqual(frozen, c.currentTime)
        XCTAssertEqual(c.activityState.presented(isStale: true).indicator, "pause.fill")
        c.resume()
        XCTAssertTrue(c.cuePlayersArePlaying)
        c.stop()
        interrupt(.ended)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(c.phase, .idle)
        XCTAssertFalse(c.cuePlayersArePlaying)
    }

    @MainActor
    func testTimerAndMetronomeFollowTheOriginalPulseAcrossACall() async throws {
        let clock = QuickIntervalPlayer(schedule: try XCTUnwrap(QuickIntervalSchedule(
            QuickInterval(work: 1, rest: 2, rounds: 10, prepare: 0))))
        let metro = MetronomePlayer()
        defer { clock.close(); metro.stop() }
        clock.start()
        metro.start(.init(bpm: 180, beats: 4))
        let started = await waitUntil(3) { clock.elapsed > 0.1 }
        XCTAssertTrue(started)
        let sampleTime = FieldTestHostClock.continuous
        let beat = metro.beat(at: sampleTime)
        interrupt(.began)
        let lost = await waitUntil(2) { SoundManager.shared.audioInterrupted }
        XCTAssertTrue(lost)
        let advanced = await waitUntil(3) { clock.elapsed >= 1.2 }
        XCTAssertTrue(advanced)
        XCTAssertTrue(metro.playing)
        XCTAssertFalse(clock.paused)
        interrupt(.ended)
        let ready = await waitUntil(3) { clock.audio.player?.isPlaying == true && metro.audio.player?.isPlaying == true }
        XCTAssertTrue(ready)
        XCTAssertEqual(metro.beat(at: sampleTime), beat)
        XCTAssertGreaterThanOrEqual(clock.elapsed, 1.2)
    }

    @MainActor
    func testTonesOnlyPreviewFinishesAfterTheOpeningSignal() async {
        let sound = SoundManager.shared
        let volume = sound.volume
        sound.setVolume(0)
        let controller = FieldTestAudioController(test: .of(.ift28m), language: "zh", speaks: false, preview: true, sound: sound)
        defer { controller.stop(); sound.setVolume(volume) }
        await controller.start()
        XCTAssertEqual(controller.scheduledTones.map(\.cue.time), [0])
        let ended = await waitUntil(3) { controller.phase == .finished }
        XCTAssertTrue(ended)
        XCTAssertFalse(controller.cuePlayersArePlaying)
    }

    @MainActor
    func testTimeStandsStillWhilePaused() async throws {
        let controller = FieldTestAudioController(test: .of(.yoyoIR1), language: "en", timeScale: 50,
                                                  speaks: false, sound: .shared)
        XCTAssertEqual(controller.currentTime, -FieldTestProtocol.leadInSeconds, "before the start")

        await controller.start()
        XCTAssertEqual(controller.phase, .running)
        // The clock may be held a moment for a tone about to sound at this speed; it runs on.
        let started = await waitUntil(2) { controller.currentTime > -FieldTestProtocol.leadInSeconds }
        XCTAssertTrue(started)

        controller.pause()
        let pausedAt = controller.currentTime
        try await Task.sleep(for: .seconds(0.1))

        // A tap made during a pause has to be read against the moment the coach saw.
        XCTAssertEqual(controller.currentTime, pausedAt, accuracy: 1e-9)

        controller.resume()
        XCTAssertGreaterThanOrEqual(controller.currentTime, pausedAt)
        let resumed = await waitUntil(2) { controller.currentTime > pausedAt }
        XCTAssertTrue(resumed)

        controller.stop()
        XCTAssertEqual(controller.currentTime, -FieldTestProtocol.leadInSeconds, "after the test")
    }

    @MainActor
    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}
