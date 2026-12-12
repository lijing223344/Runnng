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
                let duration = speechDuration(speech)
                // Never let a long voice or a late resume obscure a pacing signal.
                guard duration > 0, max(cue.time, time) + duration <= deadline + 1e-9 else { continue }
                let start = max(cue.time, deadline - duration, time)
                planned.append(Planned(cue: cue, start: start))
            case .beep, .levelStart, .shuttleStart, .stageEnd, .finished, .countdown:
                guard cue.time >= time - 0.001 else { continue }
                planned.append(Planned(cue: cue, start: cue.time))
            }
        }
        return planned
    }

    /// The grace a buffer is given before it goes out, so it is never queued in
    /// the past. Only a tone closer than this makes the clock wait.
    static let lead: TimeInterval = 0.3

    /// How long the clock is held before it runs on from `time`. A tone due at
    /// once cannot sound at once — it has a lead's grace — so the clock waits
    /// the part of the lead that tone needs, and it then sounds on its reading.
    /// A tone further off needs no wait: the clock carries on from where it stood.
    static func hold(clock time: TimeInterval, firstToneAt next: TimeInterval?, timeScale: Double = 1) -> TimeInterval {
        guard let next else { return 0 }
        return max(0, lead - (next - time) / timeScale)
    }

    /// The host tick at which a cue planned for `start` is to begin, when the
    /// test clock read `time` at host tick `base` and the clock was held for
    /// `hold`. Everything between the protocol's seconds and the engine's clock
    /// goes through this one sum.
    static func hostTime(for start: TimeInterval, clock time: TimeInterval, atBase base: UInt64,
                         hold: TimeInterval, timeScale: Double = 1) -> UInt64 {
        base + FieldTestHostClock.ticks(after: hold + (start - time) / timeScale, from: 0)
    }

    /// Where the clock is anchored so that it stays in step with what is heard:
    /// held for `hold` from the host tick `base`. A buffer planned for `start`
    /// then sounds when the clock reads `start`.
    static func anchor(clock time: TimeInterval, atBase base: UInt64, hold: TimeInterval, timeScale: Double = 1)
        -> (host: TimeInterval, time: TimeInterval) {
        (Double(base) / FieldTestHostClock.ticksPerSecond, time - hold * timeScale)
    }

    /// The test clock a buffer planned for `start` sounds on: `start`.
    static func clockReading(forHost host: UInt64, anchoredAt anchor: (host: TimeInterval, time: TimeInterval),
                             timeScale: Double = 1) -> TimeInterval {
        anchor.time + (Double(host) / FieldTestHostClock.ticksPerSecond - anchor.host) * timeScale
    }
}

// MARK: - Tones

nonisolated enum FieldTestTone: Hashable, CaseIterable {
    case beep, levelStart, stageEnd, finished, countdown

    static func tone(for cue: FieldTestCue) -> FieldTestTone? {
        switch cue.kind {
        case .beep: return .beep
        case .levelStart, .shuttleStart: return .levelStart
        case .stageEnd: return .stageEnd
        case .finished: return .finished
        case .countdown: return .countdown
        case .speech: return nil
        }
    }

    /// Each Yo-Yo shuttle has its own up / single / down pattern, even
    /// within one speed level. Only the spoken level changes between blocks.
    func notes(for family: FieldTestFamily) -> [(frequency: Double, duration: TimeInterval)] {
        switch self {
        case .beep:
            switch family {
            case .intermittentFitness: return [(571.7, 0.61)]
            case .yoyo: return [(350, 0.245)]
            case .shuttleBeep: return [(463.2, 0.304)]
            }
        case .levelStart:
            switch family {
            case .intermittentFitness: return [(571.7, 0.61)]
            case .yoyo: return [(400, 0.125), (460, 0.125)]
            case .shuttleBeep: return [(157, 0.715)]
            }
        case .stageEnd:
            switch family {
            case .intermittentFitness: return []
            case .yoyo: return [(460, 0.125), (400, 0.125)]
            case .shuttleBeep: return [(500, 0.3)]
            }
        case .finished:
            if family == .shuttleBeep { return [(157, 0.715)] }
            return [(660, 0.12), (520, 0.12), (392, 0.24)]
        case .countdown: return [(880, 0.1)]
        }
    }

    /// Notes sounded together, as the 30-15's end-of-stage sound is: measured on
    /// the recording as D5, A5 and A6 at about equal weight. Nil for every other tone.
    func chord(for family: FieldTestFamily) -> (frequencies: [Double], duration: TimeInterval)? {
        guard self == .stageEnd, family == .intermittentFitness else { return nil }
        return ([588, 880, 1757], 0.9)
    }

    /// How long the tone sounds, as the tests play it.
    func length(for family: FieldTestFamily) -> TimeInterval {
        chord(for: family)?.duration ?? notes(for: family).reduce(0) { $0 + $1.duration }
    }
}

