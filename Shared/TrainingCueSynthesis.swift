import AVFoundation

/// Deterministic mono cues, rendered once into the device's playback format.
/// All offsets are measured from the event, never from the previous note's end.
nonisolated enum TrainingCueSynthesis {
    /// A self-contained mono WAV lets the watch play a cue without an engine
    /// graph or a temporary file. Samples from the renderer are Float32.
    static func waveData(_ buffer: AVAudioPCMBuffer) -> Data? {
        guard buffer.format.channelCount == 1, buffer.frameLength > 0,
              let samples = buffer.floatChannelData?[0],
              let rate = UInt32(exactly: buffer.format.sampleRate), rate <= UInt32.max / 4,
              buffer.frameLength <= (UInt32.max - 36) / 4 else { return nil }
        let size = buffer.frameLength * 4
        var data = Data(capacity: 44 + Int(size))
        func write<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        write(36 + size)
        data.append(contentsOf: "WAVEfmt ".utf8)
        write(UInt32(16))
        write(UInt16(3)) // IEEE float
        write(UInt16(1))
        write(rate)
        write(rate * 4)
        write(UInt16(4))
        write(UInt16(32))
        data.append(contentsOf: "data".utf8)
        write(size)
        data.append(UnsafeRawPointer(samples).assumingMemoryBound(to: UInt8.self), count: Int(size))
        return data
    }

    private enum Voice { case pulse, bell, horn, block, coach, arena, gate, pea, round, reed, rim, mallet, glass }

    private struct Note {
        let offset: Double
        let hz: Double
        let length: Double
        let gain: Double

        init(_ offset: Double, _ hz: Double, _ length: Double, _ gain: Double = 1) {
            self.offset = offset
            self.hz = hz
            self.length = length
            self.gain = gain
        }
    }

    private static func score(_ type: SoundType) -> (Voice, [Note])? {
        switch type {
        case .rimStart: return (.rim, [Note(0, 1580, 0.16)])
        case .rimSplit: return (.rim, [Note(0, 1020, 0.070)])
        case .rimRest: return (.rim, [Note(0, 630, 0.115), Note(0.19, 630, 0.16)])
        case .rimFinish: return (.rim, [Note(0, 1500, 0.105), Note(0.15, 1120, 0.115), Note(0.30, 740, 0.23)])
        case .malletStart: return (.mallet, [Note(0, 660, 0.105), Note(0.13, 990, 0.245)])
        case .malletSplit: return (.mallet, [Note(0, 698, 0.135)])
        case .malletRest: return (.mallet, [Note(0, 587, 0.145), Note(0.18, 440, 0.24)])
        case .malletFinish: return (.mallet, [Note(0, 523, 0.12), Note(0.14, 659, 0.12), Note(0.28, 784, 0.40)])
        case .glassStart: return (.glass, [Note(0, 1760, 0.42)])
        case .glassSplit: return (.glass, [Note(0, 1318, 0.11)])
        case .glassRest: return (.glass, [Note(0, 698, 0.52)])
        case .glassFinish: return (.glass, [Note(0, 1568, 0.135), Note(0.16, 1175, 0.135), Note(0.32, 784, 0.37)])
        case .gateStart: return (.gate, [Note(0, 2080, 0.36)])
        case .gateSplit: return (.gate, [Note(0, 2320, 0.082)])
        case .gateRest: return (.gate, [Note(0, 1040, 0.12), Note(0.20, 1040, 0.12)])
        case .gateFinish: return (.gate, [Note(0, 2080, 0.10), Note(0.16, 2080, 0.10), Note(0.32, 1040, 0.36)])
        case .peaStart: return (.pea, [Note(0, 2530, 0.48)])
        case .peaSplit: return (.pea, [Note(0, 2660, 0.122)])
        case .peaRest: return (.pea, [Note(0, 2440, 0.157), Note(0.242, 2455, 0.145)])
        case .peaFinish: return (.pea, [Note(0, 2550, 0.136), Note(0.21, 2460, 0.485)])
        case .roundStart: return (.round, [Note(0, 872, 0.62)])
        case .roundSplit: return (.round, [Note(0, 1310, 0.16)])
        case .roundRest: return (.round, [Note(0, 765, 0.196), Note(0.235, 765, 0.32)])
        case .roundFinish: return (.round, [Note(0, 872, 0.15), Note(0.18, 872, 0.15), Note(0.36, 872, 0.34)])
        case .reedStart: return (.reed, [Note(0, 575, 0.40)])
        case .reedSplit: return (.reed, [Note(0, 698, 0.118)])
        case .reedRest: return (.reed, [Note(0, 460, 0.143), Note(0.238, 460, 0.18)])
        case .reedFinish: return (.reed, [Note(0, 574, 0.145), Note(0.245, 518, 0.45)])
        case .coachStart: return (.coach, [Note(0, 2880, 0.54)])
        case .coachSplit: return (.coach, [Note(0, 3080, 0.125)])
        case .coachRest: return (.coach, [Note(0, 2720, 0.138), Note(0.225, 2720, 0.138)])
        case .coachFinish:
            return (.coach, [Note(0, 2820, 0.104), Note(0.166, 2820, 0.104), Note(0.332, 2820, 0.37)])
        case .arenaStart: return (.arena, [Note(0, 1920, 0.405)])
        case .arenaSplit: return (.arena, [Note(0, 2150, 0.108)])
        case .arenaRest: return (.arena, [Note(0, 2120, 0.14), Note(0.215, 1660, 0.22)])
        case .arenaFinish: return (.arena, [Note(0, 1810, 0.255), Note(0.352, 1810, 0.341)])
        case .startTriad: return (.pulse, [Note(0, 740, 0.085, 0.88), Note(0.095, 1110, 0.215)])
        case .splitTick: return (.pulse, [Note(0, 1568, 0.040), Note(0.064, 1568, 0.040)])
        case .restBell: return (.bell, [Note(0, 554, 0.54)])
        case .finishArpeggio:
            return (.pulse, [Note(0, 1175, 0.092), Note(0.128, 880, 0.092), Note(0.256, 587, 0.29)])
        case .trackStart: return (.horn, [Note(0, 988, 0.32)])
        case .trackSplit: return (.horn, [Note(0, 1480, 0.075)])
        case .trackRest: return (.horn, [Note(0, 622, 0.145), Note(0.215, 622, 0.145)])
        case .trackFinish:
            return (.horn, [Note(0, 784, 0.105), Note(0.17, 784, 0.105), Note(0.34, 784, 0.36)])
        case .woodStart: return (.block, [Note(0, 784, 0.13), Note(0.135, 1175, 0.185)])
        case .woodSplit: return (.block, [Note(0, 1320, 0.088)])
        case .woodRest: return (.block, [Note(0, 494, 0.34)])
        case .woodFinish:
            return (.block, [Note(0, 880, 0.125, 0.83), Note(0.15, 880, 0.125, 0.83), Note(0.30, 659, 0.25)])
        case .airHorn, .buzzer, .whistleStandard, .whistleShort, .whistleDouble, .whistleTriple, .whistleQixinlu:
            return nil
        }
    }

    static func render(_ type: SoundType, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard format.channelCount == 1, format.commonFormat == .pcmFormatFloat32,
              let (voice, notes) = score(type), let last = notes.last else { return nil }
        let rate = format.sampleRate
        let count = Int(((last.offset + last.length) * rate).rounded())
        guard count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        samples.update(repeating: 0, count: count)
        var peak: Float = 0
        for note in notes {
            let start = Int((note.offset * rate).rounded())
            let end = Int(((note.offset + note.length) * rate).rounded())
            let attack = (voice == .block ? 0.001 : 0.003) * rate
            let release = min(0.028, note.length * 0.24) * rate
            for i in start..<end {
                let t = Double(i - start) / rate
                let phase = 2 * Double.pi * note.hz * t
                let ramp = min(1, Double(i - start) / attack, Double(end - 1 - i) / release)
                let edge = ramp * ramp * (3 - 2 * ramp)
                let value: Double
                switch voice {
                case .coach, .arena:
                    // Air pressure rises quickly, then drifts down at release.
                    // Integrate pitch into phase, without changing the event onset.
                    let tau = 2 * Double.pi
                    let releaseTime = max(0, t - note.length + 0.034)
                    let pressure = t - 0.0007 * (1 - exp(-t / 0.008)) - 0.95 * releaseTime * releaseTime
                    let pitch = tau * note.hz * pressure + 0.18 * sin(tau * 26 * t) + 0.05 * sin(tau * 79 * t)
                    if voice == .coach {
                        // Three close resonances beat naturally, without a noise layer.
                        let body = sin(pitch) + 0.34 * sin(pitch + tau * 49 * t)
                            + 0.19 * sin(pitch - tau * 87 * t + 0.7)
                        value = tanh(1.55 * body) * (0.95 + 0.05 * cos(tau * 32 * t))
                    } else {
                        let body = sin(pitch) + 0.23 * sin(2 * pitch + 0.5) + 0.14 * sin(pitch + tau * 34 * t)
                        value = tanh(1.35 * body)
                    }
                case .rim:
                    // Short, inharmonic shell modes with a fast falling attack.
                    let snap = sin(phase * 2.83) + 0.55 * sin(phase * 3.91)
                    let body = sin(phase + 1.6 * (1 - exp(-190 * t))) + 0.42 * sin(1.71 * phase)
                    value = tanh(3 * (body * exp(-2.2 * t / note.length) + snap * exp(-115 * t)))
                case .mallet:
                    let bar = sin(phase) + 0.32 * sin(phase * 4.01) * exp(-28 * t)
                    value = tanh(2.4 * bar * exp(-1.85 * t / note.length))
                case .glass:
                    let shimmer = sin(phase) + 0.23 * sin(phase * 1.003)
                    let ring = sin(phase * 2.69) + 0.42 * sin(phase * 4.13)
                    value = tanh(1.95 * (shimmer * exp(-1.6 * t / note.length) + 0.30 * ring * exp(-14 * t)))
                case .gate:
                    // A clean piezo transducer. A quiet octave survives small speakers.
                    value = tanh(1.24 * (sin(phase) + 0.14 * sin(phase * 2)))
                case .pea:
                    // The moving ball interrupts airflow. The trill accelerates
                    // as pressure builds and the pitch bends down on release.
                    let air = t - 0.0011 * (1 - exp(-t / 0.011)) - 1.2 * pow(max(0, t - note.length + 0.03), 2)
                    let roll = 2 * Double.pi * (29 * t - 0.19 * (1 - exp(-35 * t))) + 0.23 * sin(52 * t)
                    let carrier = 2 * Double.pi * note.hz * air + 0.46 * sin(roll)
                    let cavity = sin(carrier) + 0.29 * sin(1.031 * carrier) + 0.09 * sin(2 * carrier)
                    value = tanh(1.95 * cavity) * (0.83 + 0.17 * cos(roll))
                case .round:
                    // A struck metal shell with a beating rim mode and a fast
                    // inharmonic attack. The tail is damped before the next hit.
                    let rim = sin(phase) + 0.23 * sin(1.006 * phase)
                    let strike = 0.56 * sin(2.485 * phase) * exp(-9 * t) + 0.33 * sin(4.19 * phase) * exp(-28 * t)
                    value = tanh(2.5 * (rim * exp(-2.15 * t / note.length) + strike))
                case .reed:
                    let p = phase - 0.55 * (1 - exp(-90 * t)) + 0.05 * sin(49 * t)
                    let low = sin(p) + 0.55 * sin(2 * p) + 0.35 * sin(3 * p)
                    let high = sin(1.266 * p) + 0.46 * sin(2.532 * p)
                    value = tanh(1.64 * (low + 0.76 * high))
                case .pulse:
                    value = sin(phase) + 0.19 * sin(3 * phase) + 0.06 * sin(5 * phase)
                case .bell:
                    value = sin(phase) * exp(-3.6 * t) + 0.48 * sin(2.01 * phase) * exp(-6 * t)
                        + 0.29 * sin(3.76 * phase) * exp(-19 * t)
                case .horn:
                    let body = sin(phase) + 0.32 * sin(2 * phase) + 0.15 * sin(3 * phase)
                    value = body * (0.91 + 0.09 * cos(2 * .pi * 18 * t))
                case .block:
                    let decay = t / note.length
                    value = sin(phase) * exp(-2.9 * decay) + 0.55 * sin(1.53 * phase) * exp(-5 * decay)
                        + 0.28 * sin(2.68 * phase) * exp(-16 * decay)
                }
                // Retain a percussive attack while lifting the quieter body.
                let shaped = voice == .block || voice == .bell ? tanh(2.6 * value) : value
                samples[i] = Float(shaped * edge * note.gain)
                peak = max(peak, abs(samples[i]))
            }
        }
        guard peak > 0 else { return nil }
        let level: Float = voice == .coach || voice == .arena ? 0.92 : 0.88
        let scale = level / peak
        for i in 0..<count { samples[i] *= scale }
        return buffer
    }
}
