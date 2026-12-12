import Foundation

// MARK: - HIT Builder
//
// Mladen Jovanovic's HIT Builder v2.0 (November 2019), reduced to what a coach
// needs at the track: a prescription, the speed it asks of each athlete, the
// shuttle distance that speed covers, and lanes that keep a squad together.
// Every formula below is the workbook's own, and every prescription row is its
// "tblHITprescription" table.

nonisolated struct HITDose: Hashable, Codable, Sendable {
    var from: Double
    var to: Double
}

nonisolated struct HITTemplate: Identifiable, Hashable, Codable, Sendable {
    enum RestKind: String, Codable, Hashable, Sendable { case passive, active, either }

    /// The code on the record sheet: "N-PSI", "RST".
    var code: String
    /// As the workbook prints it: "15:15", "1':2'", "15sec".
    var variation: String
    var workSeconds: Double
    /// Work intensity in percent. Nil where the workbook prints "all-out" or "sub-max".
    var mas: HITDose?
    var ift: HITDose?
    var asr: HITDose?
    /// Nil when the workbook gives a bound instead of a time.
    var restSeconds: Double?
    var restGuide: String?
    var restKind: RestKind
    /// Intensity of an active rest, in percent.
    var restMAS: HITDose?
    var restIFT: HITDose?
    /// Volume, sets and the rest between sets as printed: "10-15 x 1min", "1-2sets", "3-5min".
    var volume: String
    var sets: String
    var restBetweenSets: String

    var id: String { code + " " + variation }
    var categoryKey: String { "hit_category_" + code.lowercased().replacingOccurrences(of: "-", with: "_") }

    func dose(for method: HITMethod) -> HITDose? {
        switch method {
        case .mas: return mas
        case .ift: return ift
        case .asr: return asr
        }
    }

    var methods: [HITMethod] { HITMethod.allCases.filter { dose(for: $0) != nil } }

    /// With strict limits, use the first step inside the recommended range.
    var defaultRestSeconds: Double {
        if let restSeconds { return restSeconds }
        guard let restGuide, let limit = Self.secondsFromGuide(restGuide) else { return 60 }
        let step = limit > 60 ? 5.0 : 0.5
        if restGuide.hasPrefix(">") { return limit + step }
        if restGuide.hasPrefix("<") { return max(0.5, limit - step) }
        return limit
    }

    /// ">2min" is 120, "<20sec" is 20.
    static func secondsFromGuide(_ guide: String?) -> Double? {
        guard let guide,
              let number = Double(guide.filter { $0.isNumber || $0 == "." }) else { return nil }
        return guide.lowercased().contains("min") ? number * 60 : number
    }

    /// Repetitions in one set, where the workbook counts them.
    var repsRange: ClosedRange<Int>? {
        if volume.hasSuffix(" reps") { return Self.range(String(volume.dropLast(5))) }
        if let cross = volume.firstIndex(of: "x") { return Self.range(String(volume[..<cross])) }
        return nil
    }

    /// Minutes in one set, where the workbook only gives a duration.
    var minutesRange: ClosedRange<Int>? {
        volume.hasSuffix("min") && !volume.contains(" x ") ? Self.range(volume) : nil
    }

    var setsRange: ClosedRange<Int> { Self.range(sets) ?? 1...1 }

    var setRestRange: ClosedRange<Int>? { Self.range(restBetweenSets) }

    /// What a set holds to begin with: the lowest repetition count the workbook
    /// gives, or as many as its shortest duration fits.
    var defaultReps: Int {
        if let reps = repsRange { return reps.lowerBound }
        if let minutes = minutesRange {
            return max(1, Int((Double(minutes.lowerBound) * 60 / (workSeconds + defaultRestSeconds)).rounded(.down)))
        }
        return 1
    }

    var defaultSets: Int { setsRange.lowerBound }

    /// Seconds between sets to begin with.
    var defaultSetRest: Double { Double(setRestRange?.lowerBound ?? 0) * 60 }

    /// "a-b", the way every range in the table is written.
    private static func range(_ text: String) -> ClosedRange<Int>? {
        let digits = text.filter { $0.isNumber || $0 == "-" }
        let parts = digits.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, let low = Int(parts[0]), let high = Int(parts[1]), low <= high else { return nil }
        return low...high
    }
}

