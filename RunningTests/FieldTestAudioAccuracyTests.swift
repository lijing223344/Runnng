import XCTest
import AVFoundation
@testable import Running

/// Every kind of test, beep by beep: against the published tables, through the
/// schedule, through the host clock — and, with PACECOACH_TIMING=1 in the test
/// runner's environment, through the audio engine itself, in real time.
final class FieldTestAudioAccuracyTests: XCTestCase {
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    /// Every tone cue of a test from its first tone on, in order.
    private func toneTimes(_ kind: FieldTestKind) -> [Double] {
        FieldTestProtocol.of(kind).cues
            .filter { $0.time >= 0 && FieldTestTone.tone(for: $0) != nil }
            .map(\.time)
    }

    private func assertClose(_ actual: [Double], _ expected: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (a, e) in zip(actual, expected) {
            XCTAssertEqual(a, e, accuracy: accuracy, file: file, line: line)
        }
    }

    // MARK: Published tables

    /// The first tones of every test, worked out by hand from its reference: the
    /// published tables for the Yo-Yo (40 m at (level + 15) / 2 km/h) and the beep
    /// test (L / (v / 3.6) + 0.7 s a shuttle), and the official recordings themselves
    /// for the 30-15, whose beeps are not the half-court time.
    func testTheFirstTonesOfEveryKindMatchTheirReferences() {
        assertClose(Array(toneTimes(.yoyoIR1).prefix(9)), [0, 7.2, 14.4, 24.4, 30.4, 36.4, 46.4, 51.938, 57.477], accuracy: 0.002)
        assertClose(Array(toneTimes(.yoyoIR2).prefix(6)), [0, 5.538, 11.077, 21.077, 25.877, 30.677], accuracy: 0.002)
        assertClose(Array(toneTimes(.yoyoIE1).prefix(6)), [0, 9, 18, 23, 32, 41], accuracy: 0.002)
        assertClose(Array(toneTimes(.yoyoIE2).prefix(6)), [0, 6.261, 12.522, 17.522, 23.783, 30.043], accuracy: 0.002)
        // 28 m, 8 km/h start: the first stage's four line beeps and its end sound, then stage two.
        assertClose(Array(toneTimes(.ift28m).prefix(11)), [0, 7.40, 13.567, 20.933, 27.133, 30.173, 45, 51.966, 58.833, 64.70, 71.633], accuracy: 0.002)
        // 40 m: the first stage as recorded, and the next one 44.60 s after it.
        assertClose(Array(toneTimes(.ift40m).prefix(8)), [0, 9.60, 18.72, 28.60, 30.56, 44.60, 54.28, 62.96], accuracy: 0.002)
        // From 10 km/h: the same recordings from their fifth stage.
        assertClose(Array(toneTimes(.ift28m10).prefix(6)), [0, 5.967, 12.067, 17.033, 23.10, 28.167], accuracy: 0.002)
        assertClose(Array(toneTimes(.ift40m10).prefix(4)), [0, 8.28, 16.00, 23.92], accuracy: 0.002)
        assertClose(Array(toneTimes(.srbt28m).prefix(7)), [0, 10.78, 21.56, 32.34, 43.12, 53.9, 64.68], accuracy: 0.002)
        assertClose(Array(toneTimes(.srbt287m).prefix(4)), [0, 11.032, 22.064, 33.096], accuracy: 0.002)
        assertClose(Array(toneTimes(.srbt20m).prefix(4)), [0, 7.9, 15.8, 23.7], accuracy: 0.002)
        // 16 m at 10 km/h is 5.76 s, plus 0.7 a turn; 30 m is 10.8 s, plus 0.7.
        assertClose(Array(toneTimes(.srbt16m).prefix(4)), [0, 6.46, 12.92, 19.38], accuracy: 0.002)
        assertClose(Array(toneTimes(.srbt30m).prefix(4)), [0, 11.5, 23.0, 34.5], accuracy: 0.002)
        // The 20 m with 1.2 s a turn, and the original with none.
        assertClose(Array(toneTimes(.srbt20mSlow).prefix(4)), [0, 8.4, 16.8, 25.2], accuracy: 0.002)
        assertClose(Array(toneTimes(.srbt20mPlain).prefix(4)), [0, 7.2, 14.4, 21.6], accuracy: 0.002)
    }

