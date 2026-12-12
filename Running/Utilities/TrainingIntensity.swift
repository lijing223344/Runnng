import Foundation

enum TrainingIntensity {
    static let fullPercent = 100.0
    static let minPercent = 1.0
    static let maxPercent = 300.0
    static let quickOptions: [Double] = [80, 85, 90, 95, 100]

    static func sanitizeInput(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
    }

    static func parsePercent(_ input: String) -> Double? {
        let sanitized = sanitizeInput(input)
        guard let value = Double(sanitized), value.isFinite, value > 0 else { return nil }
        return value
    }

    static func clampedPercent(_ value: Double) -> Double {
        min(maxPercent, max(minPercent, value))
    }

    static func adjustedTime(
        baseTimeAtHundredPercent: Double,
        intensityPercent: Double
    ) -> Double? {
        guard baseTimeAtHundredPercent > 0, intensityPercent > 0 else { return nil }
        return baseTimeAtHundredPercent * (fullPercent / intensityPercent)
    }

    static func baselineTime(
        trainingTimeAtSelectedIntensity: Double,
        intensityPercent: Double
    ) -> Double? {
        guard trainingTimeAtSelectedIntensity > 0, intensityPercent > 0 else { return nil }
        return trainingTimeAtSelectedIntensity * (intensityPercent / fullPercent)
    }

    /// Round once before splitting the minutes and seconds, including a carry at :59.5.
    static func pacePerKilometre(seconds: Double, metres: Double) -> String {
        guard seconds > 0, seconds.isFinite, metres > 0, metres.isFinite,
              let total = Int(exactly: (seconds * 1_000 / metres).rounded()) else { return "--" }
        return String(total / 60) + String(format: ":%02d", total % 60)
    }

    static func durationText(_ t: Double) -> String {
        guard var totalCs = Int(exactly: (max(0, t) * 100).rounded()) else { return "--" }
        let m = totalCs / 6000
        totalCs %= 6000
        let s = totalCs / 100
        let cs = totalCs % 100
        if m > 0 {
            return cs > 0 ? "\(m)'\(String(format: "%02d", s)).\(String(format: "%02d", cs))\"" : "\(m)'\(String(format: "%02d", s))\""
        }
        return cs > 0
            ? "\(s).\(String(format: "%02d", cs))\("sec_label".localized)"
            : "\(s)\("sec_label".localized)"
    }

    static func displayText(_ value: Double) -> String {
        let rounded = value.rounded()
        if abs(value - rounded) < 0.0001 {
            return String(format: "%.0f", rounded)
        }
        return String(format: "%.1f", value)
    }

    static func isQuickSelected(currentPercent: Double?, option: Double) -> Bool {
        guard let currentPercent else { return false }
        return abs(currentPercent - option) < 0.0001
    }
}
