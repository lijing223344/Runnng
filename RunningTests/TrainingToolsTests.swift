import XCTest
import AVFoundation
@testable import Running

@MainActor
final class TrainingToolsTests: XCTestCase {
    func testWatchCuesDecodeAsShortMonoClips() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let empty = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1))
        XCTAssertNil(TrainingCueSynthesis.waveData(empty))
        for sound in SoundType.synthesizedCases {
            let buffer = try XCTUnwrap(TrainingCueSynthesis.render(sound, format: format))
            let data = try XCTUnwrap(TrainingCueSynthesis.waveData(buffer))
            let player = try AVAudioPlayer(data: data)
            XCTAssertEqual(player.numberOfChannels, 1)
            XCTAssertEqual(player.duration, Double(buffer.frameLength) / format.sampleRate, accuracy: 0.001)
            XCTAssertTrue(data.dropFirst(44).contains { $0 != 0 }, sound.rawValue)
        }
    }

    func testNoPhantomRestOrStackedCueAcrossSets() throws {
        let plan = QuickInterval(work: 2, rest: 2, rounds: 2, sets: 2, setRest: 3, prepare: 2)
        let schedule = try XCTUnwrap(QuickIntervalSchedule(plan))
        let timeline = schedule.timeline
        XCTAssertEqual(timeline.duration, 15)
        XCTAssertEqual(schedule.signals.map(\.time), [-2, -1, 0, 2, 3, 4, 6, 7, 8, 9, 11, 12, 13, 15])
        XCTAssertEqual(schedule.signals.map(\.sound), [.rimSplit, .rimSplit, .rimStart, .rimRest, .rimSplit,
            .rimStart, .rimRest, .rimSplit, .rimSplit, .rimStart, .rimRest, .rimSplit, .rimStart, .rimFinish])
        XCTAssertEqual(timeline.reading(at: 6).phase, .setRest)
        XCTAssertEqual(timeline.reading(at: 9).set, 2)
        XCTAssertEqual(timeline.reading(at: 15).phase, .complete)
        let now = Date()
        XCTAssertNil(try schedule.record(at: -1, userID: "", started: now, end: now))
        let partial = try XCTUnwrap(schedule.record(at: 3, userID: "", started: now, end: now.addingTimeInterval(30)))
        XCTAssertFalse(partial.completed)
        XCTAssertEqual(partial.duration, 3)
        let done = try XCTUnwrap(schedule.record(at: 18, userID: "", started: now, end: now.addingTimeInterval(34)))
        XCTAssertTrue(done.completed)
        XCTAssertEqual(done.duration, 15)
        let snapshot = try JSONDecoder().decode(IntervalTraining.self, from: Data(done.configSnapshot.utf8))
        XCTAssertEqual(snapshot.isQuickTimer, true)
        XCTAssertEqual(snapshot.groups.first?.runDistance, 0)
        XCTAssertEqual(snapshot.plannedSessionDuration(), 17)
    }

    func testTimerLimitsZeroRestAndExamples() throws {
        XCTAssertNil(QuickIntervalSchedule(QuickInterval(work: 0)))
        XCTAssertNil(QuickIntervalSchedule(QuickInterval(rounds: 100)))
        XCTAssertNil(QuickIntervalSchedule(QuickInterval(pack: "missing")))
        let zero = try XCTUnwrap(QuickIntervalSchedule(QuickInterval(work: 1, rest: 0, rounds: 2, sets: 2, setRest: 0, prepare: 0)))
        XCTAssertEqual(zero.signals.map(\.time), [0, 1, 2, 3, 4])
        for (example, expected) in zip(QuickInterval.examples, [230.0, 450, 660, 1080]) {
            let schedule = try XCTUnwrap(QuickIntervalSchedule(example))
            XCTAssertEqual(schedule.timeline.duration, expected)
            XCTAssertEqual(schedule.signals.last?.time, expected)
            XCTAssertEqual(schedule.signals.last?.sound, example.sounds[3])
        }
        XCTAssertEqual(QuickInterval.clock(3601), "1:00:01")
    }

    func testRepeatingFromHistoryRestoresOnlyTimerSettings() throws {
        let now = Date()
        for pack in SoundType.sets {
            let plan = QuickInterval(work: 43, rest: 9, rounds: 5, sets: 2, setRest: 72, prepare: 0, pack: pack.title)
            let schedule = try XCTUnwrap(QuickIntervalSchedule(plan))
            let stopped = try XCTUnwrap(schedule.record(at: 7, userID: "guest", started: now, end: now.addingTimeInterval(7)))
            let replay = try XCTUnwrap(QuickInterval.restored(from: stopped))
            XCTAssertEqual(replay, plan)
            XCTAssertNotEqual(replay.training.id, stopped.configId)
        }
        let legacy = IntervalTraining(groups: [QuickInterval().group])
        let record = try TrainingRecordFactory.makeRecord(for: legacy, userId: "guest", sessionStartedAt: now, completed: true)
        XCTAssertNil(QuickInterval.restored(from: record))
        XCTAssertNil(QuickInterval.restored(from: TrainingRecord(trainingType: .intervalTraining, configSnapshot: "bad")))
    }

    func testTapTempoRejectsBounceOutlierAndResetsAfterGap() {
        var taps = TapTempo()
        XCTAssertNil(taps.tap(at: 0))
        XCTAssertNil(taps.tap(at: 0.09))
        XCTAssertEqual(taps.tap(at: 0.5), 120)
        XCTAssertEqual(taps.tap(at: 1), 120)
        XCTAssertEqual(taps.tap(at: 1.7), 120)
        XCTAssertNil(taps.tap(at: 5))
        XCTAssertEqual(taps.tap(at: 5 + 1.0 / 3), 180)
    }

    func testMetronomeActualWaveformAcrossRatesAndLoopSeam() throws {
        for rate in [44100.0, 48000] {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
            for tone in MetronomeSettings.Timbre.allCases {
                let sample = try XCTUnwrap(TrainingCueSynthesis.render(tone.sound, format: format))
                for (bpm, beats) in [(40, 1), (123, 3), (173, 4), (240, 2)] {
                    let settings = MetronomeSettings(bpm: bpm, beats: beats, timbre: tone)
                    let loop = try XCTUnwrap(MetronomeLoop(settings, sample: sample))
                    let data = try XCTUnwrap(loop.buffer.floatChannelData?[0])
                    let n = Int(loop.buffer.frameLength)
                    XCTAssertEqual(loop.beatCount % beats, 0)
                    XCTAssertEqual(loop.period, 60 / Double(bpm), accuracy: 0.000001)
                    var onsets = [Int]()
                    for i in 0..<n where abs(data[i]) > 0.02 {
                        if i - (onsets.last ?? -Int(rate)) > Int(0.18 * rate) { onsets.append(i) }
                    }
                    XCTAssertEqual(onsets.count, loop.beatCount)
                    let first = try XCTUnwrap(onsets.first)
                    for (a, b) in zip(onsets, onsets.dropFirst() + [n + first]) {
                        XCTAssertEqual(Double(b - a) / rate, 60 / Double(bpm), accuracy: 0.0005)
                    }
                    XCTAssertEqual(data[0], 0)
                    XCTAssertEqual(data[n - 1], 0)
                }
            }
        }
    }
}
