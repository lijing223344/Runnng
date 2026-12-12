import AVFoundation

/// Deterministic mono cues, rendered once into the device's playback format.
/// All offsets are measured from the event, never from the previous note's end.
nonisolated enum TrainingCueSynthesis {
    private enum Voice { case pulse, bell, horn, block }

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
                case .pulse:
                    value = sin(phase) + 0.19 * sin(3 * phase) + 0.06 * sin(5 * phase)
                case .bell:
                    value = sin(phase) * exp(-5.8 * t) + 0.48 * sin(2.01 * phase) * exp(-9 * t)
                        + 0.29 * sin(3.76 * phase) * exp(-19 * t)
                case .horn:
                    let body = sin(phase) + 0.32 * sin(2 * phase) + 0.15 * sin(3 * phase)
                    value = body * (0.91 + 0.09 * cos(2 * .pi * 18 * t))
                case .block:
                    let decay = t / note.length
                    value = sin(phase) * exp(-4 * decay) + 0.55 * sin(1.53 * phase) * exp(-7 * decay)
                        + 0.28 * sin(2.68 * phase) * exp(-16 * decay)
                }
                samples[i] = Float(value * edge * note.gain)
                peak = max(peak, abs(samples[i]))
            }
        }
        guard peak > 0 else { return nil }
        let scale = 0.88 / peak
        for i in 0..<count { samples[i] *= scale }
        return buffer
    }
}
