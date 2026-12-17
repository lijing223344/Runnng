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

    /// Includes device sleep. AVAudioTime still needs the absolute host clock.
    static var continuous: TimeInterval {
        Double(mach_continuous_time()) / ticksPerSecond
    }

    /// Read both clocks together. If preempted between the reads, use the
    /// tightest sample instead of shifting every cue by the scheduling delay.
    static func sample(host: () -> UInt64 = mach_absolute_time,
                       running: () -> UInt64 = mach_continuous_time) -> (base: UInt64, continuous: TimeInterval) {
        let tolerance = ticksPerSecond / 48_000
        var best = (span: UInt64.max, base: UInt64(0), continuous: 0.0)
        for _ in 0..<3 {
            let before = host()
            let instant = running()
            let span = host() - before
            if span < best.span {
                best = (span, before + span / 2, Double(instant) / ticksPerSecond)
            }
            if Double(span) <= tolerance { break }
        }
        return (best.base, best.continuous)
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
                // The count is an onset, not a deadline. Never say "two" late after a pause.
                if case .countIn = speech {
                    if time <= cue.time { planned.append(Planned(cue: cue, start: cue.time)) }
                    continue
                }
                let start = max(cue.time, deadline - duration, time)
                planned.append(Planned(cue: cue, start: start))
            case .beep, .levelStart, .shuttleStart, .stageEnd, .finished, .countdown:
                guard cue.time >= time else { continue }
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
    static func text(for speech: FieldTestCue.Kind.Speech, kind: FieldTestKind, language: String = "en") -> String {
        let code = language.hasPrefix("zh") ? "zh-Hans" : "en"
        let voiceBundle = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
        func phrase(_ key: String, _ value: String = "") -> String {
            let format = (voiceBundle ?? .main).localizedString(forKey: key, value: nil, table: "Localizable")
            return String(format: format, value)
        }
        switch speech {
        case .intro:
            switch kind.family {
            case .intermittentFitness: return phrase(kind == .ift28m10 ? "field_test_ift_intro_b" : "field_test_ift_intro_a")
            case .yoyo: return phrase("field_test_intro_" + kind.rawValue)
            case .shuttleBeep: return phrase("field_test_intro_shuttle", speedText(kind.beepTest.length))
            }
        case .countIn(let number):
            return phrase("field_test_count_" + String(number))
        case .line(let line): return phrase("field_test_ift_line", line.rawValue)
        case .level(let label): return phrase("field_test_speech_level", label)
        case .speed(let speed): return phrase("field_test_speech_speed", speedText(speed))
        case .quickSpeed(let speed): return phrase("field_test_speech_speed_quick", speedText(speed))
        case .finished: return phrase("field_test_speech_finished")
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
        var source: AVAudioFormat?
        var bytes = Data()
        var invalid = false
        var ended = false
    }

    /// Hands one continuation back exactly once, whichever of the synthesizer,
    /// the timeout and the abort comes first — on whatever thread they arrive.
    private nonisolated final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var pending: CheckedContinuation<Outcome, Never>?
        private var early: Outcome?
        private var finished = false

        var completed: Bool { lock.withLock { finished || early != nil } }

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
            if finished || early != nil {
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

    // Voice database access itself can stall during an OS voice update.
    // All voice and synthesizer access stays on this serial queue, including
    // cancellation. The independent timeout also covers the initial lookup.
    private nonisolated final class SpeechWorker: @unchecked Sendable {
        // NSCache synchronizes access across preparations. Only finished,
        // immutable mono buffers can be shared between training sessions.
        private final class Clips: @unchecked Sendable {
            let buffers = NSCache<NSString, AVAudioPCMBuffer>()

            init() {
                buffers.countLimit = 32
                buffers.totalCostLimit = 6 * 1024 * 1024
            }
        }
        private static let clips = Clips()
        private let queue = DispatchQueue(label: "com.pacecoach.field-voice", qos: .userInitiated)
        private let locale: String
        private var synthesizer: AVSpeechSynthesizer?
        private var cachedVoice: AVSpeechSynthesisVoice?

        private func resolveVoice() -> AVSpeechSynthesisVoice? {
            if let cachedVoice { return cachedVoice }
            let installed = AVSpeechSynthesisVoice.speechVoices().filter {
                $0.language == locale && $0.quality.rawValue > AVSpeechSynthesisVoiceQuality.default.rawValue
                    && !$0.voiceTraits.contains(.isPersonalVoice) && !$0.voiceTraits.contains(.isNoveltyVoice)
            }
            cachedVoice = installed.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: locale)
            return cachedVoice
        }

        init(language: String) {
            locale = language.hasPrefix("zh") ? "zh-CN" : (language == "en" ? "en-US" : language)
        }

        func write(_ text: String, rate: Float, target: AVAudioFormat, once: Once) {
            queue.async { [self] in
                guard !once.completed else { return }
                guard let voice = resolveVoice() else { once.resume(returning: .silent); return }
                guard !once.completed else { return }
                let key = "\(voice.identifier)|\(rate.bitPattern)|\(target.sampleRate.bitPattern)|\(text)"
                if let buffer = Self.clips.buffers.object(forKey: key as NSString), buffer.format == target {
                    once.resume(returning: .buffer(buffer))
                    return
                }
                let utterance = AVSpeechUtterance(string: text)
                utterance.voice = voice
                utterance.rate = AVSpeechUtteranceDefaultSpeechRate * rate
                let synth = synthesizer ?? AVSpeechSynthesizer()
                synthesizer = synth
                guard !once.completed else { return }
                let box = ChunkBox()
                synth.write(utterance) { buffer in
                    FieldTestSpeechRenderer.receive(buffer, box: box, target: target, once: once) { clip in
                        Self.clips.buffers.setObject(clip, forKey: key as NSString,
                                                     cost: Int(clip.frameLength) * MemoryLayout<Float>.stride)
                    }
                }
            }
        }

        func stop() {
            queue.async { [self] in synthesizer?.stopSpeaking(at: .immediate) }
        }
    }

    private let worker: SpeechWorker
    private let target: AVAudioFormat
    private let lock = NSLock()
    private var current: Once?

    init(language: String, target: AVAudioFormat) {
        self.target = target
        worker = SpeechWorker(language: language)
    }

    func render(_ text: String, rate: Float = 1) async -> Outcome {
        let once = Once()
        lock.withLock { current = once }
        defer {
            lock.withLock {
                if current === once { current = nil }
            }
        }
        return await withCheckedContinuation { continuation in
            once.hold(continuation)
            worker.write(text, rate: rate, target: target, once: once)
            Task.detached { [weak once] in
                try? await Task.sleep(for: .seconds(Self.timeout))
                once?.resume(returning: .timedOut)
            }
        }
    }

    private static func receive(_ buffer: AVAudioBuffer, box: ChunkBox, target: AVAudioFormat,
                                once: Once, cache: (AVAudioPCMBuffer) -> Void) {
        guard !once.completed else { return }
        // The final callback can be an empty PCM buffer, sometimes
        // repeated. Append audio only and complete the phrase once.
        guard !box.ended else { return }
        if let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 {
            // Copy only valid PCM frames while the synthesizer owns this callback.
            // Some voices finish with a single zero frame.
            let format = buffer.format
            let size = Int(buffer.frameLength) * Int(format.streamDescription.pointee.mBytesPerFrame)
            guard format.channelCount == 1, box.source == nil || box.source == format,
                  let bytes = buffer.audioBufferList.pointee.mBuffers.mData,
                  size > 0, size <= buffer.audioBufferList.pointee.mBuffers.mDataByteSize else {
                box.invalid = true
                return
            }
            box.source = format
            box.bytes.append(bytes.assumingMemoryBound(to: UInt8.self), count: size)
            return
        }
        box.ended = true
        if !box.invalid, let format = box.source,
           let joined = Self.joined(box.bytes, source: format, into: target) {
            guard !once.completed else { return }
            cache(joined)
            once.resume(returning: .buffer(joined))
        } else {
            once.resume(returning: .silent)
        }
    }

    /// Stops waiting for the phrase being rendered.
    func abort() {
        lock.lock()
        let once = current
        lock.unlock()
        once?.resume(returning: .aborted)
        worker.stop()
    }

    /// A single converter per utterance preserves the filter history across callbacks.
    /// Reinitializing it on each chunk used to put a transient at every boundary.
    static func joined(_ bytes: Data, source: AVAudioFormat, into target: AVAudioFormat) -> AVAudioPCMBuffer? {
        let stride = Int(source.streamDescription.pointee.mBytesPerFrame)
        guard stride > 0, source.channelCount == 1, target.channelCount == 1,
              target.commonFormat == .pcmFormatFloat32, !bytes.isEmpty, bytes.count.isMultiple(of: stride),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(bytes.count / stride)),
              let address = input.mutableAudioBufferList.pointee.mBuffers.mData else { return nil }
        input.frameLength = input.frameCapacity
        bytes.copyBytes(to: address.assumingMemoryBound(to: UInt8.self), count: bytes.count)
        guard let output = convert(input, to: target), let data = output.floatChannelData?[0] else { return nil }

        let frames = Int(output.frameLength)
        let rate = target.sampleRate
        // Roll off DC/rumble before normalizing. Ignore silence instead of boosting noise.
        let pole = Float(exp(-2 * .pi * 65 / rate))
        var prior: Float = 0, high: Float = 0, peak: Float = 0
        for i in 0..<frames {
            let sample = data[i]
            guard sample.isFinite else { return nil }
            high = pole * (high + sample - prior)
            prior = sample
            data[i] = high
            peak = max(peak, abs(high))
        }
        guard peak.isFinite, peak > 0.002 else { return nil }
        let threshold = peak * 0.008
        let range = 0..<frames
        guard let onset = range.first(where: { abs(data[$0]) > threshold }),
              let last = range.last(where: { abs(data[$0]) > threshold }) else { return nil }
        let start = max(0, onset - Int(rate * 0.012))
        let end = min(frames, last + Int(rate * 0.045))
        let count = end - start
        // Follow peaks in both directions. Smooth gain across syllables instead of
        // clipping individual samples, which adds high harmonics to consonants.
        let release = Float(exp(-1 / (rate * 0.08)))
        let attack = Float(exp(-1 / (rate * 0.012)))
        let floor = max(0.07, peak * 0.46)
        var envelope = [Float](repeating: 0, count: count)
        var level = floor
        for i in 0..<count {
            level = max(abs(data[start + i]), level * release, floor)
            envelope[i] = level
        }
        for i in (0..<(count - 1)).reversed() {
            envelope[i] = max(envelope[i], envelope[i + 1] * attack)
        }
        for i in 0..<count {
            let x = min(1, Double(i) / (rate * 0.004), Double(count - 1 - i) / (rate * 0.012))
            let edge = Float(x * x * (3 - 2 * x))
            data[i] = edge * 0.84 * data[i + start] / envelope[i]
        }
        // Five-tap, zero-phase smoothing rolls off sharp synthetic sibilants.
        // Apply after gain control so that it cannot boost the same peaks back up.
        if count > 4 {
            var a = data[0], b = data[1]
            for i in 2..<(count - 2) {
                let c = data[i]
                data[i] = (a + 4 * b + 6 * c + 4 * data[i + 1] + data[i + 2]) / 16
                a = b
                b = c
            }
        }
        output.frameLength = AVAudioFrameCount(count)
        return output
    }

    private static func convert(_ source: AVAudioPCMBuffer, to target: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard source.format != target else { return source }
        guard let converter = AVAudioConverter(from: source.format, to: target) else { return nil }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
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
    var onActivityChange: ((TrainingActivityAttributes.ContentState) -> Void)?
    private func publishActivity() {
        if let onActivityChange { onActivityChange(activityState) }
    }
    @Published private(set) var progress: FieldTestProgress
    @Published private(set) var preparedSpeech = 0
    @Published private(set) var speechTotal = 0
    /// False when no audio could be started, so the test runs on the clock alone.
    @Published private(set) var isAudible = true
    /// The voice was wanted but could not be had: the tones carry the test alone.
    @Published private(set) var voiceDropped = false

    private let sound: SoundManager
    private let isPreview: Bool
    private let cues: [FieldTestCue]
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
    private var anchorContinuous: TimeInterval = 0
    private var anchorTime: TimeInterval = 0
    private var scheduleStart: TimeInterval = 0
    private var playbackEnd: TimeInterval = 0
    private var pausedAt: TimeInterval = 0
    private var ticker: Timer?
    private var interruptionObserver: AnyCancellable?
    @Published private(set) var audioGaps: [FieldAudioGap] = []
    private var gapStart: TimeInterval?
    private var silentSimulation: Bool { AppRuntimeConfiguration.shouldDisableAudio() }

    init(test: FieldTestProtocol, language: String, timeScale: Double = 1, speaks: Bool = true, classicYoYo: Bool = true, preview: Bool = false, sound: SoundManager) {
        self.test = test
        isPreview = preview
        cues = preview ? test.cues.filter { $0.time <= 0 } : test.cues
        self.speechLanguage = language
        self.timeScale = timeScale
        self.speaks = speaks
        self.classicYoYo = classicYoYo && test.kind.family == .yoyo
        self.sound = sound
        progress = test.progress(at: -test.leadIn)
    }

    private func observeInterruptions() {
        interruptionObserver = sound.$audioInterrupted.removeDuplicates().dropFirst().sink { [weak self] lost in
            guard let self, self.phase != .idle, self.phase != .finished else { return }
            if lost {
                self.outputLost()
            } else if self.phase == .running {
                self.rejoin()
            }
        }
    }

    private func outputLost() {
        isAudible = false
        if phase == .running, gapStart == nil { gapStart = currentTime }
    }

    private func closeGap(at end: TimeInterval) {
        guard let start = gapStart else { return }
        gapStart = nil
        guard !isPreview else { return }
        let count = cues.filter { $0.time >= start && $0.time <= end && FieldTestTone.tone(for: $0) != nil }.count
        audioGaps.append(.init(start: start, end: max(start, end), cues: count))
    }

    private func restartPlayers() -> Bool {
        guard !silentSimulation else { return true }
        if !sound.resumeCuePlayer(tonePlayer) {
            sound.releaseCuePlayer(tonePlayer)
            tonePlayer = sound.makeCuePlayer()
        }
        guard tonePlayer != nil else { return false }
        if speaks, !speech.isEmpty, !sound.resumeCuePlayer(speechPlayer) {
            sound.releaseCuePlayer(speechPlayer)
            speechPlayer = sound.makeCuePlayer()
            if speechPlayer == nil { voiceDropped = true }
        }
        return true
    }

    /// Rebuild only the future queue. The original start instant never moves.
    private func rejoin() {
        guard phase == .running, !isAudible, sound.trainingAudioReady, restartPlayers() else { return }
        isAudible = true
        schedule(from: currentTime, reconnecting: true)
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
            // During the scheduling lead the score must stay frozen, even
            // when the coach pauses again immediately after resuming.
            return max(scheduleStart, anchorTime + (FieldTestHostClock.continuous - anchorContinuous) * timeScale)
        }
    }

    func start() async {
        guard phase == .idle else { return }
        audioGaps.removeAll()
        gapStart = nil
        observeInterruptions()
        tonePlayer = sound.makeCuePlayer()
        speechPlayer = speaks && tonePlayer != nil ? sound.makeCuePlayer() : nil
        isAudible = tonePlayer != nil
        tones = FieldTestTones.make(format: sound.cueFormat, family: test.kind.family, classicYoYo: classicYoYo)
        if isAudible && speaks && speechPlayer == nil { voiceDropped = true }
        if speechPlayer != nil {
            await prepareSpeech()
            // stop() may have been called while the voice was still rendering.
            guard phase == .preparing else { return }
        }
        // Tones-only previews play the departure promptly, without ten seconds of silence.
        anchorTime = isPreview && speech.isEmpty ? -0.5 : -test.leadIn
        if !isAudible, sound.trainingAudioReady { isAudible = restartPlayers() }
        schedule(from: anchorTime)
        phase = .running
        if !isAudible { outputLost() }
        startTicker()
        publishActivity()
    }

    /// Renders every phrase the test will say, in the order it says them. Ends
    /// early — with the tones to carry the test — when the voice does not come.
    private func prepareSpeech() async {
        phase = .preparing
        let renderer = FieldTestSpeechRenderer(language: speechLanguage, target: sound.cueFormat)
        defer { self.renderer = nil }
        self.renderer = renderer
        var windows: [FieldTestCue.Kind.Speech: Double] = [:]
        let phrases = cues.compactMap { cue -> FieldTestCue.Kind.Speech? in
            guard case .speech(let phrase) = cue.kind, let end = cue.deadline else { return nil }
            let prior = windows[phrase]
            windows[phrase] = min(end - cue.time, prior ?? .infinity)
            return prior == nil ? phrase : nil
        }
        speechTotal = phrases.count
        for phrase in phrases {
            guard phase == .preparing else { return }
            let text = FieldTestSpeechText.text(for: phrase, kind: test.kind, language: speechLanguage)
            guard let window = windows[phrase] else { continue }
            var outcome = await renderer.render(text)
            guard self.renderer === renderer else { return }
            if case .buffer(let buffer) = outcome, duration(of: buffer) > window {
                outcome = await renderer.render(text, rate: 1.16)
                guard self.renderer === renderer else { return }
            }
            switch outcome {
            case .buffer(let buffer):
                if duration(of: buffer) > window { voiceDropped = true }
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
            case .aborted:
                return
            }
        }
    }

    /// Starts on the tones without waiting for the rest of the voice.
    func skipSpeech() {
        guard phase == .preparing else { return }
        speech.removeAll()
        voiceDropped = false
        renderer?.abort()
        renderer = nil
    }

    /// Queues everything still ahead of `time` against a fresh host-time anchor.
    private func schedule(from time: TimeInterval, reconnecting: Bool = false) {
        let (base, continuous) = FieldTestHostClock.sample()
        let clock = reconnecting ? anchorTime + (continuous - anchorContinuous) * timeScale : time
        // Never fire a late signal or hold the clock to fit it in after a call.
        let earliest = reconnecting ? clock + 0.025 * timeScale : time
        if reconnecting { closeGap(at: earliest) }
        scheduledTones.removeAll()
        if !reconnecting { scheduleStart = time }
        playbackEnd = isPreview ? 0 : test.endTime
        guard isAudible else {
            anchorContinuous = continuous
            anchorTime = time
            return
        }
        let planned = FieldTestSchedule.plan(cues, from: earliest) { self.duration(of: self.speech[$0]) * timeScale }
        // With nothing to play the clock is all there is, and it does not wait.
        let next = tonePlayer == nil ? nil : planned.first { FieldTestTone.tone(for: $0.cue) != nil }?.start
        let hold = reconnecting ? 0 : FieldTestSchedule.hold(clock: time, firstToneAt: next, timeScale: timeScale)
        if !reconnecting {
            anchorContinuous = continuous
            anchorTime = time - hold * timeScale
        }
        guard let tonePlayer else { return }
        for item in planned {
            let host = FieldTestSchedule.hostTime(for: item.start, clock: clock, atBase: base, hold: hold, timeScale: timeScale)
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
        closeGap(at: pausedAt)
        if isAudible {
            tonePlayer?.stop()
            speechPlayer?.stop()
        }
        ticker?.invalidate()
        ticker = nil
        progress = test.progress(at: pausedAt)
        phase = .paused
        publishActivity()
    }

    func resume() {
        guard phase == .paused else { return }
        isAudible = restartPlayers()
        schedule(from: pausedAt)
        phase = .running
        if !isAudible { outputLost() }
        startTicker()
        publishActivity()
    }

    /// Ends the test and releases the players; `progress` keeps the last state.
    func stop() {
        ticker?.invalidate()
        ticker = nil
        closeGap(at: currentTime)
        if isAudible { tonePlayer?.removeTap(onBus: 0) }
        sound.releaseCuePlayer(tonePlayer)
        sound.releaseCuePlayer(speechPlayer)
        tonePlayer = nil
        speechPlayer = nil
        renderer?.abort()
        renderer = nil
        interruptionObserver = nil
        onActivityChange = nil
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
        sound.checkTrainingAudio()
        if !silentSimulation, sound.trainingAudioReady, !cuePlayersArePlaying {
            if isAudible {
                tonePlayer?.stop()
                speechPlayer?.stop()
                outputLost()
            }
            rejoin()
        }
        let previous = progress
        progress = test.progress(at: currentTime)
        if previous.phase != progress.phase || previous.segmentIndex != progress.segmentIndex { publishActivity() }
        // The closing tone and its call come after the last beep; they are allowed to finish.
        let closing = playbackEnd + 0.1 * timeScale
        if isPreview || progress.phase == .finished, currentTime >= closing {
            ticker?.invalidate()
            ticker = nil
            closeGap(at: currentTime)
            if isAudible {
                tonePlayer?.stop()
                speechPlayer?.stop()
            }
            phase = .finished
        }
    }
}

extension FieldTestAudioController {
    /// Show only protocol information on shared screens. The timer counts to
    /// the next phase transition, not the next intermediate line on the court.
    var activityState: TrainingActivityAttributes.ContentState {
        let position = currentTime
        let p = test.progress(at: position)
        let paused = phase == .paused
        let done = p.phase == .finished
        let label: String = switch p.phase {
        case .leadIn: paused ? "quick_prepare" : "countdown_start"
        case .running: paused ? "activity_run_block" : "field_test_live_phase_running"
        case .resting: paused ? "activity_rest_block" : "field_test_live_phase_rest"
        case .finished: "field_test_live_phase_done"
        }
        let remaining = p.remainingInPhase / timeScale
        let step = p.phase == .leadIn ? "" : "\(p.segmentIndex + 1)/\(test.segments.count)"
        let speed = FieldTestLook.speed(test.segments[p.segmentIndex].stage.speedKmh) + " km/h"
        return .init(kindLabel: test.kind.family.labelKey.localized, planTitle: test.kind.shortNameKey.localized,
                     phaseLabel: label.localized, detailLabel: done ? "" : speed,
                     stepLabel: step, compactLabel: step,
                     remainingText: TrainingSessionClock.remainingText(done ? test.endTime : remaining),
                     endDate: paused || done ? nil : Date.now.addingTimeInterval(remaining),
                     progress: min(1, max(0, position / test.endTime)),
                     accentHex: p.phase == .resting ? "7C9CC4" : "4BD5B7",
                     isPaused: paused, isComplete: done,
                     statusLabel: (paused ? "paused" : label).localized)
    }
}
