import Foundation

// MARK: - SoundType
nonisolated enum SoundType: String, CaseIterable, Identifiable {
    case whistleShort    // single long referee whistle
    case whistleDouble   // two short sharp whistle blasts
    case whistleTriple   // three short whistle blasts
    case airHorn         // stadium air horn
    case buzzer          // gym/stadium buzzer
    case whistleStandard // professional start whistle (same timbre as built-in 3-2-1 GO cue)
    case whistleQixinlu  // crisp short whistle; legacy raw value kept for saved plans
    // Retain the four persisted identifiers of the original timing cues.
    case splitTick, startTriad, restBell, finishArpeggio
    case trackStart, trackSplit, trackRest, trackFinish
    case woodStart, woodSplit, woodRest, woodFinish

    static let timingCases: [SoundType] = [.startTriad, .splitTick, .restBell, .finishArpeggio]
    static let trackCases: [SoundType] = [.trackStart, .trackSplit, .trackRest, .trackFinish]
    static let woodCases: [SoundType] = [.woodStart, .woodSplit, .woodRest, .woodFinish]
    static var synthesizedCases: [SoundType] { timingCases + trackCases + woodCases }

    static var fieldCases: [SoundType] {
        [.whistleShort, .whistleStandard, .whistleQixinlu, .whistleDouble, .whistleTriple, .airHorn, .buzzer]
    }

    /// Display order: the cues the console sets by default come first.
    static var paletteOrder: [SoundType] { synthesizedCases + fieldCases }

    var id: String { rawValue }

    var displayNameKey: String {
        switch self {
        case .whistleShort:  return "sound_whistle_short"
        case .whistleDouble: return "sound_whistle_double"
        case .whistleTriple: return "sound_whistle_triple"
        case .airHorn:       return "sound_air_horn"
        case .buzzer:        return "sound_buzzer"
        case .whistleStandard: return "sound_whistle_standard"
        case .whistleQixinlu: return "sound_whistle_crisp_short"
        case .splitTick:      return "sound_split_tick"
        case .startTriad:     return "sound_start_triad"
        case .restBell:       return "sound_rest_bell"
        case .finishArpeggio: return "sound_finish_arpeggio"
        case .trackStart: return "sound_track_start"
        case .trackSplit: return "sound_track_split"
        case .trackRest: return "sound_track_rest"
        case .trackFinish: return "sound_track_finish"
        case .woodStart: return "sound_wood_start"
        case .woodSplit: return "sound_wood_split"
        case .woodRest: return "sound_wood_rest"
        case .woodFinish: return "sound_wood_finish"
        }
    }

    /// One line on when this cue belongs, shown under the name in the palette.
    var roleHintKey: String {
        switch self {
        case .whistleShort:    return "sound_hint_whistle_short"
        case .whistleDouble:   return "sound_hint_whistle_double"
        case .whistleTriple:   return "sound_hint_whistle_triple"
        case .whistleStandard: return "sound_hint_whistle_standard"
        case .whistleQixinlu:  return "sound_hint_whistle_crisp_short"
        case .airHorn:         return "sound_hint_air_horn"
        case .buzzer:          return "sound_hint_buzzer"
        case .splitTick:       return "sound_hint_split_tick"
        case .startTriad:      return "sound_hint_start_triad"
        case .restBell:        return "sound_hint_rest_bell"
        case .finishArpeggio:  return "sound_hint_finish_arpeggio"
        case .trackStart: return "sound_hint_track_start"
        case .trackSplit: return "sound_hint_track_split"
        case .trackRest: return "sound_hint_track_rest"
        case .trackFinish: return "sound_hint_track_finish"
        case .woodStart: return "sound_hint_wood_start"
        case .woodSplit: return "sound_hint_wood_split"
        case .woodRest: return "sound_hint_wood_rest"
        case .woodFinish: return "sound_hint_wood_finish"
        }
    }

    // Backward-compatible decoding: old values (beepShort, beepDouble, beepTriple) → whistleShort
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SoundType(rawValue: raw) ?? .whistleShort
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

extension SoundType: Codable {}
