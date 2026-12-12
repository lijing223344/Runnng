import XCTest
import AVFoundation
@testable import Running

final class FieldTestSpeechRendererTests: XCTestCase {
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!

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
