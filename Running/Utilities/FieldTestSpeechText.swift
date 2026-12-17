import Foundation

nonisolated enum FieldTestSpeechText {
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
