import Foundation

// MARK: - Athlete (roster)

/// One person on the coach's roster: what identifies them at the track, and the
/// speeds a HIT prescription is written against. Every distance a test covered
/// lives in `FieldTestResult`, so a newer test never finds a stale score here.
nonisolated struct Athlete: Codable, Identifiable, Equatable, Hashable {
    var id: UUID
    var name: String
    /// Jersey number as typed, shown beside the name so a coach can match a
    /// face to a tile from across the court.
    var number: String
    /// Maximal aerobic, maximal sprint and 30-15 speed in m/s, the unit HIT
    /// Builder and the HIIT Manual print them in.
    var mas: Double?
    var mss: Double?
    var vift: Double?
    /// When each speed was last measured — by a field test, a calculator or by
    /// typing it in — so a coach can see how stale a prescription's numbers are.
    /// Nil for speeds that were there before dates were kept.
    var masTestedAt: Date?
    var mssTestedAt: Date?
    var viftTestedAt: Date?
    var createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), name: String, number: String = "",
         mas: Double? = nil, mss: Double? = nil, vift: Double? = nil,
         masTestedAt: Date? = nil, mssTestedAt: Date? = nil, viftTestedAt: Date? = nil,
         createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id
        self.name = Self.trimmed(name)
        self.number = Self.trimmed(number)
        self.mas = mas
        self.mss = mss
        self.vift = vift
        self.masTestedAt = masTestedAt
        self.mssTestedAt = mssTestedAt
        self.viftTestedAt = viftTestedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case number
        case mas
        case mss
        case vift
        case masTestedAt
        case mssTestedAt
        case viftTestedAt
        case createdAt
        case updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        number = try c.decodeIfPresent(String.self, forKey: .number) ?? ""
        mas = try c.decodeIfPresent(Double.self, forKey: .mas)
        mss = try c.decodeIfPresent(Double.self, forKey: .mss)
        vift = try c.decodeIfPresent(Double.self, forKey: .vift)
        masTestedAt = try c.decodeIfPresent(Date.self, forKey: .masTestedAt)
        mssTestedAt = try c.decodeIfPresent(Date.self, forKey: .mssTestedAt)
        viftTestedAt = try c.decodeIfPresent(Date.self, forKey: .viftTestedAt)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    var markers: HITMarkers { HITMarkers(mas: mas, mss: mss, vift: vift) }

    func speed(_ marker: HITMarker) -> Double? {
        switch marker {
        case .mas: mas
        case .mss: mss
        case .vift: vift
        }
    }

    func testedAt(_ marker: HITMarker) -> Date? {
        switch marker {
        case .mas: masTestedAt
        case .mss: mssTestedAt
        case .vift: viftTestedAt
        }
    }

    /// The same athlete with one speed measured at a moment. A nil speed clears it.
    func measuring(_ marker: HITMarker, _ speed: Double?, at date: Date) -> Athlete {
        var updated = self
        // Touched now, whatever day the measurement is from, so a sync takes it as the newer copy.
        updated.updatedAt = Date()
        switch marker {
        case .mas:
            updated.mas = speed
            updated.masTestedAt = speed == nil ? nil : date
        case .mss:
            updated.mss = speed
            updated.mssTestedAt = speed == nil ? nil : date
        case .vift:
            updated.vift = speed
            updated.viftTestedAt = speed == nil ? nil : date
        }
        return updated
    }

    /// The name as it is stored and shown; a blank name is not an athlete.
    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Two athletes may share a name; the number is what tells them apart.
    var label: String {
        number.isEmpty ? name : "\(number) \(name)"
    }

    /// The order the tiles keep for a whole sitting: by jersey number, which is
    /// how a coach picks a face out of a group from across the court. Those
    /// without a number, or with one that is not a number, follow by name.
    static func inTileOrder(_ athletes: [Athlete]) -> [Athlete] {
        athletes.sorted { lhs, rhs in
            switch (Int(lhs.number), Int(rhs.number)) {
            case let (left?, right?) where left != right: return left < right
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    /// What makes two lines the same athlete: the name in any case, with the number.
    private var key: String {
        name.lowercased() + "\u{1F}" + number
    }

    /// A roster pasted in as text, one athlete a line.
    ///
    /// Without a header: "12 李明", "李明 12" or "李明", and any decimal numbers
    /// after the name are MAS, MSS and VIFT in that order — "李明 4.44 9.0 5.62".
    /// A first line that names the columns sets the order instead, so a sheet
    /// copied straight from Excel works: "Name MSS MAS IFT".
    /// A line that repeats someone already on the roster — same name and number —
    /// is passed over, and so is a second copy inside the text.
    static func parse(_ text: String, existing: [Athlete]) -> (athletes: [Athlete], skipped: Int) {
        var seen = Set(existing.map(\.key))
        var athletes: [Athlete] = []
        var skipped = 0
        let lines = text.components(separatedBy: .newlines).map(trimmed).filter { !$0.isEmpty }
        let columns = lines.first.map(Self.columns) ?? nil
        for line in lines.dropFirst(columns == nil ? 0 : 1) {
            let athlete = columns.map { parse(line, columns: $0) } ?? parse(line)
            guard !seen.contains(athlete.key) else {
                skipped += 1
                continue
            }
            seen.insert(athlete.key)
            athletes.append(athlete)
        }
        return (athletes, skipped)
    }

    private enum Column { case name, number, mas, mss, vift, ignored }

    /// The columns a header line names; nil when the line is an athlete.
    private static func columns(_ line: String) -> [Column]? {
        let roles = words(line).map(columnRole)
        // Only a line that names a speed is a header; a name on its own is an athlete.
        guard roles.contains(where: { $0 == .mas || $0 == .mss || $0 == .vift }), roles.contains(.name) else { return nil }
        return roles
    }

    private static func columnRole(_ token: String) -> Column {
        switch token.uppercased() {
        case "姓名", "名字", "运动员", "NAME", "PLAYER", "ATHLETE": return .name
        case "号码", "号", "NUMBER", "NO", "NO.", "#": return .number
        case "MAS": return .mas
        case "MSS": return .mss
        case "VIFT", "IFT": return .vift
        default: return .ignored
        }
    }

    private static func parse(_ line: String, columns: [Column]) -> Athlete {
        let tokens = words(line)
        // A name of two words leaves more tokens than columns; the speeds line up from the end.
        let offset = max(0, tokens.count - columns.count)
        var athlete = Athlete(name: "")
        var claimed: Set<Int> = []
        var names: [String] = []
        for (index, role) in columns.enumerated() {
            let position = index + offset
            guard position < tokens.count else { continue }
            let token = tokens[position]
            claimed.insert(position)
            switch role {
            case .name:
                names.append(token)
            case .number:
                athlete.number = jerseyNumber(in: token) ?? token
            case .mas:
                athlete.mas = speed(in: token)
            case .mss:
                athlete.mss = speed(in: token)
            case .vift:
                athlete.vift = speed(in: token)
            case .ignored:
                break
            }
        }
        let extra = tokens.indices.filter { $0 < offset && !claimed.contains($0) }.map { tokens[$0] }
        athlete.name = (extra + names).joined(separator: " ")
        return athlete
    }

    private static func parse(_ line: String) -> Athlete {
        var tokens = words(line)
        var athlete = Athlete(name: "")
        var speeds: [Double] = []
        var index = 0
        while index < tokens.count {
            if let speed = speed(in: tokens[index]) {
                speeds.append(speed)
                tokens.remove(at: index)
            } else if athlete.number.isEmpty, tokens.count >= 2, let jersey = jerseyNumber(in: tokens[index]) {
                athlete.number = jersey
                tokens.remove(at: index)
            } else {
                index += 1
            }
        }
        athlete.name = tokens.joined(separator: " ")
        let slots: [WritableKeyPath<Athlete, Double?>] = [\.mas, \.mss, \.vift]
        for (speed, slot) in zip(speeds, slots) { athlete[keyPath: slot] = speed }
        return athlete
    }

    private static func words(_ line: String) -> [String] {
        line.split(whereSeparator: { " \t,，、".contains($0) }).map(String.init)
    }

    /// A speed is written with a decimal point, which is what tells "9.0" m/s from jersey 9.
    private static func speed(in token: String) -> Double? {
        guard token.contains("."), let value = Double(token), value > 0, value < 20 else { return nil }
        return value
    }

    /// "12", "#12" and "12号" all read as the number 12.
    private static func jerseyNumber(in token: String) -> String? {
        let digits = token.trimmingCharacters(in: CharacterSet(charactersIn: "#№号."))
        guard (1...3).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return digits
    }
}

// MARK: - Field test result

/// Protocol seconds from the start signal. Negative values are preparation.
nonisolated struct FieldAudioGap: Codable, Equatable, Sendable {
    let start: Double
    let end: Double
    let cues: Int
}

/// One athlete's score in one sitting of a test.
nonisolated struct FieldTestResult: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var kind: FieldTestKind
    var athleteID: UUID
    /// When the sitting started. Everyone tested together shares it, which is
    /// what gathers them onto one record sheet.
    var date: Date
    /// Copied at the moment the coach tapped, so a later correction to a
    /// protocol table cannot rewrite a score that was already reported.
    var score: FieldTestScore
    /// Optional so old records and clients can continue reading the same data.
    var audioGaps: [FieldAudioGap]?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        kind: FieldTestKind,
        athleteID: UUID,
        date: Date,
        score: FieldTestScore,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.athleteID = athleteID
        self.date = date
        self.score = score
        self.createdAt = createdAt
    }
}

