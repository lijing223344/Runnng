import AVFoundation
import Combine
import OSLog

/// Training time and haptics remain on the main thread even when the audio
/// service takes a long time to activate or the output route disappears.
@MainActor
final class WatchSoundManager: ObservableObject {
    static let shared = WatchSoundManager()
    @Published private(set) var audioInterrupted = false
    private var observer: AnyCancellable?
    private var training = false
    private var servicesLost = false
    private var volume = loadStoredVolume()
    private var warmKeys: [String] = []
    private let logger = Logger(subsystem: "com.pacecoach.watch", category: "session")
    private var lastScheduledAt: TimeInterval = 0
    private var lastScheduledKey = ""
    private lazy var output = WatchCueOutput { [weak self] unavailable in
        guard let self, !self.servicesLost else { return }
        if self.audioInterrupted != unavailable { self.audioInterrupted = unavailable }
    }

    private init() {
        observer = TrainingAudioSession.events.sink { [weak self] event in
            guard let self else { return }
            logger.info("Session event=\(String(describing: event), privacy: .public)")
            switch event {
            case .wake:
                revalidateSession()
            case .lost, .servicesLost:
                if case .servicesLost = event { servicesLost = true }
                output.invalidate()
                audioInterrupted = true
            case .ended, .route, .reset:
                if case .reset = event { servicesLost = false }
                guard !servicesLost else { return }
                output.invalidate()
                if training { output.activate(warming: warmKeys) }
            }
        }
    }

    private func key(for cue: WatchTrainingTimeline.Cue) -> String {
        switch cue {
        case .countdown(let sound): return sound?.rawValue ?? "countdown_normal"
        case .start(let sound), .split(let sound), .rest(let sound), .finish(let sound):
            return sound.rawValue
        case .warning(let seconds):
            return (1...3).contains(seconds) ? "warn_\(seconds)" : "countdown_normal"
        }
    }

    private func openingKeys(_ timeline: WatchTrainingTimeline) -> [String] {
        guard volume > 0 else { return [] }
        let first = key(for: timeline.firstCue)
        let start = key(for: timeline.previewCue)
        return first == start ? [first] : [first, start]
    }

    // Construct the clips on the serial queue while the user sets up the
    // workout. No playback or explicit session activation during preview.
    func prepareCues(for timeline: WatchTrainingTimeline) {
        guard !servicesLost, !training else { return }
        for key in openingKeys(timeline) { output.prepare(key) }
    }

    // Only an explicit tap may start warming the output route. HealthKit
    // and the timer never wait for it. Cancellation does not start a workout.
    func primeForStart(_ timeline: WatchTrainingTimeline) {
        guard !training, !servicesLost, volume > 0 else { return }
        output.activate(warming: openingKeys(timeline), training: false)
    }

    func cancelPriming() {
        guard !training else { return }
        output.cancelPriming()
    }

    func beginTrainingRuntimeSupport(for timeline: WatchTrainingTimeline) {
        training = true
        lastScheduledKey = ""
        warmKeys = openingKeys(timeline)
        if !servicesLost { output.activate(warming: warmKeys) }
    }

    func endTrainingRuntimeSupport() {
        training = false
        warmKeys.removeAll()
        output.endTraining()
    }

    // A wrist raise may have no matching AVAudioSession interruption.
    // Preserve players, including a cue already sounding at the transition.
    func revalidateSession() {
        guard training, !servicesLost else { return }
        output.activate(warming: audioInterrupted ? warmKeys : [])
    }

    func prepareNextBeat(_ cue: WatchTrainingTimeline.Cue) {
        guard training, !servicesLost, volume > 0 else { return }
        output.prepare(key(for: cue), forPlayback: true)
    }

    func setVolume(_ newVolume: Float) {
        let clamped = max(0, min(1, newVolume))
        guard volume != clamped else { return }
        volume = clamped
        UserDefaults.standard.set(volume, forKey: "watch_sound_volume")
    }

    func play(_ cue: WatchTrainingTimeline.Cue, deadline: ContinuousClock.Instant?) {
        let key = key(for: cue)
        guard !servicesLost, volume > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if key == lastScheduledKey, now - lastScheduledAt < 0.05 { return }
        lastScheduledKey = key
        lastScheduledAt = now
        output.play(key, volume: volume, training: training, deadline: deadline)
    }

