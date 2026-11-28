import AVFoundation
import Combine
import Foundation

// MARK: - Host clock
//
// The audio engine schedules on the host clock, whose ticks are not
// nanoseconds: 24 MHz on current iPhones and on Apple Silicon. Every change
// between seconds and ticks goes through here, so nothing assumes 1 GHz.

nonisolated enum FieldTestHostClock {
    /// Host clock ticks in one second.
    static let ticksPerSecond: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        // numer / denom is the number of nanoseconds in a tick.
        return Double(info.denom) * 1e9 / Double(info.numer)
    }()

    /// Seconds on the host clock since it started. It only moves forward.
    static var now: TimeInterval {
        Double(mach_absolute_time()) / ticksPerSecond
    }

    /// The host time a number of seconds after `base` ticks.
    static func ticks(after seconds: TimeInterval, from base: UInt64 = mach_absolute_time()) -> UInt64 {
        base + UInt64(max(0, seconds) * ticksPerSecond)
    }
}

// MARK: - Cue schedule

nonisolated enum FieldTestSchedule {
    nonisolated struct Planned: Hashable {
        var cue: FieldTestCue
        var start: TimeInterval
    }

    /// When each cue should actually start, counting from `time`: a tone on its
    /// own moment, a call as late as its deadline allows but never before its cue.
    /// Whatever is already over is left out.
    static func plan(_ cues: [FieldTestCue], from time: TimeInterval,
                     speechDuration: (FieldTestCue.Kind.Speech) -> TimeInterval) -> [Planned] {
        var planned: [Planned] = []
        for cue in cues {
            switch cue.kind {
            case .speech(let speech):
                guard let deadline = cue.deadline, deadline > time else { continue }
                let start = max(cue.time, deadline - speechDuration(speech), time)
                planned.append(Planned(cue: cue, start: start))
            case .beep, .levelStart, .stageEnd, .finished, .countdown:
                guard cue.time >= time - 0.001 else { continue }
                planned.append(Planned(cue: cue, start: cue.time))
            }
        }
        return planned
    }
}

// MARK: - Tones

nonisolated enum FieldTestTone: Hashable, CaseIterable {
    case beep, levelStart, stageEnd, finished, countdown

    static func tone(for cue: FieldTestCue) -> FieldTestTone? {
        switch cue.kind {
        case .beep: return .beep
        case .levelStart: return .levelStart
        case .stageEnd: return .stageEnd
        case .finished: return .finished
        case .countdown: return .countdown
        case .speech: return nil
        }
    }

    /// The official recordings use one note for a line beep and a rising pair to
    /// open a speed level, which is all an athlete needs to tell them apart.
    var notes: [(frequency: Double, duration: TimeInterval)] {
        switch self {
        case .beep: return [(350, 0.14)]
        case .levelStart: return [(350, 0.2), (500, 0.1)]
        case .stageEnd: return [(500, 0.3)]
        case .finished: return [(660, 0.12), (520, 0.12), (392, 0.24)]
        case .countdown: return [(880, 0.1)]
        }
    }
}

nonisolated enum FieldTestTones {
    /// One buffer per tone, in the format the audio engine runs.
    static func make(format: AVAudioFormat) -> [FieldTestTone: AVAudioPCMBuffer] {
        var buffers: [FieldTestTone: AVAudioPCMBuffer] = [:]
        for tone in FieldTestTone.allCases {
            if let buffer = render(tone.notes, format: format) { buffers[tone] = buffer }
        }
        return buffers
    }

    /// Square-wave-like partials (1, 1/3, 1/5, 1/7) as measured on the reference
    /// beeps, with a short attack and release per note so the edges do not click.
    private static func sample(_ frequency: Double, at t: Double) -> Double {
        let angle = 2 * Double.pi * frequency * t
        return sin(angle) + 0.25 * sin(3 * angle) + 0.16 * sin(5 * angle) + 0.1 * sin(7 * angle)
    }

    private static func render(_ notes: [(frequency: Double, duration: TimeInterval)], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        let attack = Int(rate * 0.004), release = Int(rate * 0.03)
        let frames = notes.reduce(0) { $0 + Int(rate * $1.duration) }
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        var cursor = 0
        var peak: Double = 0
        for note in notes {
            let length = Int(rate * note.duration)
            for i in 0..<length {
                var envelope = 1.0
                if i < attack { envelope = Double(i) / Double(max(1, attack)) }
                if length - i < release { envelope = Double(length - i) / Double(max(1, release)) }
                let value = sample(note.frequency, at: Double(i) / rate) * envelope
                data[cursor] = Float(value)
                peak = max(peak, abs(value))
                cursor += 1
            }
        }
        guard peak > 0 else { return nil }
        let gain = 0.9 / peak
        for i in 0..<frames { data[i] *= Float(gain) }
        return buffer
    }
}