nonisolated enum HITLibrary {
    /// In the workbook's order.
    static let categories = ["I-PLI", "N-PLI", "E-PLI", "I-ALI", "N-ALI", "E-ALI",
                             "I-PSI", "N-PSI", "E-PSI", "I-ASI", "N-ASI", "E-ASI",
                             "Tempo", "I-SIT", "E-SIT", "RST", "IR"]

    static let attribution = "HIT Builder v2.0 · Mladen Jovanovic · complementarytraining.com"

    static func templates(in category: String) -> [HITTemplate] {
        all.filter { $0.code == category }
    }

    private typealias D = HITDose

    private static func t(_ code: String, _ variation: String, _ work: Double,
                          mas: D? = nil, ift: D? = nil, asr: D? = nil,
                          rest: Double? = nil, guide: String? = nil, kind: HITTemplate.RestKind = .passive,
                          restMAS: D? = nil, restIFT: D? = nil,
                          _ volume: String, _ sets: String, _ between: String) -> HITTemplate {
        HITTemplate(code: code, variation: variation, workSeconds: work, mas: mas, ift: ift, asr: asr,
                    restSeconds: rest, restGuide: guide, restKind: kind, restMAS: restMAS, restIFT: restIFT,
                    volume: volume, sets: sets, restBetweenSets: between)
    }

    private static let shortVolume = "4-8min", shortSets = "2-6", shortBetween = "3-5min"

    /// The 74 rows of tblHITprescription.
    static let all: [HITTemplate] = [
        // Passive long intervals: 1, 1:30, 2 and 3 minutes of work.
        t("I-PLI", "1':2'", 60, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 120, "10-15 x 1min", "1-2sets", "3-5min"),
        t("I-PLI", "1'30':3'", 90, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 180, "8-12 x 90sec", "1-2sets", "3-5min"),
        t("I-PLI", "2':4'", 120, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 240, "6-10 x 2min", "1-2sets", "4-6min"),
        t("I-PLI", "3':6'", 180, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 360, "5-8 x 3min", "1-2sets", "5-7min"),
        t("N-PLI", "1':1'", 60, mas: D(from: 95, to: 105), ift: D(from: 80, to: 90), rest: 60, "10-15 x 1min", "1-2sets", "3-5min"),
        t("N-PLI", "1'30':1'30", 90, mas: D(from: 95, to: 105), ift: D(from: 80, to: 90), rest: 90, "8-12 x 90sec", "1-2sets", "3-5min"),
        t("N-PLI", "2':2'", 120, mas: D(from: 95, to: 105), ift: D(from: 80, to: 90), rest: 120, "6-10 x 2min", "1-2sets", "4-6min"),
        t("N-PLI", "3':3'", 180, mas: D(from: 95, to: 105), ift: D(from: 80, to: 90), rest: 120, "5-8 x 3min", "1-2sets", "5-7min"),
        t("E-PLI", "1':30''", 60, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 30, "10-15 x 1min", "1-2sets", "3-5min"),
        t("E-PLI", "1'30:45''", 90, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 45, "8-12 x 90sec", "1-2sets", "3-5min"),
        t("E-PLI", "2':1'", 120, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 60, "6-10 x 2min", "1-2sets", "4-6min"),
        t("E-PLI", "3':1'30", 180, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 90, "5-8 x 3min", "1-2sets", "5-7min"),
        // Active long intervals: the rest is a jog.
        t("I-ALI", "1':2'", 60, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 120, kind: .active, restMAS: D(from: 60, to: 70), restIFT: D(from: 50, to: 60), "10-15 x 1min", "1-2sets", "3-5min"),
        t("I-ALI", "1'30':3'", 90, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 180, kind: .active, restMAS: D(from: 60, to: 70), restIFT: D(from: 50, to: 60), "8-12 x 90sec", "1-2sets", "3-5min"),
        t("I-ALI", "2':4'", 120, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 240, kind: .active, restMAS: D(from: 60, to: 70), restIFT: D(from: 50, to: 60), "6-10 x 2min", "1-2sets", "4-6min"),
        t("I-ALI", "3':6'", 180, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 360, kind: .active, restMAS: D(from: 60, to: 70), restIFT: D(from: 50, to: 60), "5-8 x 3min", "1-2sets", "5-7min"),
        t("N-ALI", "1':1'", 60, mas: D(from: 85, to: 95), ift: D(from: 70, to: 80), rest: 60, kind: .active, restMAS: D(from: 55, to: 65), restIFT: D(from: 45, to: 55), "10-15 x 1min", "1-2sets", "3-5min"),
        t("N-ALI", "1'30':1'30", 90, mas: D(from: 85, to: 95), ift: D(from: 70, to: 80), rest: 90, kind: .active, restMAS: D(from: 55, to: 65), restIFT: D(from: 45, to: 55), "8-12 x 90sec", "1-2sets", "3-5min"),
        t("N-ALI", "2':2'", 120, mas: D(from: 85, to: 95), ift: D(from: 70, to: 80), rest: 120, kind: .active, restMAS: D(from: 55, to: 65), restIFT: D(from: 45, to: 55), "6-10 x 2min", "1-2sets", "4-6min"),
        t("N-ALI", "3':3'", 180, mas: D(from: 85, to: 95), ift: D(from: 70, to: 80), rest: 120, kind: .active, restMAS: D(from: 55, to: 65), restIFT: D(from: 45, to: 55), "5-8 x 3min", "1-2sets", "5-7min"),
        t("E-ALI", "1':30''", 60, mas: D(from: 80, to: 90), ift: D(from: 65, to: 75), rest: 30, kind: .active, restMAS: D(from: 50, to: 60), restIFT: D(from: 40, to: 50), "10-15 x 1min", "1-2sets", "3-5min"),
        t("E-ALI", "1'30:45''", 90, mas: D(from: 80, to: 90), ift: D(from: 65, to: 75), rest: 45, kind: .active, restMAS: D(from: 50, to: 60), restIFT: D(from: 40, to: 50), "8-12 x 90sec", "1-2sets", "3-5min"),
        t("E-ALI", "2':1'", 120, mas: D(from: 80, to: 90), ift: D(from: 65, to: 75), rest: 60, kind: .active, restMAS: D(from: 50, to: 60), restIFT: D(from: 40, to: 50), "6-10 x 2min", "1-2sets", "4-6min"),
        t("E-ALI", "3':1'30", 180, mas: D(from: 80, to: 90), ift: D(from: 65, to: 75), rest: 90, kind: .active, restMAS: D(from: 50, to: 60), restIFT: D(from: 40, to: 50), "5-8 x 3min", "1-2sets", "5-7min"),
        // Passive short intervals, 10 to 30 seconds.
        t("I-PSI", "10:20", 10, mas: D(from: 120, to: 130), ift: D(from: 102.5, to: 110), asr: D(from: 20, to: 30), rest: 20, shortVolume, shortSets, shortBetween),
        t("I-PSI", "15:30", 15, mas: D(from: 120, to: 130), ift: D(from: 102.5, to: 110), asr: D(from: 20, to: 30), rest: 30, shortVolume, shortSets, shortBetween),
        t("I-PSI", "20:40", 20, mas: D(from: 120, to: 130), ift: D(from: 102.5, to: 110), asr: D(from: 20, to: 30), rest: 40, shortVolume, shortSets, shortBetween),
        t("I-PSI", "30:60", 30, mas: D(from: 120, to: 130), ift: D(from: 102.5, to: 110), asr: D(from: 20, to: 30), rest: 60, shortVolume, shortSets, shortBetween),
        t("N-PSI", "10:10", 10, mas: D(from: 110, to: 120), ift: D(from: 95, to: 102.5), asr: D(from: 10, to: 20), rest: 10, shortVolume, shortSets, shortBetween),
        t("N-PSI", "15:15", 15, mas: D(from: 110, to: 120), ift: D(from: 95, to: 102.5), asr: D(from: 10, to: 20), rest: 15, shortVolume, shortSets, shortBetween),
        t("N-PSI", "20:20", 20, mas: D(from: 110, to: 120), ift: D(from: 95, to: 102.5), asr: D(from: 10, to: 20), rest: 20, shortVolume, shortSets, shortBetween),
        t("N-PSI", "30:30", 30, mas: D(from: 110, to: 120), ift: D(from: 95, to: 102.5), asr: D(from: 10, to: 20), rest: 30, shortVolume, shortSets, shortBetween),
        t("E-PSI", "10:05", 10, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 5, shortVolume, shortSets, shortBetween),
        t("E-PSI", "15:07", 15, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 7.5, shortVolume, shortSets, shortBetween),
        t("E-PSI", "20:10", 20, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 10, shortVolume, shortSets, shortBetween),
        t("E-PSI", "30:15", 30, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 15, shortVolume, shortSets, shortBetween),
        t("E-PSI", "30:10", 30, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 10, shortVolume, shortSets, shortBetween),
        t("E-PSI", "45:15", 45, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 15, shortVolume, shortSets, shortBetween),
        // Active short intervals.
        t("I-ASI", "10:20", 10, mas: D(from: 110, to: 120), ift: D(from: 95, to: 102.5), asr: D(from: 10, to: 20), rest: 20, kind: .active, restMAS: D(from: 60, to: 70), restIFT: D(from: 50, to: 60), shortVolume, shortSets, shortBetween),
        t("I-ASI", "15:30", 15, mas: D(from: 110, to: 120), ift: D(from: 95, to: 102.5), asr: D(from: 10, to: 20), rest: 30, kind: .active, restMAS: D(from: 60, to: 70), restIFT: D(from: 50, to: 60), shortVolume, shortSets, shortBetween),
        t("I-ASI", "20:40", 20, mas: D(from: 110, to: 120), ift: D(from: 95, to: 102.5), asr: D(from: 10, to: 20), rest: 40, kind: .active, restMAS: D(from: 60, to: 70), restIFT: D(from: 50, to: 60), shortVolume, shortSets, shortBetween),
        t("I-ASI", "30:60", 30, mas: D(from: 110, to: 120), ift: D(from: 95, to: 102.5), asr: D(from: 10, to: 20), rest: 60, kind: .active, restMAS: D(from: 60, to: 70), restIFT: D(from: 50, to: 60), shortVolume, shortSets, shortBetween),
        t("N-ASI", "10:10", 10, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 10, kind: .active, restMAS: D(from: 55, to: 65), restIFT: D(from: 45, to: 55), shortVolume, shortSets, shortBetween),
        t("N-ASI", "15:15", 15, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 15, kind: .active, restMAS: D(from: 55, to: 65), restIFT: D(from: 45, to: 55), shortVolume, shortSets, shortBetween),
        t("N-ASI", "20:20", 20, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 20, kind: .active, restMAS: D(from: 55, to: 65), restIFT: D(from: 45, to: 55), shortVolume, shortSets, shortBetween),
        t("N-ASI", "30:30", 30, mas: D(from: 100, to: 110), ift: D(from: 85, to: 95), asr: D(from: 0, to: 10), rest: 30, kind: .active, restMAS: D(from: 55, to: 65), restIFT: D(from: 45, to: 55), shortVolume, shortSets, shortBetween),
        t("E-ASI", "10:05", 10, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 5, kind: .active, restMAS: D(from: 50, to: 60), restIFT: D(from: 40, to: 50), shortVolume, shortSets, shortBetween),
        t("E-ASI", "15:07", 15, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 7.5, kind: .active, restMAS: D(from: 50, to: 60), restIFT: D(from: 40, to: 50), shortVolume, shortSets, shortBetween),
        t("E-ASI", "20:10", 20, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 10, kind: .active, restMAS: D(from: 50, to: 60), restIFT: D(from: 40, to: 50), shortVolume, shortSets, shortBetween),
        t("E-ASI", "30:15", 30, mas: D(from: 90, to: 100), ift: D(from: 75, to: 85), rest: 15, kind: .active, restMAS: D(from: 50, to: 60), restIFT: D(from: 40, to: 50), shortVolume, shortSets, shortBetween),
        t("E-ASI", "30:10", 30, mas: D(from: 80, to: 90), ift: D(from: 65, to: 75), rest: 10, kind: .active, restMAS: D(from: 45, to: 55), restIFT: D(from: 35, to: 45), shortVolume, shortSets, shortBetween),
        t("E-ASI", "45:15", 45, mas: D(from: 80, to: 90), ift: D(from: 65, to: 75), rest: 15, kind: .active, restMAS: D(from: 45, to: 55), restIFT: D(from: 35, to: 45), shortVolume, shortSets, shortBetween),
        // Tempo.
        t("Tempo", "10:30", 10, mas: D(from: 135, to: 145), ift: D(from: 115, to: 125), asr: D(from: 35, to: 44), rest: 30, "10-15min", "2-5 sets", "3-5min"),
        t("Tempo", "15:45", 15, mas: D(from: 130, to: 140), ift: D(from: 110, to: 120), asr: D(from: 33, to: 41), rest: 45, "10-15min", "2-5 sets", "3-5min"),
        t("Tempo", "20:60", 20, mas: D(from: 130, to: 140), ift: D(from: 105, to: 115), asr: D(from: 31, to: 39), rest: 60, "10-15min", "2-5 sets", "3-5min"),
        t("Tempo", "30:90", 30, mas: D(from: 125, to: 135), ift: D(from: 102.5, to: 110), asr: D(from: 27, to: 34), rest: 90, "10-15min", "2-5 sets", "3-5min"),
        t("Tempo", "45:135", 45, mas: D(from: 120, to: 130), ift: D(from: 100, to: 105), asr: D(from: 22, to: 28), rest: 135, "10-15min", "2-5 sets", "3-5min"),
        t("Tempo", "60:180", 60, mas: D(from: 115, to: 125), ift: D(from: 95, to: 102.5), asr: D(from: 18, to: 23), rest: 180, "10-15min", "2-5 sets", "3-5min"),
        // Sprint intervals are all-out or sub-max: only the anaerobic reserve applies, and rest is a bound.
        t("I-SIT", "15sec", 15, asr: D(from: 77, to: 82), guide: ">2min", kind: .either, "3-8 reps", "1-3 sets", "5-10 min"),
        t("I-SIT", "20sec", 20, asr: D(from: 72, to: 77), guide: ">2min", kind: .either, "3-8 reps", "1-3 sets", "5-10 min"),
        t("I-SIT", "30sec", 30, asr: D(from: 63, to: 68), guide: ">3min", kind: .either, "3-6 reps", "1-3 sets", "5-10 min"),
        t("I-SIT", "45sec", 45, asr: D(from: 51, to: 56), guide: ">4min", kind: .either, "3-6 reps", "1-3 sets", "5-10 min"),
        t("E-SIT", "15sec", 15, asr: D(from: 54, to: 66), guide: "<2min", kind: .either, "5-12 reps", "1-4 sets", "4-6min"),
        t("E-SIT", "20sec", 20, asr: D(from: 50, to: 62), guide: "<2min", kind: .either, "5-12 reps", "1-4 sets", "4-6min"),
        t("E-SIT", "30sec", 30, asr: D(from: 44, to: 54), guide: "<3min", kind: .either, "5-10 reps", "1-4 sets", "5-7min"),
        t("E-SIT", "45sec", 45, asr: D(from: 36, to: 45), guide: "<4min", kind: .either, "5-10 reps", "1-4 sets", "5-7min"),
        t("RST", "2sec", 2, asr: D(from: 92, to: 97), guide: "<20sec", kind: .either, "6-10 reps", "2-4sets", "5-10min"),
        t("RST", "4sec", 4, asr: D(from: 90, to: 95), guide: "<20sec", kind: .either, "6-10 reps", "2-4sets", "5-10min"),
        t("RST", "6sec", 6, asr: D(from: 87, to: 92), guide: "<20sec", kind: .either, "6-10 reps", "2-5set", "5-10min"),
        t("RST", "8sec", 8, asr: D(from: 85, to: 90), guide: "<20sec", kind: .either, "6-10 reps", "2-4sets", "5-10min"),
        // Intermittent recovery. The 10 s row also gives an ASR range.
        t("IR", "10sec", 10, mas: D(from: 100, to: 110), asr: D(from: 0, to: 10), rest: 20, "10-15min", "2-5 sets", "3-5min"),
        t("IR", "15sec", 15, mas: D(from: 95, to: 105), rest: 30, "10-15min", "2-5 sets", "3-5min"),
        t("IR", "20sec", 20, mas: D(from: 90, to: 100), rest: 40, "10-15min", "2-5 sets", "3-5min"),
        t("IR", "30sec", 30, mas: D(from: 85, to: 95), rest: 60, "10-15min", "2-5 sets", "3-5min")
    ]
}