    private static func loadStoredVolume() -> Float {
        // UserDefaults hands back an NSNumber. Reading it as a Double keeps the
        // value intact no matter whether it was written as a Float here or as a
        // Double by a sync payload.
        guard UserDefaults.standard.object(forKey: "watch_sound_volume") != nil else { return 1.0 }
        let raw = UserDefaults.standard.double(forKey: "watch_sound_volume")
        return max(0, min(1, Float(raw)))
    }
}

/// Private mutable state, players and audio session operations are confined to
/// this queue. No background loop: the workout session owns runtime.
nonisolated private final class WatchCueOutput: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.pacecoach.watch.cues", qos: .userInitiated)
    private let logger = Logger(subsystem: "com.pacecoach.watch", category: "sound")
    private let report: @MainActor @Sendable (Bool) -> Void
    private let sampleRate: Double = 44_100
    private var audioFormat: AVAudioFormat?
    private let globalLoudnessDrive: Float = 1.20
    private let whistleExtraDrive: Float = 2.10
    private let whistleSelectableDriveBoost: Float = 1.45
    private let whistleSequenceDriveBoost: Float = 1.40
    private var players: [String: AVAudioPlayer] = [:]
    private var active = false

    init(report: @escaping @MainActor @Sendable (Bool) -> Void) {
        self.report = report
    }

    func invalidate() {
        queue.async { [self] in
            active = false
            players.removeAll()
        }
    }

    func activate(warming keys: [String], training: Bool = true) {
        queue.async { [self] in
            do {
                try TrainingAudioSession.configure(training: training)
                setActive(true)
            } catch {
                logger.error("Audio session failed: \(error.localizedDescription, privacy: .public)")
                setActive(false)
                return
            }
            for key in keys { prepareOnQueue(key, forPlayback: true) }
        }
    }

    func cancelPriming() {
        queue.async { [self] in
            guard !players.values.contains(where: { $0.isPlaying }) else { return }
            players.removeAll()
            if active { TrainingAudioSession.cancelPriming() }
            active = false
        }
    }

    func endTraining() {
        queue.async { [self] in
            // Retain the final cue until it finishes.
            active = false
            TrainingAudioSession.endTraining()
        }
    }

    private func setActive(_ value: Bool) {
        active = value
        DispatchQueue.main.async { [report] in report(!value) }
    }

    private func player(for key: String) throws -> AVAudioPlayer? {
        if let cached = players[key] { return cached }
        guard let buffer = render(key), let data = TrainingCueSynthesis.waveData(buffer) else { return nil }
        let player = try AVAudioPlayer(data: data)
        if players.count >= 10, let old = players.first(where: { !$0.value.isPlaying }) {
            players[old.key] = nil
        }
        players[key] = player
        return player
    }

    func prepare(_ key: String, forPlayback: Bool = false) {
        queue.async { [self] in prepareOnQueue(key, forPlayback: forPlayback) }
    }

    private func prepareOnQueue(_ key: String, forPlayback: Bool) {
        do {
            guard let player = try player(for: key), forPlayback, active, !player.isPlaying else { return }
            if !player.prepareToPlay() { players[key] = nil }
        } catch {
            logger.notice("Will retry \(key, privacy: .public) at playback")
        }
    }

    func play(_ key: String, volume: Float, training: Bool, deadline: ContinuousClock.Instant?) {
        queue.async { [self] in
            do {
                if let deadline, ContinuousClock.now >= deadline {
                    logger.notice("Cue expired in queue \(key, privacy: .public)")
                    return
                }
                if !active { try TrainingAudioSession.configure(training: training) }
                guard let player = try player(for: key) else {
                    logger.error("No audio for \(key, privacy: .public)")
                    setActive(false)
                    return
                }
                if player.currentTime != 0 { player.currentTime = 0 }
                player.volume = volume
                // A manual test has no following beat and may need a cold audio start.
                if let deadline, ContinuousClock.now >= deadline {
                    logger.notice("Dropped stale cue \(key, privacy: .public)")
                    return
                }
                guard player.play() else {
                    players[key] = nil
                    logger.error("Player rejected \(key, privacy: .public)")
                    setActive(false)
                    return
                }
                if !active { setActive(true) }
                logger.info("Playing \(key, privacy: .public) volume=\(volume) training=\(training)")
            } catch {
                logger.error("Cue failed: \(error.localizedDescription, privacy: .public)")
                setActive(false)
            }
        }
    }

    private func render(_ key: String) -> AVAudioPCMBuffer? {
        if audioFormat == nil { audioFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) }
        switch key {
        case "countdown_normal": return makeBeep(freq: 880, dur: 0.15, atk: 0.003, rel: 0.06)
        case "warn_3": return makeBeep(freq: 660, dur: 0.12, atk: 0.003, rel: 0.05)
        case "warn_2": return makeBeep(freq: 880, dur: 0.12, atk: 0.003, rel: 0.05)
        case "warn_1": return makeBeep(freq: 1046.5, dur: 0.15, atk: 0.003, rel: 0.06)
        default: break
        }
        guard let type = SoundType(rawValue: key), let audioFormat else { return nil }
        switch type {
        case .whistleQixinlu:
            return loadWhistleSample(candidates: ["whistle_qixinlu"], target: 1, driveMultiplier: whistleSelectableDriveBoost)
                ?? render(SoundType.whistleStandard.rawValue)
        case .whistleStandard, .whistleShort:
            let short = type == .whistleShort
            let names = (short ? ["whistle_short"] : []) + ["whistle_standard", "whistle_long_airy"]
            return loadWhistleSample(candidates: names, target: short ? 0.98 : 1, driveMultiplier: whistleSelectableDriveBoost)
                ?? makeWhistle(baseFreq: 3050, dur: short ? 1.35 : 1.1, atk: short ? 0.0025 : 0.002,
                               rel: short ? 0.28 : 0.24, fmDepth: 520, fmRate: 26, driveMultiplier: whistleSelectableDriveBoost)
        case .whistleDouble, .whistleTriple:
            let double = type == .whistleDouble
            let gap = double ? 0.14 : 0.11
            let names = ["whistle_segment_short", "whistle_short", "whistle_medium_bright"]
            return makeSampleSequence(sampleCandidates: names, blasts: double ? 2 : 3, gap: gap,
                                      target: 0.98, driveMultiplier: whistleSequenceDriveBoost)
                ?? makeWhistleSequence(blasts: double ? 2 : 3, blastDur: double ? 0.48 : 0.33, gap: gap,
                                       baseFreq: 3050, fmDepth: 500, fmRate: 27, driveMultiplier: whistleSequenceDriveBoost)
        case .airHorn: return makeAirHorn()
        case .buzzer: return makeBuzzer()
        default: return TrainingCueSynthesis.render(type, format: audioFormat)
        }
    }

    // MARK: - Sample loading

    private func loadWhistleSample(candidates: [String], target: Float, driveMultiplier: Float = 1.0) -> AVAudioPCMBuffer? {
        for name in candidates {
            if let sample = loadWhistleSample(named: name, target: target, driveMultiplier: driveMultiplier) {
                return sample
            }
        }
        return nil
    }

    private func loadWhistleSample(named name: String, target: Float, driveMultiplier: Float = 1.0) -> AVAudioPCMBuffer? {
        guard let audioFormat, let url = resolveSampleURL(named: name) else { return nil }
        do {
            let file = try AVAudioFile(forReading: url)
            let sourceFormat = file.processingFormat
            let sourceCapacity = max(1, AVAudioFrameCount(file.length))
            guard let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: sourceCapacity) else {
                return nil
            }
            try file.read(into: sourceBuffer)

            let outputBuffer: AVAudioPCMBuffer
            if sourceFormat.sampleRate == audioFormat.sampleRate && sourceFormat.channelCount == audioFormat.channelCount {
                outputBuffer = sourceBuffer
            } else {
                guard let converter = AVAudioConverter(from: sourceFormat, to: audioFormat) else { return nil }
                let ratio = audioFormat.sampleRate / max(1, sourceFormat.sampleRate)
                let outCapacity = AVAudioFrameCount(Double(sourceBuffer.frameLength) * ratio) + 256
                guard let converted = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: outCapacity) else {
                    return nil
                }
                var provided = false
                var convertError: NSError?
                _ = converter.convert(to: converted, error: &convertError) { _, outStatus in
                    if provided {
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    provided = true
                    outStatus.pointee = .haveData
                    return sourceBuffer
                }
                if convertError != nil {
                    return nil
                }
                outputBuffer = converted
            }

            guard let data = outputBuffer.floatChannelData?[0] else { return nil }
            normalizeToTarget(
                data: data,
                frames: Int(outputBuffer.frameLength),
                target: target,
                drive: globalLoudnessDrive * whistleExtraDrive * driveMultiplier
            )
            return outputBuffer
        } catch {
            return nil
        }
    }

    private func resolveSampleURL(named name: String) -> URL? {
        let exts = ["wav", "mp3", "m4a", "caf", "aiff"]
        let subdirs: [String?] = ["Sounds", "Resources/Sounds", nil]

        for ext in exts {
            for subdir in subdirs {
                if let subdir {
                    if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: subdir) {
                        return url
                    }
                } else if let url = Bundle.main.url(forResource: name, withExtension: ext) {
                    return url
                }
            }
        }

        for ext in exts {
            let urls = Bundle.main.urls(forResourcesWithExtension: ext, subdirectory: nil) ?? []
            if let matched = urls.first(where: {
                let base = $0.deletingPathExtension().lastPathComponent
                return base == name || base.hasPrefix(name + "_")
            }) {
                return matched
            }
        }

        return nil
    }

    private func makeSampleSequence(sampleCandidates: [String], blasts: Int, gap: Double, target: Float, driveMultiplier: Float = 1.0) -> AVAudioPCMBuffer? {
        guard blasts > 0,
              let audioFormat,
              let sample = loadWhistleSample(candidates: sampleCandidates, target: 0.98, driveMultiplier: driveMultiplier),
              let sampleData = sample.floatChannelData?[0] else { return nil }

        let sampleFrames = Int(sample.frameLength)
        let gapFrames = Int(sampleRate * gap)
        let totalFrames = blasts * sampleFrames + max(0, blasts - 1) * gapFrames
        let totalFrameCount = AVAudioFrameCount(totalFrames)
        guard let buf = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: totalFrameCount),
              let data = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = totalFrameCount
        for i in 0..<totalFrames { data[i] = 0 }
        for b in 0..<blasts {
            let offset = b * (sampleFrames + gapFrames)
            for i in 0..<sampleFrames where (offset + i) < totalFrames {
                data[offset + i] = sampleData[i]
            }
        }
        normalizeToTarget(
            data: data,
            frames: totalFrames,
            target: target,
            drive: globalLoudnessDrive * whistleExtraDrive * driveMultiplier
        )
        return buf
    }

    // MARK: - Whistle Synthesis (ported from iPhone SoundManager)

    private func makeWhistle(baseFreq: Float, dur: Double,
                             atk: Double, rel: Double,
                             fmDepth: Float, fmRate: Float,
                             driveMultiplier: Float = 1.0) -> AVAudioPCMBuffer? {
        guard let audioFormat else { return nil }
        let frameCount = AVAudioFrameCount(sampleRate * dur)
        guard let buf = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: frameCount),
              let data = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = frameCount
        fillWhistle(data: data, frames: Int(frameCount),
                    baseFreq: baseFreq, fmDepth: fmDepth, fmRate: fmRate,
                    atk: atk, rel: rel, driveMultiplier: driveMultiplier)
        return buf
    }

    private func fillWhistle(data: UnsafeMutablePointer<Float>, frames: Int,
                             baseFreq: Float, fmDepth: Float, fmRate: Float,
                             atk: Double, rel: Double,
                             driveMultiplier: Float = 1.0) {
        let sr = Float(sampleRate)
        let atkF = Int(sampleRate * atk)
        let relStart = frames - Int(sampleRate * rel)
        let chirpFrames = Int(sampleRate * 0.035)
        let fastAttackFrames = Int(sampleRate * 0.008)

        var phase1: Float = 0, h2Phase: Float = 0, h3Phase: Float = 0
        var h5Phase: Float = 0, subPhase: Float = 0
        var modulatorPhase: Float = 0, modulator2Phase: Float = 0, jitterPhase: Float = 0
        var noisePrev: Float = 0
        let noiseAlpha: Float = 2.0 * .pi * 7600.0 / (2.0 * .pi * 7600.0 + sr)
        var noiseHPPrev: Float = 0, noiseHPOut: Float = 0
        let hpAlpha: Float = 1.0 - (2.0 * .pi * 2400.0 / (2.0 * .pi * 2400.0 + sr))
        var shimmerPhase: Float = 0
        let shimmerRate: Float = 6.4, shimmerDepth: Float = 0.05

        for i in 0..<frames {
            let chirp = i < chirpFrames ? 140.0 * (1.0 - Float(i) / Float(max(1, chirpFrames))) : 0.0
            let fmRamp = i < atkF ? Float(i) / Float(max(1, atkF)) : 1.0

            modulatorPhase += 2.0 * .pi * fmRate / sr
            modulator2Phase += 2.0 * .pi * (fmRate * 0.47) / sr
            jitterPhase += 2.0 * .pi * 3.2 / sr

            let fm1 = sinf(modulatorPhase) * fmDepth * fmRamp
            let fm2 = sinf(modulator2Phase) * (fmDepth * 0.18) * fmRamp
            let jitter = (sinf(jitterPhase) + 0.5 * sinf(jitterPhase * 1.61)) * 18.0
            let instFreq = max(900.0, baseFreq + chirp + fm1 + fm2 + jitter)

            phase1 += 2.0 * .pi * instFreq / sr
            let fundamental = sinf(phase1) * 0.58

            subPhase += 2.0 * .pi * (instFreq * 0.5) / sr
            let sub = sinf(subPhase) * 0.24

            h2Phase += 2.0 * .pi * (instFreq * 2.0) / sr
            let h2 = sinf(h2Phase) * 0.34

            h3Phase += 2.0 * .pi * (instFreq * 3.0) / sr
            let h3 = sinf(h3Phase) * 0.20

            h5Phase += 2.0 * .pi * (instFreq * 5.0) / sr
            let h5 = sinf(h5Phase) * 0.10

            let whiteNoise = Float.random(in: -1.0...1.0)
            let noiseLPF = noisePrev + noiseAlpha * (whiteNoise - noisePrev)
            noisePrev = noiseLPF
            noiseHPOut = hpAlpha * (noiseHPOut + noiseLPF - noiseHPPrev)
            noiseHPPrev = noiseLPF
            var noise = noiseHPOut * (0.06 + 0.05 * fmRamp)
            if i < fastAttackFrames { noise *= 1.35 }

            shimmerPhase += 2.0 * .pi * shimmerRate / sr
            let shimmer = 1.0 + sinf(shimmerPhase) * shimmerDepth

            var s = (sub + fundamental + h2 + h3 + h5 + noise) * shimmer

            if i < atkF {
                let env = Float(i) / Float(max(1, atkF))
                s *= powf(env, 0.62)
                if i < fastAttackFrames { s *= 1.08 }
            } else if i >= relStart {
                let relF = frames - relStart
                let relEnv = 1.0 - Float(i - relStart) / Float(max(1, relF))
                s *= relEnv * relEnv
            }

            s = softClip(s)
            data[i] = s
        }
        normalizeToTarget(data: data, frames: frames, target: 0.98,
                          drive: globalLoudnessDrive * whistleExtraDrive * driveMultiplier)
    }

    // MARK: - Whistle Sequence

    private func makeWhistleSequence(blasts: Int, blastDur: Double, gap: Double,
                                     baseFreq: Float, fmDepth: Float, fmRate: Float,
                                     driveMultiplier: Float = 1.0) -> AVAudioPCMBuffer? {
        guard let audioFormat else { return nil }
        let totalDur = Double(blasts) * blastDur + Double(blasts - 1) * gap
        let totalFrames = AVAudioFrameCount(sampleRate * totalDur)
        guard let buf = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: totalFrames),
              let data = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = totalFrames
        for i in 0..<Int(totalFrames) { data[i] = 0 }

        let blastFrames = Int(sampleRate * blastDur)
        let atkSec = 0.002
        let relSec = min(0.08, blastDur * 0.2)

        for b in 0..<blasts {
            let offset = Int(sampleRate * (Double(b) * (blastDur + gap)))
            let tempBuf = UnsafeMutablePointer<Float>.allocate(capacity: blastFrames)
            fillWhistle(data: tempBuf, frames: blastFrames,
                        baseFreq: baseFreq, fmDepth: fmDepth, fmRate: fmRate,
                        atk: atkSec, rel: relSec, driveMultiplier: driveMultiplier)
            for i in 0..<blastFrames {
                let g = offset + i
                guard g < Int(totalFrames) else { break }
                data[g] = tempBuf[i]
            }
            tempBuf.deallocate()
        }
        normalizeToTarget(data: data, frames: Int(totalFrames), target: 0.98,
                          drive: globalLoudnessDrive * whistleExtraDrive * driveMultiplier)
        return buf
    }

    // MARK: - Air Horn

    private func makeAirHorn() -> AVAudioPCMBuffer? {
        guard let audioFormat else { return nil }
        let dur = 1.2
        let frameCount = AVAudioFrameCount(sampleRate * dur)
        guard let buf = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: frameCount),
              let data = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = frameCount
        let sr = Float(sampleRate)
        let frames = Int(frameCount)
        let atkFrames = Int(sampleRate * 0.12)
        let relStart = frames - Int(sampleRate * 0.25)

        var phase1: Float = 0, phase2: Float = 0, phase3: Float = 0
        var phase4: Float = 0, phase5: Float = 0, wobblePhase: Float = 0

        for i in 0..<frames {
            let t = Float(i) / sr
            let sweepFrac = min(1.0, t / 0.15)
            let freq: Float = 270 + 40 * sweepFrac

            wobblePhase += 2 * .pi * 5.5 / sr
            let wobble: Float = 1.0 + sinf(wobblePhase) * 0.06

            phase1 += 2 * .pi * freq / sr
            phase2 += 2 * .pi * (freq * 2) / sr
            phase3 += 2 * .pi * (freq * 3) / sr
            phase4 += 2 * .pi * (freq * 4) / sr
            phase5 += 2 * .pi * (freq * 5) / sr

            var s = sinf(phase1) + sinf(phase2) * 0.75 + sinf(phase3) * 0.55
                  + sinf(phase4) * 0.30 + sinf(phase5) * 0.15
            s *= wobble

            if i < atkFrames {
                s *= Float(i) / Float(max(1, atkFrames))
            } else if i >= relStart {
                let relF = frames - relStart
                s *= 1 - Float(i - relStart) / Float(max(1, relF))
            }
            data[i] = softClip(s)
        }
        normalizeToTarget(data: data, frames: frames, target: 0.98, drive: globalLoudnessDrive)
        return buf
    }

    // MARK: - Buzzer

    private func makeBuzzer() -> AVAudioPCMBuffer? {
        guard let audioFormat else { return nil }
        let dur = 0.9
        let frameCount = AVAudioFrameCount(sampleRate * dur)
        guard let buf = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: frameCount),
              let data = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = frameCount
        let sr = Float(sampleRate)
        let frames = Int(frameCount)
        let atkFrames = Int(sampleRate * 0.005)
        let relStart = frames - Int(sampleRate * 0.12)
        let freq: Float = 370

        var phase1: Float = 0, phase3: Float = 0, phase5: Float = 0
        var phase7: Float = 0, phase9: Float = 0, amPhase: Float = 0

        for i in 0..<frames {
            phase1 += 2 * .pi * freq / sr
            phase3 += 2 * .pi * (freq * 3) / sr
            phase5 += 2 * .pi * (freq * 5) / sr
            phase7 += 2 * .pi * (freq * 7) / sr
            phase9 += 2 * .pi * (freq * 9) / sr

            var s = sinf(phase1) + sinf(phase3) * 0.33 + sinf(phase5) * 0.20
                  + sinf(phase7) * 0.14 + sinf(phase9) * 0.11

            amPhase += 2 * .pi * 15 / sr
            s *= 1.0 + sinf(amPhase) * 0.25

            if i < atkFrames {
                s *= Float(i) / Float(max(1, atkFrames))
            } else if i >= relStart {
                let relF = frames - relStart
                s *= 1 - Float(i - relStart) / Float(max(1, relF))
            }
            data[i] = softClip(s)
        }
        normalizeToTarget(data: data, frames: frames, target: 0.98, drive: globalLoudnessDrive)
        return buf
    }

    // MARK: - Beep

    private func makeBeep(freq: Float, dur: Double, atk: Double, rel: Double) -> AVAudioPCMBuffer? {
        guard let audioFormat else { return nil }
        let frameCount = AVAudioFrameCount(sampleRate * dur)
        guard let buf = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: frameCount),
              let data = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = frameCount
        let atkF = Int(sampleRate * atk)
        let relStart = Int(frameCount) - Int(sampleRate * rel)
        for i in 0..<Int(frameCount) {
            let t = Float(i) / Float(sampleRate)
            let fundamental = sinf(2 * .pi * freq * t)
            let h3 = sinf(2 * .pi * freq * 3.0 * t) * 0.25
            let h5 = sinf(2 * .pi * freq * 5.0 * t) * 0.12
            var s = fundamental + h3 + h5
            if i < atkF { s *= Float(i) / Float(max(1, atkF)) }
            else if i >= relStart {
                let relF = Int(frameCount) - relStart
                s *= 1 - Float(i - relStart) / Float(max(1, relF))
            }
            data[i] = softClip(s)
        }
        normalizeToTarget(data: data, frames: Int(frameCount), target: 0.85, drive: globalLoudnessDrive)
        return buf
    }

    /// `tones`: (frequency, dur, release, offset)
    private func makeBeepSequence(_ tones: [(Float, Double, Double, Double)], totalDur: Double) -> AVAudioPCMBuffer? {
        guard let audioFormat else { return nil }
        let totalFrames = AVAudioFrameCount(sampleRate * totalDur)
        guard let buf = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: totalFrames),
              let data = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = totalFrames
        for i in 0..<Int(totalFrames) { data[i] = 0 }
        for tone in tones {
            let startFrame = Int(sampleRate * tone.3)
            let toneFrames = Int(sampleRate * tone.1)
            let atkF = Int(sampleRate * 0.005)
            let relStart = toneFrames - Int(sampleRate * tone.2)
            for i in 0..<toneFrames {
                let g = startFrame + i
                guard g < Int(totalFrames) else { break }
                let t = Float(i) / Float(sampleRate)
                let fundamental = sinf(2 * .pi * tone.0 * t)
                let h3 = sinf(2 * .pi * tone.0 * 3.0 * t) * 0.25
                let h5 = sinf(2 * .pi * tone.0 * 5.0 * t) * 0.12
                var s = fundamental + h3 + h5
                if i < atkF { s *= Float(i) / Float(max(1, atkF)) }
                else if i >= relStart {
                    let relF = toneFrames - relStart
                    s *= 1 - Float(i - relStart) / Float(max(1, relF))
                }
                data[g] += softClip(s)
            }
        }
        normalizeToTarget(data: data, frames: Int(totalFrames), target: 0.85, drive: globalLoudnessDrive)
        return buf
    }

    // MARK: - Helpers

    private func softClip(_ x: Float) -> Float {
        let driven = tanhf(x * 2.2)
        return driven / tanhf(2.2)
    }

    private func normalizeToTarget(data: UnsafeMutablePointer<Float>, frames: Int, target: Float, drive: Float = 1.0) {
        var peak: Float = 0
        for i in 0..<frames { peak = max(peak, abs(data[i])) }
        guard peak > 0 else { return }
        let scale = target / peak
        for i in 0..<frames { data[i] *= scale }
        guard drive > 1.001 else { return }
        for i in 0..<frames { data[i] = softClip(data[i] * drive) }
        var postPeak: Float = 0
        for i in 0..<frames { postPeak = max(postPeak, abs(data[i])) }
        guard postPeak > 0 else { return }
        let postScale = target / postPeak
        for i in 0..<frames { data[i] *= postScale }
    }
}