// MARK: - Speech

enum FieldTestSpeechText {
    static func text(for speech: FieldTestCue.Kind.Speech, kind: FieldTestKind) -> String {
        switch speech {
        case .intro: return kind.nameKey.localized
        case .level(let label): return String(format: "field_test_speech_level".localized, label)
        case .speed(let speed): return String(format: "field_test_speech_speed".localized, speedText(speed))
        case .finished: return "field_test_speech_finished".localized
        }
    }

    /// "13.5", and "13" for a whole number.
    nonisolated static func speedText(_ speed: Double) -> String {
        speed.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(speed)) : String(speed)
    }
}

/// Renders short phrases once with the on-device voice and hands back one buffer
/// in the engine's format. Nothing leaves the device.
nonisolated final class FieldTestSpeechRenderer {
    // The synthesizer hands its buffers over on one of its own queues.
    private nonisolated final class ChunkBox {
        var chunks: [AVAudioPCMBuffer] = []
    }

    private let synthesizer = AVSpeechSynthesizer()
    private let target: AVAudioFormat
    private let voice: AVSpeechSynthesisVoice?

    init(language: String, target: AVAudioFormat) {
        self.target = target
        let installed = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(language) }
        // Prefer the fuller voice when the user has downloaded one (premium > enhanced > default).
        voice = installed.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: language)
    }

    func render(_ text: String) async -> AVAudioPCMBuffer? {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        let box = ChunkBox()
        let target = target
        return await withCheckedContinuation { continuation in
            synthesizer.write(utterance) { buffer in
                if let buffer = buffer as? AVAudioPCMBuffer {
                    box.chunks.append(buffer)
                } else {
                    continuation.resume(returning: Self.joined(box.chunks, into: target))
                }
            }
        }
    }

    /// Converts every chunk to the engine's format and splices them into one buffer.
    private static func joined(_ chunks: [AVAudioPCMBuffer], into target: AVAudioFormat) -> AVAudioPCMBuffer? {
        var samples: [Float] = []
        for chunk in chunks {
            guard let converted = convert(chunk, to: target), let data = converted.floatChannelData?[0] else { continue }
            samples.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(converted.frameLength)))
        }
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(samples.count)),
              let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (index, value) in samples.enumerated() { data[index] = value }
        return buffer
    }

    private static func convert(_ source: AVAudioPCMBuffer, to target: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard source.format != target else { return source }
        guard let converter = AVAudioConverter(from: source.format, to: target) else { return nil }
        let ratio = target.sampleRate / source.format.sampleRate
        let capacity = AVAudioFrameCount(Double(source.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var provided = false
        var error: NSError?
        _ = converter.convert(to: output, error: &error) { _, status in
            if provided {
                status.pointee = .endOfStream
                return nil
            }
            provided = true
            status.pointee = .haveData
            return source
        }
        return error == nil ? output : nil
    }
}

// MARK: - Controller

/// Plays one field test protocol on the audio clock and reports where the test is.
///
/// Every cue is queued on dedicated player nodes against the host clock before the
/// first tone, so a beep lands on its sample however long the test runs and however
/// busy the main thread is. Speech is rendered once per phrase before the start and
/// placed to be over by its deadline. With audio disabled (UI tests) only the clock
/// runs, at `timeScale` times the real speed.
@MainActor
final class FieldTestAudioController: ObservableObject {
    enum Phase: Equatable { case idle, preparing, running, paused, finished }

    let test: FieldTestProtocol

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: FieldTestProgress
    @Published private(set) var preparedSpeech = 0
    @Published private(set) var speechTotal = 0
    /// False when no audio could be started, so the test runs on the clock alone.
    @Published private(set) var isAudible = true

    private let sound: SoundManager
    private let speechLanguage: String
    private let timeScale: Double
    /// False for beeps only, when the coach turns the voice off.
    private let speaks: Bool
    private var tonePlayer: AVAudioPlayerNode?
    private var speechPlayer: AVAudioPlayerNode?
    private var tones: [FieldTestTone: AVAudioPCMBuffer] = [:]
    private var speech: [FieldTestCue.Kind.Speech: AVAudioPCMBuffer] = [:]
    private var renderer: FieldTestSpeechRenderer?
    private var anchorHost: TimeInterval = 0
    private var anchorTime: TimeInterval = 0
    private var pausedAt: TimeInterval = 0
    private var ticker: Timer?
    private var interruptionObserver: NSObjectProtocol?

    init(test: FieldTestProtocol, language: String, timeScale: Double = 1, speaks: Bool = true, sound: SoundManager) {
        self.test = test
        self.speechLanguage = language
        self.timeScale = timeScale
        self.speaks = speaks
        self.sound = sound
        progress = test.progress(at: -test.leadIn)
    }

    /// A call or Siri taking the speaker stops the engine and drops the queue:
    /// hold the test where it is until the coach resumes it.
    private func observeInterruptions() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let rawType = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) ?? 0
            // Delivered on the main queue, so the controller is reachable.
            MainActor.assumeIsolated {
                if AVAudioSession.InterruptionType(rawValue: rawType) == .began { self?.pause() }
            }
        }
    }

    /// Seconds since the first start cue; negative during the lead-in. It
    /// stands still while paused, so a tap made during a pause is read against
    /// the moment the coach saw, not against the clock that kept running.
    var currentTime: TimeInterval {
        switch phase {
        case .idle, .preparing:
            return -test.leadIn
        case .paused:
            return pausedAt
        case .running, .finished:
            return anchorTime + (FieldTestHostClock.now - anchorHost) * timeScale
        }
    }

    func start() async {
        guard phase == .idle else { return }
        observeInterruptions()
        tonePlayer = sound.makeCuePlayer()
        speechPlayer = tonePlayer == nil ? nil : sound.makeCuePlayer()
        isAudible = tonePlayer != nil
        tones = FieldTestTones.make(format: sound.cueFormat)
        if isAudible && speaks {
            await prepareSpeech()
            // stop() may have been called while the voice was still rendering.
            guard phase == .preparing else { return }
        }
        anchorTime = -test.leadIn
        schedule(from: anchorTime)
        phase = .running
        startTicker()
    }

    /// Renders every phrase the test will say, in the order it says them.
    private func prepareSpeech() async {
        phase = .preparing
        let renderer = FieldTestSpeechRenderer(language: speechLanguage, target: sound.cueFormat)
        self.renderer = renderer
        var seen: Set<FieldTestCue.Kind.Speech> = []
        let phrases = test.cues.compactMap { cue -> FieldTestCue.Kind.Speech? in
            guard case .speech(let phrase) = cue.kind, !seen.contains(phrase) else { return nil }
            seen.insert(phrase)
            return phrase
        }
        speechTotal = phrases.count
        for phrase in phrases {
            guard phase == .preparing else { return }
            let text = FieldTestSpeechText.text(for: phrase, kind: test.kind)
            if let buffer = await renderer.render(text) { speech[phrase] = buffer }
            preparedSpeech += 1
        }
    }

    /// Queues everything still ahead of `time` against a fresh host-time anchor.
    private func schedule(from time: TimeInterval) {
        // Buffers go out `lead` late so the first is never in the past when it is
        // queued; the anchor is shifted by the same amount, so the clock reads
        // `time` right now and stays in step with what is heard.
        let lead = 0.3
        let base = mach_absolute_time()
        anchorHost = Double(base) / FieldTestHostClock.ticksPerSecond - lead
        anchorTime = time - lead * timeScale
        guard let tonePlayer else { return }
        let planned = FieldTestSchedule.plan(test.cues, from: time) { self.duration(of: self.speech[$0]) }
        for item in planned {
            let host = AVAudioTime(hostTime: FieldTestHostClock.ticks(
                after: lead + (item.start - time) / timeScale, from: base
            ))
            switch item.cue.kind {
            case .speech(let phrase):
                if let buffer = speech[phrase] { speechPlayer?.scheduleBuffer(buffer, at: host) }
            case .beep, .levelStart, .stageEnd, .finished, .countdown:
                if let tone = FieldTestTone.tone(for: item.cue), let buffer = tones[tone] {
                    tonePlayer.scheduleBuffer(buffer, at: host)
                }
            }
        }
    }

    private func duration(of buffer: AVAudioPCMBuffer?) -> TimeInterval {
        guard let buffer else { return 0 }
        return Double(buffer.frameLength) / buffer.format.sampleRate
    }

    func pause() {
        guard phase == .running else { return }
        pausedAt = currentTime
        tonePlayer?.stop()
        speechPlayer?.stop()
        ticker?.invalidate()
        ticker = nil
        progress = test.progress(at: pausedAt)
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        schedule(from: pausedAt)
        phase = .running
        startTicker()
    }

    /// Ends the test and releases the players; `progress` keeps the last state.
    func stop() {
        ticker?.invalidate()
        ticker = nil
        sound.releaseCuePlayer(tonePlayer)
        sound.releaseCuePlayer(speechPlayer)
        tonePlayer = nil
        speechPlayer = nil
        renderer = nil
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
        phase = .idle
    }

    private func startTicker() {
        ticker?.invalidate()
        // Fires on the main run loop, so the readout stays on the actor without a hop.
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func tick() {
        progress = test.progress(at: currentTime)
        if progress.phase == .finished {
            ticker?.invalidate()
            ticker = nil
            tonePlayer?.stop()
            speechPlayer?.stop()
            phase = .finished
        }
    }
}