    /// However long the calls are, every tone keeps its own moment — and no call,
    /// even at its longest measured, ever covers a tone. (On a Mac's voices the
    /// longest name is 3.6 s, a level call 1.6, a speed call 2.8, the closing 1.3.)
    func testNoCallEverCoversATone() {
        for kind in FieldTestKind.allCases {
            let test = FieldTestProtocol.of(kind)
            let family = kind.family
            let lengths: (FieldTestCue.Kind.Speech) -> TimeInterval = { speech in
                switch speech {
                case .intro: return 3.5
                case .countIn: return 0.55
                case .level: return 1.7
                case .speed: return 2.85
                case .line: return 2.8
                case .quickSpeed: return 1.4
                case .finished: return 1.4
                }
            }
            let planned = FieldTestSchedule.plan(test.cues, from: -test.leadIn, speechDuration: lengths)
            let tones = planned.filter { FieldTestTone.tone(for: $0.cue) != nil }
                .map { ($0.start, $0.start + ($0.cue.kind.toneLength(for: family) ?? 0)) }
            for item in planned {
                guard case .speech(let speech) = item.cue.kind else { continue }
                let call = (item.start, item.start + lengths(speech))
                for tone in tones {
                    let overlaps = call.0 < tone.1 + 0.05 && tone.0 < call.1 + 0.05
                    XCTAssertFalse(overlaps, "\(kind.rawValue): \(speech) from \(call.0) covers a tone at \(tone.0)")
                }
                if let deadline = item.cue.deadline {
                    XCTAssertLessThanOrEqual(call.1, deadline + 1e-9, "\(kind.rawValue): \(speech) runs past its deadline")
                }
            }
        }
    }

    /// The 30-15 from 10 km/h is the same recording as from 8, cut to its stages:
    /// the same beeps stage for stage, ending at the same speed, with 31 stages.
    func testTheThirtyFifteenFromTenIsTheEightRecordingCutToItsStages() {
        let eight = FieldTestProtocol.of(.ift28m)
        let ten = FieldTestProtocol.of(.ift28m10)
        XCTAssertEqual(FieldTestKind.ift28m10.iftStartSpeed, 10)
        XCTAssertEqual(FieldTestKind.ift28m.iftStartSpeed, 8)
        XCTAssertEqual(FieldTestKind.ift40m10.iftCourtLength, 40)
        XCTAssertEqual(eight.stages.map(\.speedKmh).prefix(4), [8.0, 8.5, 9.0, 9.5])
        XCTAssertEqual(ten.stages.first?.speedKmh, 10.0)
        XCTAssertEqual(eight.stages.count, 35)
        XCTAssertEqual(ten.stages.count, 31)
        XCTAssertEqual(eight.stages.last?.speedKmh, ten.stages.last?.speedKmh)
        XCTAssertEqual(FieldTestIFTTable.startSpeed(7), 8)
        XCTAssertEqual(FieldTestIFTTable.startSpeed(11), 10)
        // Every stage of the ten is a stage of the eight, beep for beep, at the same remove.
        let beepsOfEight = toneTimes(.ift28m)
        let startsOfEight = eight.segments.map(\.startTime)
        let startsOfTen = ten.segments.map(\.startTime)
        for index in 0..<ten.stages.count {
            let shift = startsOfEight[index + 4] - startsOfTen[index]
            XCTAssertEqual(ten.stages[index].speedKmh, eight.stages[index + 4].speedKmh)
            for beep in FieldTestIFTTable.stages(courtLength: 28, startingAt: 10)[index].beeps {
                let at = startsOfTen[index] + beep
                XCTAssertTrue(beepsOfEight.contains { abs($0 - (at + shift)) < 0.002 }, "\(ten.stages[index].speedKmh): \(beep)")
            }
        }
        // One protocol, one entry: every kind is in the registry, and nothing is keyed twice.
        XCTAssertEqual(FieldTestProtocol.registry.count, FieldTestKind.allCases.count)
    }