// MARK: - Prescribing

/// What a prescription is written against.
nonisolated enum HITMethod: String, CaseIterable, Codable, Sendable {
    case mas, ift, asr

    var nameKey: String { "hit_method_" + rawValue }
}

/// One of the three speeds a prescription is written against.
nonisolated enum HITMarker: String, Codable, Hashable, Sendable {
    case mas, mss, vift

    var title: String { self == .vift ? "VIFT" : rawValue.uppercased() }
}

/// An athlete's speeds in m/s, the unit HIT Builder and the HIIT Manual print them in.
nonisolated struct HITMarkers: Hashable, Codable, Sendable {
    var mas: Double?
    var mss: Double?
    var vift: Double?

    /// The manual's stand-in when only the 30-15 was done: assume MAS = IFT / 1.2.
    var effectiveMAS: Double? { mas ?? vift.map { $0 / 1.2 } }
    var masIsEstimated: Bool { mas == nil && vift != nil }

    func supports(_ method: HITMethod) -> Bool { missing(for: method) == nil }

    /// The speed a method is missing, for "no VIFT yet".
    func missing(for method: HITMethod) -> HITMarker? {
        switch method {
        case .mas:
            return effectiveMAS == nil ? .mas : nil
        case .ift:
            return vift == nil ? .vift : nil
        case .asr:
            if effectiveMAS == nil { return .mas }
            return (mss ?? 0) > (effectiveMAS ?? .infinity) ? nil : .mss
        }
    }
}

