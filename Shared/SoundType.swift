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

    case coachStart, coachSplit, coachRest, coachFinish
    case arenaStart, arenaSplit, arenaRest, arenaFinish

    case gateStart, gateSplit, gateRest, gateFinish
    case peaStart, peaSplit, peaRest, peaFinish
    case roundStart, roundSplit, roundRest, roundFinish
    case reedStart, reedSplit, reedRest, reedFinish

    case rimStart, rimSplit, rimRest, rimFinish
    case malletStart, malletSplit, malletRest, malletFinish
    case glassStart, glassSplit, glassRest, glassFinish

    static let rimCases: [SoundType] = [.rimStart, .rimSplit, .rimRest, .rimFinish]
    static let malletCases: [SoundType] = [.malletStart, .malletSplit, .malletRest, .malletFinish]
    static let glassCases: [SoundType] = [.glassStart, .glassSplit, .glassRest, .glassFinish]
    static let gateCases: [SoundType] = [.gateStart, .gateSplit, .gateRest, .gateFinish]
    static let peaCases: [SoundType] = [.peaStart, .peaSplit, .peaRest, .peaFinish]
    static let roundCases: [SoundType] = [.roundStart, .roundSplit, .roundRest, .roundFinish]
    static let reedCases: [SoundType] = [.reedStart, .reedSplit, .reedRest, .reedFinish]
    static let coachCases: [SoundType] = [.coachStart, .coachSplit, .coachRest, .coachFinish]
    static let arenaCases: [SoundType] = [.arenaStart, .arenaSplit, .arenaRest, .arenaFinish]
    static let timingCases: [SoundType] = [.startTriad, .splitTick, .restBell, .finishArpeggio]
    static let trackCases: [SoundType] = [.trackStart, .trackSplit, .trackRest, .trackFinish]
    static let woodCases: [SoundType] = [.woodStart, .woodSplit, .woodRest, .woodFinish]
    static var synthesizedCases: [SoundType] { sets.flatMap(\.sounds) }

    static var fieldCases: [SoundType] {
        [.whistleShort, .whistleStandard, .whistleQixinlu, .whistleDouble, .whistleTriple, .airHorn, .buzzer]
    }

    static let groups: [(title: String, sounds: [SoundType])] = [
        ("sound_group_coach", coachCases), ("sound_group_arena", arenaCases),
        ("sound_group_field", fieldCases),
        ("sound_group_gate", gateCases),
        ("sound_group_pea", peaCases),
        ("sound_group_round", roundCases),
        ("sound_group_reed", reedCases),
        ("sound_group_track", trackCases),
        ("sound_group_timing", timingCases), ("sound_group_wood", woodCases),
        ("sound_group_glass", glassCases),
        ("sound_group_mallet", malletCases),
        ("sound_group_rim", rimCases)
    ]
    /// Each complete set has the same roles in playback order. The legacy
    /// collection contains individual samples, not a matched set.
    static var sets: [(title: String, sounds: [SoundType])] { groups.filter { $0.sounds.count == 4 } }
    static var paletteOrder: [SoundType] { groups.flatMap(\.sounds) }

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
        case .gateStart: return "sound_gate_start"
        case .gateSplit: return "sound_gate_split"
        case .gateRest: return "sound_gate_rest"
        case .gateFinish: return "sound_gate_finish"
        case .peaStart: return "sound_pea_start"
        case .peaSplit: return "sound_pea_split"
        case .peaRest: return "sound_pea_rest"
        case .peaFinish: return "sound_pea_finish"
        case .roundStart: return "sound_round_start"
        case .roundSplit: return "sound_round_split"
        case .roundRest: return "sound_round_rest"
        case .roundFinish: return "sound_round_finish"
        case .reedStart: return "sound_reed_start"
        case .reedSplit: return "sound_reed_split"
        case .reedRest: return "sound_reed_rest"
        case .reedFinish: return "sound_reed_finish"
        case .glassStart: return "sound_glass_start"
        case .glassSplit: return "sound_glass_split"
        case .glassRest: return "sound_glass_rest"
        case .glassFinish: return "sound_glass_finish"
        case .malletStart: return "sound_mallet_start"
        case .malletSplit: return "sound_mallet_split"
        case .malletRest: return "sound_mallet_rest"
        case .malletFinish: return "sound_mallet_finish"
        case .rimStart: return "sound_rim_start"
        case .rimSplit: return "sound_rim_split"
        case .rimRest: return "sound_rim_rest"
        case .rimFinish: return "sound_rim_finish"
        case .coachStart: return "sound_coach_start"
        case .coachSplit: return "sound_coach_split"
        case .coachRest: return "sound_coach_rest"
        case .coachFinish: return "sound_coach_finish"
        case .arenaStart: return "sound_arena_start"
        case .arenaSplit: return "sound_arena_split"
        case .arenaRest: return "sound_arena_rest"
        case .arenaFinish: return "sound_arena_finish"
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
        case .gateStart: return "sound_hint_gate_start"
        case .gateSplit: return "sound_hint_gate_split"
        case .gateRest: return "sound_hint_gate_rest"
        case .gateFinish: return "sound_hint_gate_finish"
        case .peaStart: return "sound_hint_pea_start"
        case .peaSplit: return "sound_hint_pea_split"
        case .peaRest: return "sound_hint_pea_rest"
        case .peaFinish: return "sound_hint_pea_finish"
        case .roundStart: return "sound_hint_round_start"
        case .roundSplit: return "sound_hint_round_split"
        case .roundRest: return "sound_hint_round_rest"
        case .roundFinish: return "sound_hint_round_finish"
        case .reedStart: return "sound_hint_reed_start"
        case .reedSplit: return "sound_hint_reed_split"
        case .reedRest: return "sound_hint_reed_rest"
        case .reedFinish: return "sound_hint_reed_finish"
        case .glassStart: return "sound_hint_glass_start"
        case .glassSplit: return "sound_hint_glass_split"
        case .glassRest: return "sound_hint_glass_rest"
        case .glassFinish: return "sound_hint_glass_finish"
        case .malletStart: return "sound_hint_mallet_start"
        case .malletSplit: return "sound_hint_mallet_split"
        case .malletRest: return "sound_hint_mallet_rest"
        case .malletFinish: return "sound_hint_mallet_finish"
        case .rimStart: return "sound_hint_rim_start"
        case .rimSplit: return "sound_hint_rim_split"
        case .rimRest: return "sound_hint_rim_rest"
        case .rimFinish: return "sound_hint_rim_finish"
        case .coachStart: return "sound_hint_coach_start"
        case .coachSplit: return "sound_hint_coach_split"
        case .coachRest: return "sound_hint_coach_rest"
        case .coachFinish: return "sound_hint_coach_finish"
        case .arenaStart: return "sound_hint_arena_start"
        case .arenaSplit: return "sound_hint_arena_split"
        case .arenaRest: return "sound_hint_arena_rest"
        case .arenaFinish: return "sound_hint_arena_finish"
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
