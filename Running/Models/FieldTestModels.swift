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
    var createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), name: String, number: String = "",
         mas: Double? = nil, mss: Double? = nil, vift: Double? = nil,
         createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id
        self.name = Self.trimmed(name)
        self.number = Self.trimmed(number)
        self.mas = mas
        self.mss = mss
        self.vift = vift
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
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    var markers: HITMarkers { HITMarkers(mas: mas, mss: mss, vift: vift) }

    /// The name as it is stored and shown; a blank name is not an athlete.
    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Two athletes may share a name; the number is what tells them apart.
    var label: String {
        number.isEmpty ? name : "\(number) \(name)"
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
    /// Maximal aerobic speed in m/s, where the test supports one.
    ///
    ///   SRBT    the last stage passed is the MAS — the turn allowance is what
    ///           the HIIT Manual wants it for (p. 23).
    ///   30-15   assume MAS = IFT / 1.2 (HIIT Manual, original p. 29: "not
    ///           perfect, but good enough").
    ///   Yo-Yo   nil. The manual drops Yo-Yo speeds for prescription because
    ///           the error of a regression from distance is too large.
    static func masMps(for result: FieldTestResult) -> Double? {
        guard let speedKmh = result.score.finalSpeedKmh else { return nil }
        switch result.kind.family {
        case .shuttleBeep: return speedKmh / 3.6
        case .intermittentFitness: return speedKmh / 3.6 / 1.2
        case .yoyo: return nil
        }
    }

    /// Marks every athlete with what the sittings measured, oldest first so the
    /// newest wins: the beep test's last level is the MAS, the 30-15's is the
    /// VIFT. A Yo-Yo changes nothing — it is a test of its own, not a speed.
    static func applying(_ results: [FieldTestResult], to athletes: [Athlete]) -> [Athlete] {
        var measured: [UUID: (mas: Double?, vift: Double?)] = [:]
        for result in results.sorted(by: { $0.date < $1.date }) {
            guard let speedKmh = result.score.finalSpeedKmh, speedKmh > 0 else { continue }
            switch result.kind.family {
            case .shuttleBeep:
                measured[result.athleteID] = (speedKmh / 3.6, measured[result.athleteID]?.vift)
            case .intermittentFitness:
                measured[result.athleteID] = (measured[result.athleteID]?.mas, speedKmh / 3.6)
            case .yoyo:
                break
            }
        }
        return athletes.map { athlete in
            guard let marks = measured[athlete.id] else { return athlete }
            var updated = athlete
            if let mas = marks.mas { updated.mas = mas }
            if let vift = marks.vift { updated.vift = vift }
            return updated
        }
    }
}

// MARK: - Field test setup

/// What the setup screen opens with, so a coach who always runs the same test
/// starts in one tap.
nonisolated struct FieldTestSettings: Codable, Equatable, Sendable {
    var lastKind: FieldTestKind
    var voiceEnabled: Bool

    init(lastKind: FieldTestKind = .yoyoIR1, voiceEnabled: Bool = true) {
        self.lastKind = lastKind
        self.voiceEnabled = voiceEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case lastKind
        case voiceEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastKind = try c.decodeIfPresent(FieldTestKind.self, forKey: .lastKind) ?? .yoyoIR1
        voiceEnabled = try c.decodeIfPresent(Bool.self, forKey: .voiceEnabled) ?? true
    }
}