/// What one athlete is asked to do.
nonisolated struct HITAthletePlan: Hashable, Sendable {
    var athleteID: UUID
    /// Metres a second.
    var velocity: Double
    /// Metres in one shuttle, rounded as the workbook rounds it.
    var distance: Int

    /// How far off a lane's distance the athlete's own is, as a fraction.
    func deviation(from target: Int) -> Double { (Double(distance) - Double(target)) / Double(max(1, distance)) }
}

/// One lane: athletes who can share a cone distance.
nonisolated struct HITGroup: Hashable, Sendable, Identifiable {
    var letter: String
    /// Metres between the cones.
    var target: Int
    var members: [HITAthletePlan]
    /// The largest deviation in the lane, as a fraction.
    var maxDeviation: Double

    var id: String { letter }

    init(letter: String, target: Int, members: [HITAthletePlan], maxDeviation: Double) {
        self.letter = letter
        self.target = target
        self.members = members
        self.maxDeviation = maxDeviation
    }

    init(index: Int, target: Int, members: [HITAthletePlan]) {
        let worst = members.map { abs($0.deviation(from: target)) }.max() ?? 0
        let letter = Self.letters[index % Self.letters.count]
        let cycle = index / Self.letters.count
        self.init(letter: cycle == 0 ? letter : letter + String(cycle + 1), target: target, members: members, maxDeviation: worst)
    }

    static let letters: [String] = (0..<26).map { String(UnicodeScalar(65 + $0)) }
}

