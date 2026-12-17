import XCTest
import AVFoundation
@testable import Running

final class FieldTestSpeechRendererTests: XCTestCase {
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!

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
            guard AVSpeechSynthesisVoice(language: code == "zh" ? "zh-CN" : "en-US") != nil else { continue }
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
            try XCTSkipUnless(player.phase == .preparing, "No speech renderer available")
            if cancel { player.stop() } else { player.skipSpeech() }
            await start.value
            XCTAssertEqual(player.phase, cancel ? .idle : .running)
            XCTAssertEqual(player.scheduledTones.isEmpty, cancel)
            XCTAssertEqual(player.preparedSpeech, 0)
            XCTAssertFalse(player.voiceDropped)
        }
    }

    /// A synthesizer with no voice for a language never answers. Before the
    /// timeout this test hung for good; the coach's screen hung with it.
    func testARenderAlwaysComesBackWithinTheTimeout() async {
        let renderer = FieldTestSpeechRenderer(language: "en-US", target: format)
        let started = Date()

        let outcome = await renderer.render("Level five")

        XCTAssertLessThan(Date().timeIntervalSince(started), FieldTestSpeechRenderer.timeout + 3)
        switch outcome {
        case .buffer, .silent, .timedOut, .aborted: break
        }
    }

    func testInstalledVoiceDeliversConsecutiveAudiblePhrases() async throws {
        try XCTSkipUnless(AVSpeechSynthesisVoice.speechVoices().contains { $0.language == "en-US" },
                          "No US English voice installed")
        let renderer = FieldTestSpeechRenderer(language: "en-US", target: format)
        for phrase in ["Level five", "Level six"] {
            guard case .buffer(let buffer) = await renderer.render(phrase) else {
                return XCTFail("An installed voice must return audio for \(phrase)")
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
        let renderer = FieldTestSpeechRenderer(language: "en-US", target: format)
        let started = Date()
        let render = Task { await renderer.render("Level twenty-one, shuttle eight") }
        try? await Task.sleep(for: .milliseconds(200))

        renderer.abort()

        let outcome = await render.value
        XCTAssertLessThan(Date().timeIntervalSince(started), FieldTestSpeechRenderer.timeout)
        if case .timedOut = outcome { XCTFail("the abort, not the clock, should have ended it") }
    }
}