    /// The seven beep tests are one rule — 10 km/h, +0.5 a level, to 22 — over seven
    /// courts and turn allowances, with the shuttles a level holds as their recordings hold them.
    func testEveryBeepTestHoldsTheShuttlesItsRecordingHolds() {
        // Read off the seven reference recordings: shuttles in levels 1–3, and in the last
        // (its closing beep is the recording's last tone).
        let recordings: [(FieldTestKind, [Int])] = [
            (.srbt28m, [6, 6, 6]), (.srbt287m, [6, 6, 6]), (.srbt20m, [8, 8, 9]),
            (.srbt20mSlow, [7, 8, 8]), (.srbt20mPlain, [9, 9, 10]), (.srbt16m, [10, 10, 11]),
            (.srbt30m, [6, 6, 6]),
        ]
        let lastLevel: [FieldTestKind: Int] = [.srbt28m: 12, .srbt287m: 12, .srbt20m: 16, .srbt20mSlow: 14,
                                               .srbt20mPlain: 20, .srbt16m: 19, .srbt30m: 12]
        for (kind, opening) in recordings {
            let test = FieldTestProtocol.of(kind)
            XCTAssertEqual(test.stages.count, 25, "\(kind.rawValue)")
            XCTAssertEqual(test.stages.first?.speedKmh, 10, "\(kind.rawValue)")
            XCTAssertEqual(test.stages.last?.speedKmh, 22, "\(kind.rawValue)")
            XCTAssertEqual(test.stages.map(\.speedKmh), (0..<25).map { 10 + 0.5 * Double($0) }, "\(kind.rawValue)")
            XCTAssertEqual(Array(test.stages.map(\.shuttles).prefix(3)), opening, "\(kind.rawValue)")
            XCTAssertEqual(test.stages.last?.shuttles, lastLevel[kind], "\(kind.rawValue)")
            // A shuttle is the court at the speed, plus the turn; a level ends at its last beep.
            for segment in test.segments {
                expect(segment.duration, kind.beepTest.length / (segment.stage.speedKmh / 3.6) + kind.beepTest.turnAllowance, kind.rawValue)
            }
        }
    }

    private func expect(_ value: Double, _ expected: Double, _ label: String) {
        XCTAssertEqual(value, expected, accuracy: 1e-9, label)
    }

    /// A shuttle's tones are its own: the protocol's segments and its cues agree
    /// on when every line has to be reached, for every test to its last shuttle.
    func testEverySegmentEndsOnAToneForEveryKind() {
        for kind in FieldTestKind.allCases {
            let test = FieldTestProtocol.of(kind)
            let tones = Set(toneTimes(kind).map { ($0 * 1000).rounded() })
            for segment in test.segments {
                XCTAssertTrue(tones.contains((segment.endTime * 1000).rounded()), "\(kind.rawValue): shuttle ending at \(segment.endTime)")
                if let turn = segment.turnOffset {
                    XCTAssertTrue(tones.contains(((segment.startTime + turn) * 1000).rounded()),
                                  "\(kind.rawValue): turn of the shuttle starting at \(segment.startTime)")
                }
            }
        }
    }

    // MARK: Schedule

    /// However long the calls are, every tone keeps its own moment.
    func testTheScheduleMovesNoToneForTheSakeOfACall() {
        for kind in FieldTestKind.allCases {
            let test = FieldTestProtocol.of(kind)
            for callLength in [0.4, 2.0, 5.0, 9.0] {
                let planned = FieldTestSchedule.plan(test.cues, from: -test.leadIn, speechDuration: { _ in callLength })
                let tones = planned.filter { FieldTestTone.tone(for: $0.cue) != nil }
                // The lead-in is speech only; the start tone is the first tone.
                XCTAssertEqual(tones.count, toneTimes(kind).count, "\(kind.rawValue)")
                for item in tones {
                    XCTAssertEqual(item.start, item.cue.time, accuracy: 1e-9, "\(kind.rawValue): \(item.cue)")
                }
                // A call never starts before its cue, and is over by its deadline or it is cut.
                for item in planned where item.cue.deadline != nil {
                    XCTAssertGreaterThanOrEqual(item.start, item.cue.time - 1e-9, "\(kind.rawValue)")
                }
            }
        }
    }

    /// The sums that turn the protocol's seconds into the engine's clock
    /// reproduce every interval of every test to well inside a sample, and the
    /// clock the coach reads says the cue's own time when the buffer sounds.
    func testHostTimesReproduceEveryIntervalOfEveryKind() throws {
        let ticks = FieldTestHostClock.ticksPerSecond
        let sample = 1 / 44_100.0
        for kind in FieldTestKind.allCases {
            let test = FieldTestProtocol.of(kind)
            let planned = FieldTestSchedule.plan(test.cues, from: -test.leadIn, speechDuration: { _ in 1 })
                .filter { FieldTestTone.tone(for: $0.cue) != nil }
            let base: UInt64 = 8_000_000_000_000
            let first = try XCTUnwrap(planned.first?.start)
            let hold = FieldTestSchedule.hold(clock: -test.leadIn, firstToneAt: first)
            let anchor = FieldTestSchedule.anchor(clock: -test.leadIn, atBase: base, hold: hold)
            let hosts = planned.map { FieldTestSchedule.hostTime(for: $0.start, clock: -test.leadIn, atBase: base, hold: hold) }
            XCTAssertEqual(hosts, hosts.sorted(), "\(kind.rawValue): tones go out in order")
            for (item, host) in zip(planned, hosts) {
                let seconds = (Double(host) - Double(hosts[0])) / ticks
                XCTAssertEqual(seconds, item.start - planned[0].start, accuracy: sample / 100, "\(kind.rawValue)")
                XCTAssertEqual(FieldTestSchedule.clockReading(forHost: host, anchoredAt: anchor), item.start,
                               accuracy: sample / 100, "\(kind.rawValue): the clock when the buffer sounds")
            }
            // At the start of a test the countdown is seconds away: nothing to wait for.
            XCTAssertEqual(hold, 0, "\(kind.rawValue)")
            XCTAssertGreaterThanOrEqual(Double(hosts[0] - base) / ticks, first + test.leadIn - 1e-6)
        }
    }