nonisolated enum HITEngine {
    /// The speed a method asks for at one intensity, in percent.
    static func velocity(for method: HITMethod, markers: HITMarkers, intensityPercent: Double) -> Double? {
        switch method {
        case .mas:
            return markers.effectiveMAS.map { $0 * intensityPercent / 100 }
        case .ift:
            return markers.vift.map { $0 * intensityPercent / 100 }
        case .asr:
            guard let mas = markers.effectiveMAS, let mss = markers.mss, mss > mas else { return nil }
            return mas + (mss - mas) * intensityPercent / 100
        }
    }

    /// Metres of one shuttle: the time left after the start and the turns, at that speed.
    static func shuttleDistance(workSeconds: Double, velocity: Double, shuttles: Int,
                                startLoss: Double, turnLoss: Double) -> Int {
        let count = Double(max(1, shuttles))
        let running = workSeconds - max(0, startLoss) - (count - 1) * max(0, turnLoss)
        let metres = (max(0, running) * max(0, velocity) / count).rounded()
        guard let value = Int(exactly: metres), value <= IntervalPlanLimits.maxRunDistance / max(1, shuttles) else { return 0 }
        return value
    }

    /// Plans every athlete who has what the method needs; the others come back ungrouped.
    static func plans(athletes: [(id: UUID, markers: HITMarkers)], method: HITMethod, intensityPercent: Double,
                      workSeconds: Double, shuttles: Int, startLoss: Double, turnLoss: Double)
        -> (plans: [HITAthletePlan], missing: [UUID]) {
        var plans: [HITAthletePlan] = [], missing: [UUID] = []
        for athlete in athletes {
            guard let velocity = velocity(for: method, markers: athlete.markers, intensityPercent: intensityPercent) else {
                missing.append(athlete.id)
                continue
            }
            plans.append(HITAthletePlan(athleteID: athlete.id, velocity: velocity,
                                        distance: shuttleDistance(workSeconds: workSeconds, velocity: velocity, shuttles: shuttles,
                                                                  startLoss: startLoss, turnLoss: turnLoss)))
        }
        return (plans, missing)
    }

    /// Lanes needed to keep everyone within the allowed difference of their lane:
    /// as many bands of equal width as the spread needs, counted from the longest.
    static func groupCount(maxDistance: Double, minDistance: Double, allowedDiff: Double) -> Int {
        guard maxDistance > 0, maxDistance > minDistance, allowedDiff > 0 else { return 1 }
        return max(1, Int(((maxDistance - minDistance) / (maxDistance * allowedDiff)).rounded(.down)))
    }

    static func groups(for plans: [HITAthletePlan], allowedDiff: Double) -> [HITGroup] {
        guard let top = plans.map(\.distance).max(), let bottom = plans.map(\.distance).min(), bottom > 0 else { return [] }
        let count = groupCount(maxDistance: Double(top), minDistance: Double(bottom), allowedDiff: allowedDiff)
        let width = Double(top - bottom) / Double(count)
        var groups: [HITGroup] = []
        func appendLane(_ members: [HITAthletePlan]) {
            let mean = members.reduce(0) { $0 + Double($1.distance) } / Double(members.count)
            let lane = HITGroup(index: groups.count, target: Int(mean.rounded()), members: members)
            // Equal-width bands can exceed the requested tolerance, especially
            // at shorter distances or when most runners sit near one end.
            if allowedDiff > 0, lane.maxDeviation > allowedDiff + 1e-9,
               let first = members.map(\.distance).max(), let last = members.map(\.distance).min(), first > last {
                let middle = last + (first - last) / 2
                appendLane(members.filter { $0.distance > middle })
                appendLane(members.filter { $0.distance <= middle })
            } else {
                groups.append(lane)
            }
        }
        for band in 0..<count {
            let upper = Double(top) + 0.00001 - Double(band) * width
            // The last band reaches below the shortest, so that one has a lane too.
            let lower = band == count - 1 ? Double(bottom) - 0.1 : upper - width
            let members = plans.filter { Double($0.distance) <= upper && Double($0.distance) > lower }
            guard !members.isEmpty else { continue }
            appendLane(members)
        }
        return groups
    }
}