extension FieldTestCue.Kind {
    /// How long the tone of this cue sounds; nil for speech.
    func toneLength(for family: FieldTestFamily) -> TimeInterval? {
        FieldTestTone.tone(for: FieldTestCue(time: 0, kind: self, deadline: nil))?.length(for: family)
    }
}

nonisolated enum FieldTestTones {
    /// One buffer per tone, in the format the audio engine runs, sounding as the
    /// test's own recordings do.
    static func make(format: AVAudioFormat, family: FieldTestFamily, classicYoYo: Bool = false) -> [FieldTestTone: AVAudioPCMBuffer] {
        var buffers: [FieldTestTone: AVAudioPCMBuffer] = [:]
        for tone in FieldTestTone.allCases {
            if family == .yoyo, classicYoYo {
                // The classic tracks mark changes of level only. All other
                // onsets use one short beep, including departures within a level.
                let notes: [(frequency: Double, duration: TimeInterval)]
                switch tone {
                case .levelStart: notes = [(350, 0.18), (500, 0.12)]
                case .beep, .stageEnd: notes = [(350, 0.14)]
                case .finished, .countdown: notes = tone.notes(for: .yoyo)
                }
                buffers[tone] = render(notes, family: .yoyo, format: format)
            } else if let chord = tone.chord(for: family) {
                if let buffer = renderChord(chord.frequencies, duration: chord.duration, format: format) { buffers[tone] = buffer }
            } else if let buffer = render(tone.notes(for: family), family: family, format: format) {
                buffers[tone] = buffer
            }
        }
        return buffers
    }

    /// Shape the overtones directly. The IFT line sound has a softer
    /// third and fifth than the nearly square Yo-Yo signals.
    private static func sample(_ frequency: Double, at t: Double, family: FieldTestFamily) -> Double {
        let angle = 2 * Double.pi * frequency * t
        if family == .shuttleBeep, frequency == 157 {
            // The level horn carries on small speakers through its upper partials.
            let body = sin(angle) + 0.78 * sin(2 * angle) + 0.48 * sin(3 * angle)
            return tanh(3 * (body + 0.19 * sin(7 * angle)))
        }
        if family != .intermittentFitness { return tanh(4 * sin(angle)) }
        return sin(angle) + 0.27 * sin(3 * angle) + 0.105 * sin(5 * angle) + 0.04 * sin(7 * angle)
    }

    /// How hard the partials are driven into the clipper.
    private static let drive = 2.5
    /// Just under full scale: nothing clips after the mixer, however the volume is set.
    private static let level = 0.95

    private static func render(_ notes: [(frequency: Double, duration: TimeInterval)], family: FieldTestFamily, format: AVAudioFormat) -> AVAudioPCMBuffer? {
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
                if length - i < release { envelope = Double(length - 1 - i) / Double(max(1, release)) }
                let value = sample(note.frequency, at: Double(i) / rate, family: family) * envelope
                data[cursor] = Float(value)
                peak = max(peak, abs(value))
                cursor += 1
            }
        }
        guard peak > 0 else { return nil }
        let gain = level / peak
        for i in 0..<frames { data[i] *= Float(gain) }
        return buffer
    }

    /// Several pure notes at once, a little driven so the chord carries as far as a beep.
    private static func renderChord(_ frequencies: [Double], duration: TimeInterval, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        let attack = Int(rate * 0.004), release = Int(rate * 0.03)
        let frames = Int(rate * duration)
        guard frames > 0, !frequencies.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        var peak: Double = 0
        for i in 0..<frames {
            let t = Double(i) / rate
            let sum = frequencies.reduce(0.0) { $0 + sin(2 * Double.pi * $1 * t) } / Double(frequencies.count)
            var envelope = 1.0
            if i < attack { envelope = Double(i) / Double(max(1, attack)) }
            if frames - i < release { envelope = Double(frames - 1 - i) / Double(max(1, release)) }
            let value = tanh(Self.drive * sum) / tanh(Self.drive) * envelope
            data[i] = Float(value)
            peak = max(peak, abs(value))
        }
        guard peak > 0 else { return nil }
        let gain = level / peak
        for i in 0..<frames { data[i] *= Float(gain) }
        return buffer
    }

    /// Peak and RMS of a tone's steady part, as fractions of full scale.
    static func levels(_ buffer: AVAudioPCMBuffer) -> (peak: Double, rms: Double) {
        guard let data = buffer.floatChannelData?[0] else { return (0, 0) }
        let frames = Int(buffer.frameLength)
        // Leave the ramps at either end out of the RMS: they are there not to click.
        let rate = buffer.format.sampleRate
        let ramp = Int(rate * 0.04)
        guard frames > 2 * ramp else { return (0, 0) }
        var peak: Double = 0
        var sum: Double = 0
        for i in ramp..<(frames - ramp) {
            let value = Double(data[i])
            peak = max(peak, abs(value))
            sum += value * value
        }
        return (peak, (sum / Double(frames - 2 * ramp)).squareRoot())
    }
}

