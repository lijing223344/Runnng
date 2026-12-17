import XCTest
import AVFoundation
@testable import Running

final class FieldTestSpeechRendererTests: XCTestCase {
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!

    func testEveryCallIsAvailableOfflineAndFitsItsShortestWindow() async throws {
        for language in ["zh", "en"] {
            var windows = [String: TimeInterval]()
            for kind in FieldTestKind.allCases {
                for cue in FieldTestProtocol.of(kind).cues {
                    guard case .speech(let phrase) = cue.kind, let end = cue.deadline else { continue }
                    let text = FieldTestSpeechText.text(for: phrase, kind: kind, language: language)
                    windows[text] = min(windows[text] ?? .infinity, end - cue.time)
                }
            }
            XCTAssertFalse(windows.isEmpty)
            let url = try XCTUnwrap(Bundle.main.url(forResource: "field-voice-\(language)", withExtension: "plist"))
            let bank = try PropertyListDecoder().decode([String: Data].self, from: Data(contentsOf: url))
            XCTAssertEqual(Set(bank.keys), Set(windows.keys))
            let renderer = FieldTestSpeechRenderer(language: language, target: format)
            for (text, window) in windows.sorted(by: { $0.key < $1.key }) {
                guard case .buffer(let buffer) = await renderer.render(text) else {
                    XCTFail("Missing audio for \(text)")
                    continue
                }
                XCTAssertEqual(buffer.format, format, text)
                XCTAssertLessThanOrEqual(Double(buffer.frameLength) / format.sampleRate, window, text)
                let channel = try XCTUnwrap(buffer.floatChannelData?[0])
                let frames = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
                XCTAssertTrue(frames.contains { abs($0) > 0.01 }, text)
                XCTAssertTrue(frames.allSatisfy { $0.isFinite && abs($0) <= 1 }, text)
            }
            print("OFFLINE_VOICE language=\(language) calls=\(windows.count)")
        }
    }

    func testLanguageDoesNotDependOnUIAndSettingsRoundTrip() throws {
        XCTAssertEqual(FieldTestSpeechText.text(for: .level("15"), kind: .yoyoIR1, language: "zh"), "第 15 级")
        XCTAssertEqual(FieldTestSpeechText.text(for: .level("15"), kind: .yoyoIR1, language: "en"), "Level 15")
        XCTAssertEqual(FieldTestSpeechText.text(for: .countIn(3), kind: .ift28m, language: "zh"), "三")
        XCTAssertEqual(FieldTestSpeechText.text(for: .countIn(1), kind: .ift28m, language: "en"), "One")
        var settings = FieldTestSettings()
        settings.voiceLanguage = .english
        let decoded = try JSONDecoder().decode(FieldTestSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.voiceLanguage.resolved(appLanguage: "zh"), "en")
        XCTAssertEqual(FieldVoiceLanguage.mandarin.resolved(appLanguage: "en"), "zh")
    }

