import AVFoundation

struct MetronomeSettings: Codable, Equatable {
    enum Timbre: String, Codable, CaseIterable {
        case rim, mallet, glass, wood, gate
        var sound: SoundType {
            switch self {
            case .rim: .rimSplit
            case .mallet: .malletSplit
            case .glass: .glassSplit
            case .wood: .woodSplit
            case .gate: .gateSplit
            }
        }
    }

    static let range = 40...240
    var bpm = 170
    var beats = 2
    var timbre = Timbre.rim
    var isValid: Bool { Self.range.contains(bpm) && (1...4).contains(beats) }
}

struct TapTempo {
    private var times = [Double]()

    mutating func tap(at time: Double) -> Int? {
        if let last = times.last {
            if time - last < 0.15 { return nil }
            if time - last > 1.8 { times.removeAll() }
        }
        times.append(time)
        if times.count > 7 { times.removeFirst() }
        guard times.count > 1 else { return nil }
        let gaps = zip(times.dropFirst(), times).map(-).sorted()
        let median = (gaps[gaps.count / 2] + gaps[(gaps.count - 1) / 2]) / 2
        let range = MetronomeSettings.range
        return min(range.upperBound, max(range.lowerBound, Int((60 / median).rounded())))
    }
}

/// The node loops whole bars independently of screen updates. Round absolute
/// beat positions instead of adding a rounded sample count for every beat.
struct MetronomeLoop {
    let buffer: AVAudioPCMBuffer
    let beatCount: Int
    let period: Double

    init?(_ settings: MetronomeSettings, sample: AVAudioPCMBuffer, firstBeat: Int = 0) {
        guard settings.isValid, let source = sample.floatChannelData?[0],
              sample.format.channelCount == 1, sample.frameLength > 0 else { return nil }
        let rate = sample.format.sampleRate
        let beatFrames = rate * 60 / Double(settings.bpm)
        // Pick the closest integer-frame loop among whole bars up to 30 s.
        let bars = max(1, settings.bpm / (2 * settings.beats))
        let framesPerBar = beatFrames * Double(settings.beats)
        func error(_ bars: Int) -> Double {
            let frames = Double(bars) * framesPerBar
            return abs(frames.rounded() - frames) / frames
        }
        let count = ((1...bars).min { error($0) < error($1) } ?? 1) * settings.beats
        let frames = Int((beatFrames * Double(count)).rounded())
        guard Int(sample.frameLength) < Int(beatFrames),
              let pcm = AVAudioPCMBuffer(pcmFormat: sample.format, frameCapacity: AVAudioFrameCount(frames)),
              let output = pcm.floatChannelData?[0] else { return nil }
        pcm.frameLength = pcm.frameCapacity
        output.update(repeating: 0, count: frames)
        for i in 0..<count {
            let offset = Int((Double(i) * beatFrames).rounded())
            let accent = settings.beats > 1 && (firstBeat + i).isMultiple(of: settings.beats)
            let gain: Float = settings.beats == 1 || accent ? 1 : 0.62
            if accent {
                // A perfect fourth above the pulse, with the same attack.
                for j in 0..<(Int(sample.frameLength) * 3 / 4) {
                    let position = Double(j) * 4 / 3
                    let k = Int(position)
                    output[offset + j] = source[k] + Float(position - Double(k)) * (source[k + 1] - source[k])
                }
            } else {
                for j in 0..<Int(sample.frameLength) { output[offset + j] = source[j] * gain }
            }
        }
        buffer = pcm
        beatCount = count
        period = Double(frames) / (rate * Double(count))
    }
}
