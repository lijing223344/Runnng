import Foundation

enum AppRuntimeConfiguration {
    enum LaunchDestination {
        case home
        case miniHurdle
        case fieldTests
        case hitGenerator
        case roster
    }

    enum MiniHurdleSeedScenario: String {
        case athleteProfiles
    }

    enum MiniHurdleScrollTarget: String {
        case top
        case middle
        case layout
        case hurdles
        case measurement
        case measurementVertical
        case bottom

        var anchorID: String {
            switch self {
            case .top:
                return "mini_hurdle_anchor_top"
            case .middle:
                return "mini_hurdle_anchor_middle"
            case .layout:
                return "mini_hurdle_anchor_layout"
            case .hurdles:
                return "mini_hurdle_anchor_hurdles"
            case .measurement:
                return "mini_hurdle_anchor_measurement"
            case .measurementVertical:
                return "mini_hurdle_anchor_measurement_vertical"
            case .bottom:
                return "mini_hurdle_anchor_bottom"
            }
        }
    }

    static func shouldDisableAudio(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains("-ui_testing_disable_sound")
    }

    static func shouldEnableDebugLogs(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains("-debug_logs")
    }

    static func shouldEnableAudioDebugLogs(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains("-debug_audio_logs") || shouldEnableDebugLogs(arguments: arguments)
    }

    static func launchDestination(arguments: [String] = ProcessInfo.processInfo.arguments) -> LaunchDestination {
        if arguments.contains("-ui_testing_open_mini_hurdle") {
            return .miniHurdle
        }
        if arguments.contains("-ui_testing_open_field_tests") {
            return .fieldTests
        }
        if arguments.contains("-ui_testing_open_hit_generator") {
            return .hitGenerator
        }
        if arguments.contains("-ui_testing_open_roster") {
            return .roster
        }
        return .home
    }

    /// How fast the field test clock runs while audio is off, so a UI test does
    /// not sit through twenty minutes of beeps. 1 is real time.
    static func fieldTestTimeScale(arguments: [String] = ProcessInfo.processInfo.arguments) -> Double {
        guard let index = arguments.firstIndex(of: "-ui_testing_field_test_time_scale"),
              index + 1 < arguments.count,
              let scale = Double(arguments[index + 1]), scale > 0 else {
            return 1
        }
        return scale
    }

    static func shouldSeedRoster(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains("-ui_testing_seed_roster")
    }

    static func shouldSeedFieldTestResults(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains("-ui_testing_seed_field_tests")
    }

    static func miniHurdleScrollTarget(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> MiniHurdleScrollTarget? {
        guard let index = arguments.firstIndex(of: "-ui_testing_mini_hurdle_section"),
              index + 1 < arguments.count else {
            return nil
        }
        return MiniHurdleScrollTarget(rawValue: arguments[index + 1])
    }

    static func miniHurdleSeedScenario(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> MiniHurdleSeedScenario? {
        guard let index = arguments.firstIndex(of: "-ui_testing_seed_mini_hurdle"),
              index + 1 < arguments.count else {
            return nil
        }
        return MiniHurdleSeedScenario(rawValue: arguments[index + 1])
    }
}