// MARK: - Estimating markers

/// The workbook's "Calculate MAS and MSS" sheet. Every method takes seconds and metres
/// and returns m/s.
nonisolated enum HITCalculator {
    /// Method #5: MAS from a 1200–2200 m time trial (Bellenger et al., 2015).
    static func mas(timeTrialMetres distance: Double, seconds: Double) -> Double? {
        guard (1200...2200).contains(distance), seconds.isFinite, seconds > 0 else { return nil }
        let speed = distance / seconds * (0.766 + 0.117 * distance / 1000)
        return speed.isFinite && speed > 0 ? speed : nil
    }

    /// Method #4: MSS from one 10–40 m sprint (Clark et al., 2017). `tau` is the
    /// acceleration constant, 0.77 s by default and 0.65–0.85 as a prediction range.
    static func mss(sprintMetres distance: Double, seconds: Double, reactionLoss: Double = 0, tau: Double = 0.77) -> Double? {
        let time = seconds - reactionLoss
        guard (10...40).contains(distance), time > 0, time.isFinite, reactionLoss >= 0,
              tau > 0, tau.isFinite else { return nil }
        // Divide by exp(t/τ) first so a large input cannot produce ∞ / ∞.
        let speed = distance / (time + tau * expm1(-time / tau))
        return speed.isFinite && speed > 0 ? speed : nil
    }

    /// Method #3: MSS from a known MAS and one long sprint, its start loss taken off.
    static func mss(mas: Double, sprintMetres distance: Double, seconds: Double, startLoss: Double = 0) -> Double? {
        let time = seconds - startLoss
        guard mas > 0, distance > 0, time > 0, startLoss >= 0 else { return nil }
        let speed = mas + (distance / time - mas) * exp(0.013 * time)
        return speed.isFinite && speed > mas ? speed : nil
    }

    /// Method #2: MAS and MSS from two long sprints of different length (start loss taken off).
    static func markers(firstSprintMetres d1: Double, seconds t1: Double, secondSprintMetres d2: Double, seconds t2: Double,
                        startLoss: Double = 0) -> (mas: Double, mss: Double)? {
        let time1 = t1 - startLoss, time2 = t2 - startLoss
        guard startLoss >= 0, d1 > 0, d2 > 0, time1 > 0, time2 > 0,
              (d1 < d2 && time1 < time2) || (d1 > d2 && time1 > time2) else { return nil }
        let v1 = d1 / time1, v2 = d2 / time2
        let e1 = exp(-0.013 * time1), e2 = exp(-0.013 * time2)
        let reserve = (v1 - v2) / (e1 - e2)
        let mas = v1 - reserve * e1
        guard mas > 0, reserve > 0, (mas + reserve).isFinite else { return nil }
        return (mas, mas + reserve)
    }

    /// Method #6: VO₂max from MAS (Léger & Mercier, 1984).
    static func vo2max(mas: Double) -> Double { 3.5 * mas * 3.6 }
}