    /// The clock waits only for a tone about to sound — never otherwise, so that
    /// resuming does not step it back — and in every case the tone sounds on its reading.
    func testTheClockWaitsOnlyForAToneThatIsDue() {
        // Resuming in the rest before a beep: the clock carries on.
        XCTAssertEqual(FieldTestSchedule.hold(clock: 20, firstToneAt: 24.4), 0)
        // A tenth of a second before the beep: it waits the rest of the lead.
        XCTAssertEqual(FieldTestSchedule.hold(clock: 24.3, firstToneAt: 24.4), 0.2, accuracy: 1e-9)
        // Paused on the beep itself: the whole lead.
        XCTAssertEqual(FieldTestSchedule.hold(clock: 24.4, firstToneAt: 24.4), 0.3, accuracy: 1e-9)
        XCTAssertEqual(FieldTestSchedule.hold(clock: 24.4, firstToneAt: nil), 0)
        // With the clock running fast, the lead is that much longer on the test's own time.
        XCTAssertEqual(FieldTestSchedule.hold(clock: 23.4, firstToneAt: 24.4, timeScale: 4), 0.05, accuracy: 1e-9)

        let base: UInt64 = 1_000_000
        for (time, next) in [(20.0, 24.4), (24.3, 24.4), (24.4, 24.4)] {
            let hold = FieldTestSchedule.hold(clock: time, firstToneAt: next)
            let anchor = FieldTestSchedule.anchor(clock: time, atBase: base, hold: hold)
            let host = FieldTestSchedule.hostTime(for: next, clock: time, atBase: base, hold: hold)
            // To within a tick of the host clock, 42 nanoseconds.
            XCTAssertEqual(FieldTestSchedule.clockReading(forHost: host, anchoredAt: anchor), next, accuracy: 1e-6)
            // Never queued in the past.
            XCTAssertGreaterThanOrEqual(Double(host - base) / FieldTestHostClock.ticksPerSecond, FieldTestSchedule.lead - 1e-9)
        }
    }

    // MARK: Sound

    /// Loud as the app's whistles, clean, on pitch, and no click at either edge —
    /// for every family, since the 30-15 has tones of its own.
    func testEveryToneIsLoudCleanAndOnPitch() throws {
        for family in FieldTestFamily.allCases {
            let buffers = FieldTestTones.make(format: format, family: family)
            for tone in FieldTestTone.allCases {
                let label = "\(family.rawValue) \(tone)"
                let buffer = try XCTUnwrap(buffers[tone], label)
                let data = try XCTUnwrap(buffer.floatChannelData?[0], label)
                let frames = Int(buffer.frameLength)
                let (peak, rms) = FieldTestTones.levels(buffer)
                print(String(format: "LOUD %@ %@ peak %.2f (%.1f dBFS) rms %.3f (%.1f dBFS) %.0f ms",
                             family.rawValue, String(describing: tone), peak, 20 * log10(peak), rms, 20 * log10(rms), 1000 * Double(frames) / format.sampleRate))
                // Just under full scale: loud, and nothing for the mixer to clip.
                XCTAssertEqual(peak, 0.95, accuracy: 0.01, label)
                // As loud as a square wave: within 3 dB of full scale. A chord of
                // sines has a higher crest and is held to within 4.5 dB.
                let isChord = tone.chord(for: family) != nil
                XCTAssertGreaterThan(rms, isChord ? 0.6 : 0.7, "\(label): rms \(rms)")
                // No click: the first and the last millisecond stay quiet, rising and falling smoothly.
                let edge = Int(format.sampleRate * 0.001)
                let attack = Int(format.sampleRate * 0.004)
                let release = Int(format.sampleRate * 0.03)
                for i in 0..<edge {
                    // A hair over the ramp: the buffer is filled in single precision.
                    let rising = 0.95 * Double(i + 1) / Double(attack) * 1.00001
                    let falling = 0.95 * Double(i + 1) / Double(release) * 1.00001
                    XCTAssertLessThanOrEqual(Double(abs(data[i])), rising, "\(label): attack")
                    XCTAssertLessThanOrEqual(Double(abs(data[frames - 1 - i])), falling, "\(label): release")
                }
                // No direct current: the note is symmetric about zero.
                var mean: Double = 0
                for i in 0..<frames { mean += Double(data[i]) }
                XCTAssertLessThan(abs(mean / Double(frames)), 0.02, label)
                // On pitch: the note's own frequency carries more than any near neighbour.
                let pitch = try XCTUnwrap(tone.chord(for: family)?.frequencies.first ?? tone.notes(for: family).first?.frequency, label)
                // The next note of a two-note cue is itself a near neighbour.
                let first = tone.notes(for: family).first?.duration ?? Double(frames) / format.sampleRate
                let steady = Int(format.sampleRate * 0.01)..<Int(format.sampleRate * (first - 0.04))
                let own = energy(data, frames, at: pitch, in: steady)
                XCTAssertGreaterThan(own, 10 * energy(data, frames, at: pitch * 1.12, in: steady), label)
                XCTAssertGreaterThan(own, 10 * energy(data, frames, at: pitch * 0.9, in: steady), label)
            }
        }
    }