    func testPhraseHasNoGapsAtCallbackBoundariesOrHardEdges() throws {
        let source = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1))
        var bytes = Data()
        for n in 0..<16 {
            let chunk = (0..<511).map { Float(0.45 * sin(2 * .pi * 440 * Double(511 * n + $0) / 22050)) }
            bytes.append(chunk.withUnsafeBytes { Data($0) })
        }
        let out = try XCTUnwrap(FieldTestSpeechRenderer.joined(bytes, source: source, into: format))
        let x = try XCTUnwrap(out.floatChannelData?[0])
        let end = Int(out.frameLength)
        XCTAssertEqual(x[0], 0)
        XCTAssertEqual(x[end - 1], 0)
        XCTAssertEqual(Double(end) / 48000, 8176.0 / 22050, accuracy: 0.001)
        for j in 1..<16 {
            let offset = Int((Double(j * 511) * 48000 / 22050).rounded())
            let slope = (offset-25...offset+25).map { abs(x[$0] - x[$0-1]) }.max() ?? 1
            XCTAssertLessThan(slope, 0.1)
        }
        XCTAssertNil(FieldTestSpeechRenderer.joined(Data(count: 4096), source: source, into: format))
    }

    @MainActor
    func testOpeningPreviewPlaysOnlyTheStartAndKeepsUserVolume() async {
        let sound = SoundManager.shared
        let previous = sound.volume
        sound.setVolume(0)
        sound.beginTrainingRuntimeSupport()
        defer { sound.endTrainingRuntimeSupport(); sound.setVolume(previous) }
        XCTAssertEqual(sound.volume, 0)
        for code in ["en", "zh"] {
            let player = FieldTestAudioController(test: .of(.yoyoIR1), language: code, preview: true, sound: sound)
            await player.start()
            XCTAssertEqual(player.scheduledTones.map(\.cue.time), [0])
            XCTAssertEqual(player.preparedSpeech, 5)
            XCTAssertFalse(player.voiceDropped, code)
            player.stop()
            XCTAssertEqual(player.phase, .idle)
        }
    }

    @MainActor
    func testCancellingOrSkippingPreparationCannotRestartSpeech() async throws {
        let sound = SoundManager.shared
        let previous = sound.volume
        sound.setVolume(0)
        sound.beginTrainingRuntimeSupport()
        defer { sound.endTrainingRuntimeSupport(); sound.setVolume(previous) }
        for cancel in [false, true] {
            let player = FieldTestAudioController(test: .of(.yoyoIR1), language: "en", sound: sound)
            defer { player.stop() }
            let start = Task { await player.start() }
            while player.phase == .idle { await Task.yield() }
            XCTAssertEqual(player.phase, .preparing)
            if cancel { player.stop() } else { player.skipSpeech() }
            await start.value
            XCTAssertEqual(player.phase, cancel ? .idle : .running)
            XCTAssertEqual(player.scheduledTones.isEmpty, cancel)
            XCTAssertEqual(player.preparedSpeech, 0)
            XCTAssertFalse(player.voiceDropped)
        }
    }

    func testARenderAlwaysComesBackWithinTheTimeout() async {
        let renderer = FieldTestSpeechRenderer(language: "en-US", target: format)
        let started = Date()

        let outcome = await renderer.render("unknown call")

        XCTAssertLessThan(Date().timeIntervalSince(started), FieldTestSpeechRenderer.timeout + 3)
        guard case .silent = outcome else { return XCTFail("An unknown call must never play a different phrase") }
    }

    func testInstalledVoiceDeliversConsecutiveAudiblePhrases() async throws {
        let renderer = FieldTestSpeechRenderer(language: "en-US", target: format)
        for phrase in ["Level 5", "Level 6"] {
            guard case .buffer(let buffer) = await renderer.render(phrase) else {
                return XCTFail("The bundled voice must return audio for \(phrase)")
            }
            let channel = try XCTUnwrap(buffer.floatChannelData?[0])
            XCTAssertGreaterThan(buffer.frameLength, 0)
            let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            XCTAssertTrue(samples.contains { abs($0) > 0.01 })
            let next = FieldTestSpeechRenderer(language: "en-US", target: format)
            guard case .buffer(let repeated) = await next.render(phrase) else {
                return XCTFail("A repeat preparation must still return the phrase")
            }
            XCTAssertTrue(repeated === buffer)
        }
    }

    func testAbortingARenderEndsTheWaitAtOnce() async {
        let queue = DispatchQueue(label: "test.suspended.voice")
        queue.suspend()
        defer { queue.resume() }
        let renderer = FieldTestSpeechRenderer(language: "en-US", target: format, queue: queue)
        let started = Date()
        let render = Task { await renderer.render("Level 21") }
        try? await Task.sleep(for: .milliseconds(200))

        renderer.abort()

        let outcome = await render.value
        XCTAssertLessThan(Date().timeIntervalSince(started), FieldTestSpeechRenderer.timeout)
        guard case .aborted = outcome else { return XCTFail("The suspended read must be cancelled") }
    }
}