/// Speeds a test result implies for prescribing HIIT.
nonisolated enum FieldTestMarker {
    /// Keep the last shuttle's target separate from the interpolated IR1 result.
    /// Kuipers as applied by Dupont (2010) and Akdoğan (2023), equation 1.
    struct IR1Speed {
        let lastShuttleKmh: Double
        let estimatedMASKmh: Double?

        init?(_ result: FieldTestResult) {
            guard result.kind == .yoyoIR1 else { return nil }
            let test = FieldTestProtocol.of(.yoyoIR1)
            let score = result.score
            guard (1...test.segments.count).contains(score.completedSegments) else { return nil }
            let last = test.segments[score.completedSegments - 1]
            guard score.distance == last.cumulativeDistance,
                  score.levelShuttle == "\(last.stage.label).\(last.shuttleIndex)" else { return nil }
            lastShuttleKmh = last.stage.speedKmh
            // The irregular opening levels through 440 m have no eight-shuttle denominator.
            guard last.stage.shuttles == 8, last.stageIndex > 0 else {
                estimatedMASKmh = nil
                return
            }
            let previous = test.stages[last.stageIndex - 1].speedKmh
            let fraction = Double(last.shuttleIndex) / Double(last.stage.shuttles)
            estimatedMASKmh = previous + (lastShuttleKmh - previous) * fraction
        }
    }

    /// Maximal aerobic speed in m/s, where the test supports one.
    ///
    ///   SRBT    the last stage passed is the MAS — the turn allowance is what
    ///           the HIIT Manual wants it for (p. 23).
    ///   30-15   assume MAS = IFT / 1.2 (HIIT Manual, original p. 29: "not
    ///           perfect, but good enough").
    ///   IR1     field estimate from the completed fraction of the final level.
    /// An estimate stays on the result. It never replaces a measured roster speed.
    static func masMps(for result: FieldTestResult) -> Double? {
        if result.kind == .yoyoIR1 {
            return IR1Speed(result)?.estimatedMASKmh.map { $0 / 3.6 }
        }
        guard let speedKmh = result.score.finalSpeedKmh else { return nil }
        switch result.kind.family {
        case .shuttleBeep: return speedKmh / 3.6
        case .intermittentFitness: return speedKmh / 3.6 / 1.2
        case .yoyo: return nil
        }
    }

    /// Only undo the value written by this test. A later edit, the other
    /// marker and a speed cleared by the coach must all survive deletion.
    static func removing(_ removed: [FieldTestResult], keeping remaining: [FieldTestResult],
                         from athletes: [Athlete]) -> [Athlete] {
        let deleted = Dictionary(grouping: removed, by: \.athleteID)
        let kept = Dictionary(grouping: remaining, by: \.athleteID)
        return athletes.map { athlete in
            guard let results = deleted[athlete.id] else { return athlete }
            var updated = athlete
            for result in results {
                guard let marker = result.kind.family.measuredSpeed,
                      let speed = result.score.finalSpeedKmh, speed > 0,
                      updated.testedAt(marker) == result.date,
                      updated.speed(marker) == speed / 3.6 else { continue }
                let previous = kept[athlete.id]?.filter {
                    $0.kind.family.measuredSpeed == marker && ($0.score.finalSpeedKmh ?? 0) > 0
                }.max { ($0.date, $0.createdAt) < ($1.date, $1.createdAt) }
                updated = updated.measuring(marker, previous?.score.finalSpeedKmh.map { $0 / 3.6 },
                                            at: previous?.date ?? result.date)
            }
            return updated
        }
    }

    /// Marks every athlete with what the sittings measured, oldest first so the
    /// newest wins: the beep test's last level is the MAS, the 30-15's is the
    /// VIFT, each stamped with the day it was measured. A Yo-Yo changes nothing
    /// — it is a test of its own, not a speed.
    static func applying(_ results: [FieldTestResult], to athletes: [Athlete]) -> [Athlete] {
        var measured: [UUID: (mas: (speed: Double, date: Date)?, vift: (speed: Double, date: Date)?)] = [:]
        for result in results.sorted(by: { ($0.date, $0.createdAt) < ($1.date, $1.createdAt) }) {
            guard let speedKmh = result.score.finalSpeedKmh, speedKmh > 0 else { continue }
            var marks = measured[result.athleteID] ?? (nil, nil)
            switch result.kind.family {
            case .shuttleBeep:
                marks.mas = (speedKmh / 3.6, result.date)
            case .intermittentFitness:
                marks.vift = (speedKmh / 3.6, result.date)
            case .yoyo:
                continue
            }
            measured[result.athleteID] = marks
        }
        return athletes.map { athlete in
            guard let marks = measured[athlete.id] else { return athlete }
            var updated = athlete
            // A result older than what the roster already holds buries nothing.
            if let mas = marks.mas, mas.date >= athlete.masTestedAt ?? .distantPast { updated = updated.measuring(.mas, mas.speed, at: mas.date) }
            if let vift = marks.vift, vift.date >= athlete.viftTestedAt ?? .distantPast { updated = updated.measuring(.vift, vift.speed, at: vift.date) }
            return updated
        }
    }
}