    /// Power of the waveform near one frequency (Goertzel over the steady part).
    private func energy(_ data: UnsafeMutablePointer<Float>, _ frames: Int, at frequency: Double, in range: Range<Int>) -> Double {
        let rate = format.sampleRate
        let k = frequency / rate
        var real: Double = 0
        var imag: Double = 0
        for i in range {
            let angle = 2 * Double.pi * k * Double(i)
            real += Double(data[i]) * cos(angle)
            imag -= Double(data[i]) * sin(angle)
        }
        return real * real + imag * imag
    }

    // MARK: For listening

    /// The opening of every test — the countdown, the start tone, the first
    /// shuttles — mixed from the very buffers the engine plays, as WAV files to
    /// listen to. Skipped unless PACECOACH_TIMING=1; prints where it put them.
    func testExportTheOpeningOfEveryKindToListenTo() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PACECOACH_TIMING"] == "1", "set PACECOACH_TIMING=1 to run")
        let rate = format.sampleRate
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("fieldtest-audio")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tests = FieldTestKind.allCases.map { ($0.rawValue, FieldTestProtocol.of($0)) }
        for (name, test) in tests {
            let tones = FieldTestTones.make(format: format, family: test.kind.family)
            // The whole lead-in and the first stage.
            let from = -test.leadIn - 0.5, to = 45.5
            var samples = [Float](repeating: 0, count: Int((to - from) * rate))
            for cue in test.cues where cue.time >= from && cue.time < to {
                guard let tone = FieldTestTone.tone(for: cue), let buffer = tones[tone], let data = buffer.floatChannelData?[0] else { continue }
                let offset = Int(((cue.time - from) * rate).rounded())
                for i in 0..<Int(buffer.frameLength) where offset + i < samples.count {
                    samples[offset + i] += data[i]
                }
            }
            try Self.writeWAV(samples, rate: rate, to: folder.appendingPathComponent("\(name).wav"))
        }
        for family in FieldTestFamily.allCases {
            let tones = FieldTestTones.make(format: format, family: family)
            for tone in FieldTestTone.allCases {
                guard let buffer = tones[tone], let data = buffer.floatChannelData?[0] else { continue }
                try Self.writeWAV(Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))), rate: rate,
                                  to: folder.appendingPathComponent("tone-\(family.rawValue)-\(tone).wav"))
            }
        }
        // Every cue of every test, as the app times it, to hold against a reference recording.
        for (name, test) in tests {
            let lines = test.cues.map { String(format: "%.6f\t%@", $0.time, String(describing: $0.kind)) }
            try (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("\(name)-cues.txt"), atomically: true, encoding: .utf8)
        }
        print("EXPORT \(folder.path)")
    }

    /// 16-bit mono PCM with the 44-byte header every player reads.
    private static func writeWAV(_ samples: [Float], rate: Double, to url: URL) throws {
        let pcm = samples.map { Int16(max(-1, min(1, $0)) * 32767) }
        let byteCount = pcm.count * 2
        var data = Data()
        func append<T>(_ value: T) {
            var value = value
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(rate))
        append(UInt32(rate) * 2)
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(byteCount))
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
    }

    // MARK: Through the engine, in real time

    private final class OnsetRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var onsets: [UInt64] = []
        private var loud = false
        private var quietRun = 0
        let rate: Double

        init(rate: Double) { self.rate = rate }

        /// The first sample of each tone that crosses the attack ramp, on the host clock.
        func handle(_ buffer: AVAudioPCMBuffer, _ time: AVAudioTime) {
            guard time.isHostTimeValid, let data = buffer.floatChannelData?[0] else { return }
            let quietNeeded = Int(rate * 0.05)
            var found: [UInt64] = []
            for i in 0..<Int(buffer.frameLength) {
                let magnitude = abs(data[i])
                if !loud {
                    if magnitude > 0.02 {
                        found.append(time.hostTime + FieldTestHostClock.ticks(after: Double(i) / rate, from: 0))
                        loud = true
                        quietRun = 0
                    }
                } else if magnitude < 0.01 {
                    quietRun += 1
                    if quietRun >= quietNeeded {
                        loud = false
                        quietRun = 0
                    }
                } else {
                    quietRun = 0
                }
            }
            lock.lock()
            onsets.append(contentsOf: found)
            lock.unlock()
        }

        var recorded: [UInt64] {
            lock.lock()
            defer { lock.unlock() }
            return onsets
        }
    }

    /// Plays the opening of every test through the real engine and measures, on
    /// its output, when each tone begins against when it was told to. Skipped
    /// unless PACECOACH_TIMING=1: it takes two minutes and it makes noise.
    @MainActor
    func testEveryKindBeepsWhenToldThroughTheEngine() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PACECOACH_TIMING"] == "1", "set PACECOACH_TIMING=1 to run")
        let sound = SoundManager.shared
        let original = sound.volume
        sound.setVolume(0.02)
        // Use the same category, route and activation order as FieldTestSessionView.
        // Activating the default session first can change the I/O period mid-run.
        sound.beginTrainingRuntimeSupport()
        defer { sound.endTrainingRuntimeSupport(); sound.setVolume(original) }
        let ticks = FieldTestHostClock.ticksPerSecond
        let session = AVAudioSession.sharedInstance()
        print(String(format: "TIMING ioBuffer %.1f ms, rate %.0f", session.ioBufferDuration * 1000, session.sampleRate))

        for kind in FieldTestKind.allCases {
            let controller = FieldTestAudioController(test: .of(kind), language: "en", timeScale: 1, speaks: false, sound: sound)
            let recorder = OnsetRecorder(rate: format.sampleRate)
            await controller.start()
            let failure = "engine would not run"
            XCTAssertEqual(controller.phase, .running, failure)
            controller.monitorToneOutput { recorder.handle($0, $1) }
            let wanted = min(3, controller.scheduledTones.count)
            // The lead-in is 10 s and the slowest third tone 22 s after the start.
            let deadline = Date().addingTimeInterval(50)
            while recorder.recorded.count < wanted, Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            let onsets = recorder.recorded
            let scheduled = controller.scheduledTones.map(\.host)
            controller.monitorToneOutput(nil)
            controller.stop()

            XCTAssertGreaterThanOrEqual(onsets.count, wanted, "\(kind.rawValue): heard \(onsets.count) of \(wanted)")
            guard onsets.count >= wanted else { continue }
            var deltas: [Double] = []
            for (heard, told) in zip(onsets, scheduled) {
                deltas.append((Double(heard) - Double(told)) / ticks * 1000)
            }
            // Spacing is what paces the athletes: the same latency on every tone cancels out.
            var spacing: [Double] = []
            for i in 1..<deltas.count { spacing.append(deltas[i] - deltas[i - 1]) }
            for delta in deltas {
                XCTAssertGreaterThanOrEqual(delta, -0.5, "\(kind.rawValue): a tone before its moment")
                XCTAssertLessThan(delta, 150, "\(kind.rawValue): a tone far too late")
            }
            for gap in spacing {
                XCTAssertEqual(gap, 0, accuracy: 0.5, "\(kind.rawValue): spacing drifted")
            }
            print(String(format: "TIMING %@ tones=%d late min=%.1f max=%.1f ms, spacing error max=%.2f ms, first tones at %@",
                         kind.rawValue, deltas.count, deltas.min() ?? 0, deltas.max() ?? 0,
                         spacing.map { abs($0) }.max() ?? 0,
                         controller.scheduledTones.prefix(wanted).map { String(format: "%.2f", $0.cue.time) }.joined(separator: " ")))
        }
    }

    /// Ordinary interval workouts play through the sound pool, separately
    /// from the quick timer. Sample the shared mixer before the volume fader.
    @MainActor
    func testIntervalCountdownAndStartReachTheMixer() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PACECOACH_TIMING"] == "1")
        let sound = SoundManager.shared
        let volume = sound.volume
        let vibration = sound.vibrationEnabled
        sound.setVolume(0)
        sound.setVibrationEnabled(false)
        sound.beginTrainingRuntimeSupport()
        defer {
            sound.endTrainingRuntimeSupport()
            sound.setVibrationEnabled(vibration)
            sound.setVolume(volume)
        }
        sound.prepareCues([.coachStart], includingCountdown: true)
        let player = try XCTUnwrap(sound.makeCuePlayer())
        defer { sound.releaseCuePlayer(player) }
        let engine = try XCTUnwrap(player.engine)
        let mixer = try XCTUnwrap(engine.outputConnectionPoints(for: player, outputBus: 0).first?.node)
        let format = mixer.outputFormat(forBus: 0)
        let recorder = OnsetRecorder(rate: format.sampleRate)
        mixer.installTap(onBus: 0, bufferSize: 512, format: format) { recorder.handle($0, $1) }
        defer { mixer.removeTap(onBus: 0) }
        let start = ContinuousClock.now
        let host = FieldTestHostClock.sample().base
        for second in 0...5 {
            try await Task.sleep(until: start + .seconds(second), clock: .continuous)
            if second == 5 { sound.playSound(.coachStart) }
            else { sound.playCountdown(5 - second) }
        }
        try await Task.sleep(for: .milliseconds(800))
        let seconds = recorder.recorded.map { (Double($0) - Double(host)) / FieldTestHostClock.ticksPerSecond }
        print("INTERVAL_ONSETS seconds=\(seconds)")
        for second in 0...5 {
            XCTAssertTrue(seconds.contains { abs($0 - Double(second)) < 0.25 }, "Missing cue at \(second) s")
        }
    }

    /// Detect output on the player node, including the metronome loop seam.
    @MainActor
    func testTimerAndMetronomeThroughEngine() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PACECOACH_TIMING"] == "1")
        let sound = SoundManager.shared
        let original = sound.volume
        let vibration = sound.vibrationEnabled
        sound.setVolume(0)
        sound.setVibrationEnabled(false)
        defer { sound.setVolume(original); sound.setVibrationEnabled(vibration) }
        func record(_ audio: TrainingToolAudio) throws -> OnsetRecorder {
            let node = try XCTUnwrap(audio.player)
            let recorder = OnsetRecorder(rate: node.outputFormat(forBus: 0).sampleRate)
            node.installTap(onBus: 0, bufferSize: 512, format: node.outputFormat(forBus: 0)) { recorder.handle($0, $1) }
            return recorder
        }
        func check(_ onsets: [UInt64], count: Int, period: Double) throws {
            let first = try XCTUnwrap(onsets.first)
            XCTAssertGreaterThanOrEqual(onsets.count, count)
            let errors = onsets.prefix(count).enumerated().map { i, host in
                abs(Double(host - first) / FieldTestHostClock.ticksPerSecond - Double(i) * period)
            }
            let offsets = errors.map { String(format: "%.3f", $0 * 1000) }.joined(separator: ",")
            print("TOOL_TIMING period=\(period) samples=\(errors.count) max_ms=\((errors.max() ?? 0) * 1000) offsets_ms=\(offsets)")
            XCTAssertLessThan(errors.max() ?? 1, 0.0005)
        }
        let tempo = MetronomePlayer()
        tempo.start(MetronomeSettings(bpm: 180, beats: 2))
        defer { tempo.stop() }
        let clicks = try record(tempo.audio)
        try await Task.sleep(for: .seconds(3))
        tempo.audio.player?.removeTap(onBus: 0)
        tempo.stop()
        try check(clicks.recorded, count: 8, period: 1.0 / 3)

        let plan = QuickInterval(work: 1, rest: 1, rounds: 2, prepare: 5, pack: "sound_group_glass")
        let clock = QuickIntervalPlayer(schedule: try XCTUnwrap(QuickIntervalSchedule(plan)))
        clock.start()
        defer { clock.close() }
        let ticks = try record(clock.audio)
        try await Task.sleep(for: .seconds(6.6))
        clock.audio.player?.removeTap(onBus: 0)
        clock.pause()
        // Intervals alone also pass if a blocked startup missed the first
        // count entirely and the recorder caught only subsequent tones.
        let first = try XCTUnwrap(ticks.recorded.first)
        let pair = FieldTestHostClock.sample()
        let heard = pair.continuous + (Double(first) - Double(pair.base)) / FieldTestHostClock.ticksPerSecond
        print("QUICK_FIRST delta_ms=\((heard - clock.anchor) * 1000)")
        XCTAssertEqual(heard, clock.anchor, accuracy: 0.02)
        try check(ticks.recorded, count: 7, period: 1)
    }

    /// Exercise the actual player with a simulated interruption. The turn
    /// falls inside it. The next line must still sound at the original time.
    @MainActor
    func testRecoveredBeepThroughEngineKeepsItsPreCallDeadline() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PACECOACH_TIMING"] == "1")
        let sound = SoundManager.shared
        let volume = sound.volume
        sound.setVolume(0)
        let c = FieldTestAudioController(test: .of(.yoyoIR1), language: "en", timeScale: 4, speaks: false, sound: sound)
        let recorder = OnsetRecorder(rate: format.sampleRate)
        await c.start()
        c.monitorToneOutput { recorder.handle($0, $1) }
        defer { c.monitorToneOutput(nil); c.stop(); sound.setVolume(volume) }
        let expected = try XCTUnwrap(c.scheduledTones.first(where: { abs($0.cue.time - 14.4) < 0.01 })).host
        func waitFor(_ time: Double) async throws {
            while c.currentTime < time { try await Task.sleep(for: .milliseconds(20)) }
        }
        func post(_ type: AVAudioSession.InterruptionType) {
            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                                            userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue])
        }
        try await waitFor(2)
        post(.began)
        try await waitFor(9)
        XCTAssertFalse(c.isAudible)
        let count = recorder.recorded.count
        XCTAssertGreaterThan(count, 0)
        post(.ended)
        try await waitFor(17)
        XCTAssertEqual(c.audioGaps.first?.cues, 1)
        let heard = recorder.recorded.dropFirst(count)
        XCTAssertEqual(heard.count, 1)
        let delta = (Double(try XCTUnwrap(heard.first)) - Double(expected)) / FieldTestHostClock.ticksPerSecond
        print("CALL_RECOVERY delta_ms=\(delta * 1000) missed=1 replayed=0")
        XCTAssertGreaterThanOrEqual(delta, -0.0005)
        XCTAssertLessThan(delta, 0.15)
    }

    // MARK: Pause and resume

    /// A pause stops the cue players, and nothing queued on a stopped player
    /// sounds: resuming has to put them back into play, or the test runs on in
    /// silence while its clock keeps perfect time.
    @MainActor
    func testResumingPutsTheCuePlayersBackIntoPlay() async throws {
        let controller = FieldTestAudioController(test: .of(.yoyoIR1), language: "en", timeScale: 1, speaks: false,
                                                  sound: SoundManager.shared)
        await controller.start()
        try XCTSkipUnless(controller.isAudible, "the audio engine would not run here")
        defer { controller.stop() }
        XCTAssertTrue(controller.cuePlayersArePlaying)
        controller.pause()
        XCTAssertFalse(controller.cuePlayersArePlaying)
        controller.resume()
        XCTAssertTrue(controller.cuePlayersArePlaying)
    }

    /// The beeps carry on after a pause and a resume, through the engine, on the
    /// test's own clock. Skipped unless PACECOACH_TIMING=1: it takes a quarter
    /// of a minute and it makes noise.
    @MainActor
    func testTheBeepsCarryOnAfterAPauseAndAResume() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PACECOACH_TIMING"] == "1", "set PACECOACH_TIMING=1 to run")
        let sound = SoundManager.shared
        sound.setVolume(0.02)
        defer { sound.setVolume(1) }
        // Four times as fast: the lead-in is 2.5 s, and the first beeps of the
        // Yo-Yo (0, 7.2, 14.4 s) a couple of seconds apart.
        let controller = FieldTestAudioController(test: .of(.yoyoIR1), language: "en", timeScale: 4, speaks: false, sound: sound)
        let recorder = OnsetRecorder(rate: format.sampleRate)
        await controller.start()
        XCTAssertEqual(controller.phase, .running, "engine would not run")
        controller.monitorToneOutput { recorder.handle($0, $1) }
        defer { controller.monitorToneOutput(nil); controller.stop() }
        func waitForBeeps(_ count: Int, seconds: Double) async throws {
            let deadline = Date().addingTimeInterval(seconds)
            while recorder.recorded.count < count, Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
        }

        try await waitForBeeps(1, seconds: 10)
        let before = recorder.recorded.count
        XCTAssertGreaterThanOrEqual(before, 1, "the first beep never came")

        // Held for longer than the next beep is away: paused, the clock never reaches it.
        controller.pause()
        try await Task.sleep(for: .seconds(2.5))
        XCTAssertEqual(recorder.recorded.count, before, "a beep sounded while paused")

        controller.resume()
        try await waitForBeeps(before + 2, seconds: 12)
        XCTAssertGreaterThanOrEqual(recorder.recorded.count, before + 2, "no beep after resuming")
    }
}