/// What the calculator sheet's boxes hold — typed text, until they make a test.
nonisolated struct HITCalculatorEntry: Hashable, Sendable {
    enum Goal: String, Hashable, Sendable, Identifiable {
        case mas, mss
        var id: String { rawValue }
    }
    enum Sprint: Hashable, Sendable { case oneSprint, longSprint }

    var distance: String = ""
    var minutes: String = ""
    var seconds: String = ""
    /// Method #3 takes the start off a long sprint; the workbook's own default is one second.
    var startLoss: Double = 1

    /// The speed the entries work out to, or nil while they do not make a test.
    func speed(for goal: Goal, sprint: Sprint = .oneSprint, knownMAS: Double? = nil) -> Double? {
        guard let metres = number(distance), metres > 0 else { return nil }
        switch (goal, sprint) {
        case (.mas, _):
            // 5:00 is five minutes, not "no seconds".
            guard let mins = Athlete.trimmed(minutes).isEmpty ? 0 : number(minutes), mins >= 0,
                  let secs = Athlete.trimmed(seconds).isEmpty ? 0 : number(seconds), secs >= 0 else { return nil }
            let total = mins * 60 + secs
            return HITCalculator.mas(timeTrialMetres: metres, seconds: total)
        case (.mss, .oneSprint):
            guard let time = number(seconds), time > 0 else { return nil }
            return HITCalculator.mss(sprintMetres: metres, seconds: time)
        case (.mss, .longSprint):
            guard let time = number(seconds), time > 0, let knownMAS else { return nil }
            return HITCalculator.mss(mas: knownMAS, sprintMetres: metres, seconds: time, startLoss: startLoss)
        }
    }

    /// The range one sprint gives, with τ from 0.65 to 0.85 s.
    func sprintRange() -> ClosedRange<Double>? {
        guard let metres = number(distance), metres > 0, let time = number(seconds), time > 0,
              let low = HITCalculator.mss(sprintMetres: metres, seconds: time, tau: 0.65),
              let high = HITCalculator.mss(sprintMetres: metres, seconds: time, tau: 0.85),
              low <= high, (high * 100).isFinite else { return nil }
        return (low * 100).rounded() / 100...(high * 100).rounded() / 100
    }

    private func number(_ text: String) -> Double? {
        guard let value = Double(Athlete.trimmed(text)), value.isFinite else { return nil }
        return value
    }
}

// MARK: - Lanes into the interval training