extension FieldTestFamily {
    nonisolated var measuredSpeed: HITMarker? {
        switch self {
        case .shuttleBeep: .mas
        case .intermittentFitness: .vift
        case .yoyo: nil
        }
    }
}

// MARK: - Field test setup

/// Resolve speech independently from the interface, retaining the old automatic default.
nonisolated enum FieldVoiceLanguage: String, CaseIterable, Codable, Sendable {
    case app, mandarin, english

    func resolved(appLanguage: String) -> String {
        switch self {
        case .app: return appLanguage.hasPrefix("zh") ? "zh" : "en"
        case .mandarin: return "zh"
        case .english: return "en"
        }
    }
}

nonisolated struct FieldTestSettings: Codable, Equatable, Sendable {
    var lastKind: FieldTestKind
    var voiceEnabled: Bool
    var voiceLanguage: FieldVoiceLanguage = .app
    /// Missed lines that end an athlete, by family. The HIIT Manual sets three
    /// warnings for the beep test and says the coach may do otherwise — so the
    /// rule is the coach's, kept per family. Anything not in here is the default.
    var missesBeforeOut: [String: Int]

    /// Below one there is no test; above five nobody waits that long.
    static let missesRange = 1...5

    static func clampMisses(_ count: Int) -> Int { min(max(count, missesRange.lowerBound), missesRange.upperBound) }

    /// Yo-Yo: two infractions in all (theyoyotest.com). Beep tests: three in a row.
    static func defaultMissesBeforeOut(_ family: FieldTestFamily) -> Int {
        family == .yoyo ? 2 : 3
    }

    func missesBeforeOut(for family: FieldTestFamily) -> Int {
        missesBeforeOut[family.rawValue].map(Self.clampMisses) ?? Self.defaultMissesBeforeOut(family)
    }

    init(lastKind: FieldTestKind = .yoyoIR1, voiceEnabled: Bool = true, missesBeforeOut: [String: Int] = [:]) {
        self.lastKind = lastKind
        self.voiceEnabled = voiceEnabled
        self.missesBeforeOut = missesBeforeOut
    }

    private enum CodingKeys: String, CodingKey {
        case lastKind
        case voiceEnabled, voiceLanguage
        case missesBeforeOut
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastKind = try c.decodeIfPresent(FieldTestKind.self, forKey: .lastKind) ?? .yoyoIR1
        voiceEnabled = try c.decodeIfPresent(Bool.self, forKey: .voiceEnabled) ?? true
        voiceLanguage = try c.decodeIfPresent(FieldVoiceLanguage.self, forKey: .voiceLanguage) ?? .app
        // Settings saved before the rule could be changed simply have no entry.
        missesBeforeOut = try c.decodeIfPresent([String: Int].self, forKey: .missesBeforeOut) ?? [:]
    }
}