// MARK: - Speech

enum FieldTestSpeechText {
    static func text(for speech: FieldTestCue.Kind.Speech, kind: FieldTestKind) -> String {
        switch speech {
        case .intro:
            if kind.family == .intermittentFitness {
                return (kind == .ift28m10 ? "field_test_ift_intro_b" : "field_test_ift_intro_a").localized
            }
            return kind.nameKey.localized
        case .line(let line): return String(format: "field_test_ift_line".localized, line.rawValue)
        case .level(let label): return String(format: "field_test_speech_level".localized, label)
        case .speed(let speed): return String(format: "field_test_speech_speed".localized, speedText(speed))
        case .quickSpeed(let speed): return String(format: "field_test_speech_speed_quick".localized, speedText(speed))
        case .finished: return "field_test_speech_finished".localized
        }
    }

    /// "13.5", and "13" for a whole number.
    nonisolated static func speedText(_ speed: Double) -> String {
        Int(exactly: speed).map(String.init) ?? String(speed)
    }
}

/// Renders short phrases once with the on-device voice and hands back one buffer
/// in the engine's format. Nothing leaves the device.
nonisolated final class FieldTestSpeechRenderer {
    // The joined buffer is privately allocated, fully filled before delivery,
    // and never written to after it leaves the render callback.
    enum Outcome: @unchecked Sendable {
        case buffer(AVAudioPCMBuffer)
        /// The voice had nothing to say for this phrase.
        case silent
        /// Nothing came back in time: the voice is not to be had on this device, now.
        case timedOut
        /// The coach chose not to wait for it.
        case aborted
    }

    /// How long one phrase may take. A synthesizer with no voice for the
    /// language never answers at all, and a coach on the field cannot wait.
    static let timeout: TimeInterval = 6

    // The synthesizer hands its buffers over on one of its own queues.
    private nonisolated final class ChunkBox {
        var chunks: [AVAudioPCMBuffer] = []
        var ended = false
    }

    /// Hands one continuation back exactly once, whichever of the synthesizer,
    /// the timeout and the abort comes first — on whatever thread they arrive.
    private nonisolated final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var pending: CheckedContinuation<Outcome, Never>?
        private var early: Outcome?
        private var finished = false

        func hold(_ continuation: CheckedContinuation<Outcome, Never>) {
            lock.lock()
            if let early {
                finished = true
                self.early = nil
                lock.unlock()
                continuation.resume(returning: early)
            } else {
                pending = continuation
                lock.unlock()
            }
        }

        func resume(returning outcome: Outcome) {
            lock.lock()
            if finished {
                lock.unlock()
            } else if let pending {
                finished = true
                self.pending = nil
                lock.unlock()
                pending.resume(returning: outcome)
            } else {
                early = outcome
                lock.unlock()
            }
        }
    }

    private let synthesizer = AVSpeechSynthesizer()
    private let target: AVAudioFormat
    private let voice: AVSpeechSynthesisVoice?
    private let lock = NSLock()
    private var current: Once?

    init(language: String, target: AVAudioFormat) {
        self.target = target
        // Match the spoken language before comparing quality. A premium
        // Cantonese voice should not override Mandarin for Simplified Chinese.
        let locale = language == "zh" ? "zh-CN" : (language == "en" ? "en-US" : language)
        let installed = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == locale }
        voice = installed.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: locale)
    }

    func render(_ text: String) async -> Outcome {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        let box = ChunkBox()
        let target = target
        let once = Once()
        lock.withLock { current = once }
        defer {
            lock.withLock {
                if current === once { current = nil }
            }
        }
        return await withCheckedContinuation { continuation in
            once.hold(continuation)
            synthesizer.write(utterance) { buffer in
                // The final callback can be an empty PCM buffer, sometimes
                // repeated. Append audio only and complete the phrase once.
                guard !box.ended else { return }
                if let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 {
                    box.chunks.append(buffer)
                    return
                }
                box.ended = true
                if let joined = Self.joined(box.chunks, into: target) {
                    once.resume(returning: .buffer(joined))
                } else {
                    once.resume(returning: .silent)
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(Self.timeout))
                once.resume(returning: .timedOut)
            }
        }
    }

    /// Stops waiting for the phrase being rendered.
    func abort() {
        lock.lock()
        let once = current
        lock.unlock()
        once?.resume(returning: .aborted)
        synthesizer.stopSpeaking(at: .immediate)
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
        // One level whatever voice the device has, so a call is never a murmur
        // under the tones: set well under full scale, nothing to clip.
        let peak = samples.map { abs($0) }.max() ?? 0
        let gain = peak > 0 ? Float(Self.speechLevel) / peak : 1
        for (index, value) in samples.enumerated() { data[index] = value * gain }
        return buffer
    }

    /// What a rendered call peaks at, as a fraction of full scale.
    nonisolated static let speechLevel: Float = 0.8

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
    /// The voice was wanted but could not be had: the tones carry the test alone.
    @Published private(set) var voiceDropped = false

    private let sound: SoundManager
    private let speechLanguage: String
    private let timeScale: Double
    /// False for beeps only, when the coach turns the voice off.
    private let speaks: Bool
    private let classicYoYo: Bool
    private var tonePlayer: AVAudioPlayerNode?
    private var speechPlayer: AVAudioPlayerNode?
    private var tones: [FieldTestTone: AVAudioPCMBuffer] = [:]
    private var speech: [FieldTestCue.Kind.Speech: AVAudioPCMBuffer] = [:]
    private var renderer: FieldTestSpeechRenderer?
    private var anchorHost: TimeInterval = 0
    private var anchorTime: TimeInterval = 0
    private var playbackEnd: TimeInterval = 0
    private var pausedAt: TimeInterval = 0
    private var ticker: Timer?
    private var interruptionObserver: NSObjectProtocol?

    init(test: FieldTestProtocol, language: String, timeScale: Double = 1, speaks: Bool = true, classicYoYo: Bool = true, sound: SoundManager) {
        self.test = test
        self.speechLanguage = language
        self.timeScale = timeScale
        self.speaks = speaks
        self.classicYoYo = classicYoYo && test.kind.family == .yoyo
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
        speechPlayer = speaks && tonePlayer != nil ? sound.makeCuePlayer() : nil
        isAudible = tonePlayer != nil
        tones = FieldTestTones.make(format: sound.cueFormat, family: test.kind.family, classicYoYo: classicYoYo)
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

    /// Renders every phrase the test will say, in the order it says them. Ends
    /// early — with the tones to carry the test — when the voice does not come.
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
            switch await renderer.render(text) {
            case .buffer(let buffer):
                speech[phrase] = buffer
                preparedSpeech += 1
            case .silent:
                voiceDropped = true
                preparedSpeech += 1
            // Nothing comes back from a synthesizer without the voice, so the
            // phrases after the first would each wait their turn for nothing.
            case .timedOut:
                voiceDropped = true
                return
            // The coach asked to start; what was rendered already still plays.
            case .aborted:
                return
            }
        }
    }

    /// Starts on the tones without waiting for the rest of the voice.
    func skipSpeech() {
        guard phase == .preparing else { return }
        renderer?.abort()
    }

    /// Queues everything still ahead of `time` against a fresh host-time anchor.
    private func schedule(from time: TimeInterval) {
        let base = mach_absolute_time()
        scheduledTones.removeAll()
        playbackEnd = test.endTime
        let planned = FieldTestSchedule.plan(test.cues, from: time) { self.duration(of: self.speech[$0]) * timeScale }
        // With nothing to play the clock is all there is, and it does not wait.
        let next = tonePlayer == nil ? nil : planned.first { FieldTestTone.tone(for: $0.cue) != nil }?.start
        let hold = FieldTestSchedule.hold(clock: time, firstToneAt: next, timeScale: timeScale)
        let anchor = FieldTestSchedule.anchor(clock: time, atBase: base, hold: hold, timeScale: timeScale)
        anchorHost = anchor.host
        anchorTime = anchor.time
        guard let tonePlayer else { return }
        for item in planned {
            let host = FieldTestSchedule.hostTime(for: item.start, clock: time, atBase: base, hold: hold, timeScale: timeScale)
            switch item.cue.kind {
            case .speech(let phrase):
                if let buffer = speech[phrase], let speechPlayer {
                    speechPlayer.scheduleBuffer(buffer, at: AVAudioTime(hostTime: host))
                    playbackEnd = max(playbackEnd, item.start + duration(of: buffer) * timeScale)
                }
            case .beep, .levelStart, .shuttleStart, .stageEnd, .finished, .countdown:
                let tone = classicYoYo && item.cue.kind == .shuttleStart ? .beep : FieldTestTone.tone(for: item.cue)
                if let tone, let buffer = tones[tone] {
                    tonePlayer.scheduleBuffer(buffer, at: AVAudioTime(hostTime: host))
                    playbackEnd = max(playbackEnd, item.start + duration(of: buffer) * timeScale)
                    scheduledTones.append(ScheduledTone(cue: item.cue, host: host))
                }
            }
        }
    }

    /// A tone as queued: the cue and the host tick it was told to begin on.
    struct ScheduledTone {
        var cue: FieldTestCue
        var host: UInt64
    }

    /// What `schedule` queued, in order. It is what a measurement compares the sound against.
    private(set) var scheduledTones: [ScheduledTone] = []

    /// Whether the cue players are in play. Nothing queued on a stopped player
    /// sounds, however much is scheduled on it.
    var cuePlayersArePlaying: Bool {
        tonePlayer?.isPlaying == true && (speechPlayer?.isPlaying ?? true)
    }

    /// Hands what the tone player renders — before the mixer — to `handler`,
    /// on the audio thread. For measuring when the beeps actually begin.
    func monitorToneOutput(_ handler: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?) {
        guard let tonePlayer else { return }
        tonePlayer.removeTap(onBus: 0)
        if let handler {
            tonePlayer.installTap(onBus: 0, bufferSize: 512, format: tonePlayer.outputFormat(forBus: 0), block: handler)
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
        // stop() cleared the queues and stopped playback. If audio is still
        // interrupted, keep the clock paused so the coach can retry.
        if tonePlayer != nil {
            isAudible = sound.resumeCuePlayer(tonePlayer)
            guard isAudible else { return }
            if speaks, !sound.resumeCuePlayer(speechPlayer) { voiceDropped = true }
        }
        schedule(from: pausedAt)
        phase = .running
        startTicker()
    }

    /// Ends the test and releases the players; `progress` keeps the last state.
    func stop() {
        ticker?.invalidate()
        ticker = nil
        tonePlayer?.removeTap(onBus: 0)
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
        // The closing tone and its call come after the last beep; they are allowed to finish.
        let closing = playbackEnd + 0.1 * timeScale
        if progress.phase == .finished, currentTime >= closing {
            ticker?.invalidate()
            ticker = nil
            tonePlayer?.stop()
            speechPlayer?.stop()
            phase = .finished
        }
    }
}