/// What the generator hands to the interval training that already exists:
/// one lane a group, every lane on the same clock, each running its own distance.
@MainActor
enum HITPlanBuilder {
    static func categoryName(_ code: String) -> String {
        ("hit_category_" + code.lowercased().replacingOccurrences(of: "-", with: "_")).localized
    }

    /// "15:15" for seconds, "1:00 / 2:00" once minutes are involved.
    static func workRestLabel(workSeconds: Double, restSeconds: Double) -> String {
        if workSeconds < 60, restSeconds < 60 {
            return number(workSeconds) + ":" + (restSeconds < 10 ? "0" : "") + number(restSeconds)
        }
        return clock(workSeconds) + " / " + clock(restSeconds)
    }

    static func trainingName(for template: HITTemplate, restSeconds: Double) -> String {
        categoryName(template.code) + " " + workRestLabel(workSeconds: template.workSeconds, restSeconds: restSeconds)
    }

    /// A speed or a percentage the way it is printed: 102.5, never 102.50 or 95.0.
    static func number(_ value: Double) -> String {
        Int(exactly: value).map(String.init) ?? String(value)
    }

    /// "1:35" for a length of time.
    static func clock(_ seconds: Double) -> String {
        guard let hundredths = Int(exactly: (seconds * 100).rounded()), hundredths >= 0 else { return "—" }
        let rest = hundredths % 100
        let fraction = rest == 0 ? "" : rest % 10 == 0 ? ".\(rest / 10)" : String(format: ".%02d", rest)
        return String(format: "%d:%02d", hundredths / 6000, hundredths / 100 % 60) + fraction
    }

    /// The workbook's shorthand in the coach's language: "10-15 x 1min", "2-6sets",
    /// and a bare "2-6" for the sets of the short intervals. Each word is read
    /// once, from its ending, so "sets" never comes out as "setss".
    static func describe(_ text: String, unit: String? = nil) -> String {
        var words = text.replacingOccurrences(of: " min", with: "min").split(separator: " ").map(String.init)
        if let unit, !words.contains(where: { word in endings.contains { word.hasSuffix($0.suffix) } }) {
            words[words.count - 1] += unit
        }
        return String(words.joined(separator: " "))
            .replacingOccurrences(of: " x ", with: " × ")
            .split(separator: " ")
            .map { localizedWord(String($0)) }
            .joined(separator: " ")
    }

    private static let endings: [(suffix: String, key: String)] = [
        ("sets", "hit_unit_sets"), ("set", "hit_unit_sets"), ("min", "hit_unit_min"),
        ("sec", "hit_unit_sec"), ("reps", "hit_unit_reps")
    ]

    /// "1min" is "1" and the word for minutes; the plural is read before the singular.
    private static func localizedWord(_ word: String) -> String {
        for ending in endings where word.hasSuffix(ending.suffix) {
            return String(word.dropLast(ending.suffix.count)) + ending.key.localized
        }
        return word
    }

    static func groups(_ lanes: [HITGroup], template: HITTemplate, names: [UUID: String],
                       reps: Int, sets: Int, setRestSeconds: Double, restSeconds: Double, shuttles: Int) -> [IntervalGroup] {
        lanes.enumerated().map { index, lane in
            let perShuttle = lane.target
            // The legacy uniform fields store whole seconds. The existing
            // per-rep format preserves half seconds through save and replay.
            let fractional = restSeconds != restSeconds.rounded() || template.workSeconds != template.workSeconds.rounded()
            let steps = fractional ? (0..<max(1, reps)).map { _ in
                IntervalRepeatConfig(runTime: template.workSeconds, restTime: restSeconds)
            } : nil
            return IntervalGroup(
                name: String(format: "hit_lane_name".localized, lane.letter),
                colorHex: GroupColor.allCases[index % GroupColor.allCases.count].rawValue,
                runDistance: perShuttle * max(1, shuttles),
                runTime: Int(template.workSeconds.rounded()),
                restTime: Int(restSeconds.rounded()),
                repetitions: max(1, reps),
                setCount: max(1, sets),
                setRestTime: max(0, setRestSeconds),
                sortOrder: index,
                customRepeats: steps,
                athletes: lane.members.compactMap { names[$0.athleteID] },
                shuttleLength: shuttles > 1 ? perShuttle : nil,
                shuttleCount: shuttles > 1 ? shuttles : nil
            )
        }
    }

    static func training(lanes: [HITGroup], template: HITTemplate, names: [UUID: String],
                         reps: Int, sets: Int, setRestSeconds: Double, restSeconds: Double, shuttles: Int) -> IntervalTraining {
        IntervalTraining(
            name: trainingName(for: template, restSeconds: restSeconds),
            groups: groups(lanes, template: template, names: names, reps: reps, sets: sets,
                           setRestSeconds: setRestSeconds, restSeconds: restSeconds, shuttles: shuttles)
        )
    }
}
