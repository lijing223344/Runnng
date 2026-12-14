import Combine
import SwiftUI
import UIKit

// MARK: - Names

extension FieldTestFamily {
    var labelKey: String { "field_test_family_" + rawValue }
    /// The live screen's line on what ends an athlete and what is then recorded;
    /// takes the number of missed lines that ends them.
    var ruleKey: String { "field_test_live_rule_" + rawValue }
    /// The warning on a tile, as the number counted over the number that ends them.
    var warningKey: String { "field_test_live_warn_" + rawValue }
    /// What saving this test's results writes into the roster, and what it leaves alone.
    var linkNoteKey: String { "field_test_link_note_" + rawValue }
    /// The rule as the setup screen states it with the coach's number; takes the count.
    var outCountKey: String { "field_test_out_count_" + rawValue }
}

extension FieldTestKind {
    /// The short name used on a chip: "恢复 1 级", "28 m 篮球场".
    var shortNameKey: String { "field_test_short_" + rawValue }

    /// The variant's family-specific description, with its court, rest, starting
    /// speed and the number of missed lines that ends an athlete filled in.
    @MainActor
    func detail(beforeOut misses: Int) -> String {
        switch family {
        case .yoyo:
            let rest = Int(FieldTestProtocol.of(self).segments.first?.rest ?? 0)
            return "field_test_detail_yoyo".localized(with: rest, misses)
        case .intermittentFitness:
            let direction = (self == .ift28m10 ? "field_test_ift_start_b" : "field_test_ift_start_a").localized
            return direction + " · " + "field_test_detail_ift".localized(with: misses)
        case .shuttleBeep:
            let length = FieldTestProtocol.of(self).segments.first?.distance ?? 20
            if beepTest.turnAllowance == 0 {
                return "field_test_detail_srbt_plain".localized(with: FieldTestLook.speed(length), misses)
            }
            return "field_test_detail_srbt".localized(with: FieldTestLook.speed(length), FieldTestLook.speed(beepTest.turnAllowance), misses)
        }
    }

    /// The speeds a test runs through, as the coach reads them off a plan: the
    /// first few steps, the last speed, how many stages, and how long the lot takes.
    @MainActor
    func speedLine() -> String {
        let test = FieldTestProtocol.of(self)
        let speeds = test.stages.reduce(into: [Double]()) { list, stage in
            if list.last != stage.speedKmh { list.append(stage.speedKmh) }
        }
        let shown = speeds.count > 6 ? Array(speeds.prefix(4)) + [speeds[speeds.count - 1]] : speeds
        let text = shown.enumerated().map { index, speed in
            (index == 4 ? "… " : "") + FieldTestLook.speed(speed)
        }.joined(separator: " · ") + " km/h"
        return "field_test_speeds".localized(with: text)
            + "\n" + "field_test_speeds_stages".localized(with: speeds.count)
            + " · " + "field_test_speeds_length".localized(with: FieldTestLook.clock(test.endTime + test.leadIn))
    }
}

// MARK: - Figures

nonisolated enum FieldTestLook {
    @MainActor static func testBanner(_ test: String, count: Int) -> String {
        let key = count == 1 ? "hit_from_test_banner_one" : "hit_from_test_banner"
        return String(format: key.localized, test, count)
    }

    /// "13.5", and "13" for a whole number.
    static func speed(_ kmh: Double) -> String {
        FieldTestSpeechText.speedText(kmh)
    }

    static func distance(_ metres: Double) -> String {
        Int(metres.rounded()).formatted()
    }

    static func decimal(_ value: Double, places: Int = 2) -> String {
        String(format: "%.\(places)f", value)
    }

    /// One decimal whatever the size, so the ring never changes width.
    static func seconds(_ time: TimeInterval) -> String {
        String(format: "%.1f", max(0, time))
    }

    /// "28:45" for a length of time.
    static func clock(_ time: TimeInterval) -> String {
        let total = max(0, Int(time.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// "+80", "−40" with a true minus sign.
    static func signed(_ value: Double) -> String {
        (value > 0 ? "+" : value < 0 ? "−" : "") + decimal(abs(value), places: value.rounded() == value ? 0 : 1)
    }

    static func ir1MAS(_ kmh: Double) -> String {
        decimal(kmh) + " km/h · " + decimal(kmh / 3.6) + " m/s"
    }

    /// The figure a result is read by, without a unit.
    static func headline(_ score: FieldTestScore) -> String {
        if let level = score.levelShuttle { return level }
        return score.finalSpeedKmh.map(speed) ?? "—"
    }
}

extension FieldTestLook {
    @MainActor static let accent = DS.Colors.fieldTest
    @MainActor static let ink = DS.Colors.fieldTestInk
    @MainActor static let athleteAccent = DS.Colors.athlete
    @MainActor static let athleteInk = DS.Colors.athleteInk

    /// Dates follow the interface language, not the device region.
    @MainActor
    static func day(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(LocalizationManager.shared.locale))
    }

    @MainActor
    static func dayAndTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(LocalizationManager.shared.locale))
    }

    /// How old a figure is, in a word where it can be — "today", "yesterday",
    /// "3 days ago" — and past a month, the day itself. Empty for no date.
    @MainActor
    static func age(_ date: Date?) -> String {
        guard let date else { return "" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "age_today".localized }
        if calendar.isDateInYesterday(date) { return "age_yesterday".localized }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
        if days > 0, days < 30 { return "age_days".localized(with: days) }
        return date.formatted(Date.FormatStyle(date: .numeric, time: .omitted).locale(LocalizationManager.shared.locale))
    }

    /// "MAS 4.44 · 3 days ago", or just the speed when its day is not known. A MAS
    /// assumed from the 30-15 is shown as the estimate it is, as old as that 30-15.
    @MainActor
    static func measured(_ marker: HITMarker, of athlete: Athlete) -> String {
        let markers = athlete.markers
        let figure: (speed: Double?, date: Date?, estimated: Bool) = switch marker {
        case .mas: (markers.effectiveMAS, athlete.masTestedAt ?? athlete.viftTestedAt, markers.masIsEstimated)
        case .mss: (athlete.mss, athlete.mssTestedAt, false)
        case .vift: (athlete.vift, athlete.viftTestedAt, false)
        }
        guard let speed = figure.speed else { return "hit_missing_short".localized(with: marker.title) }
        let age = age(figure.date)
        return marker.title + (figure.estimated ? "≈" : " ") + decimal(speed) + (age.isEmpty ? "" : " · " + age)
    }
}

// MARK: - Session state

/// The live screen's memory: who is out, what was tapped last, when the sitting began.
@MainActor
final class FieldTestSessionModel: ObservableObject {
    @Published private(set) var board = FieldTestFinishBoard(test: .of(.yoyoIR1), athleteIDs: [])
    /// When the first start cue was given; every result of the sitting carries it.
    @Published private(set) var startedAt = Date()
    @Published var toast: String?
    @Published private(set) var isStopped = false

    var athletes: [Athlete] = []
    var kind: FieldTestKind = .yoyoIR1
    private var toastTask: Task<Void, Never>?
    /// Wall-clock time of the last tap that counted, per athlete.
    private var lastTaps: [UUID: Date] = [:]
    /// A tap this soon after the last one on the same tile is a thumb that bounced,
    /// not the coach saying the athlete has had enough.
    private static let bounceWindow: TimeInterval = 0.8

    func configure(kind: FieldTestKind, athletes: [Athlete], beforeOut missesBeforeOut: Int? = nil) {
        configure(protocol: .of(kind), athletes: athletes, beforeOut: missesBeforeOut)
    }

    /// The protocol as it is being played, so a 30-15 started at 10 km/h is scored
    /// on the stages it actually runs.
    func configure(protocol test: FieldTestProtocol, athletes: [Athlete], beforeOut missesBeforeOut: Int? = nil) {
        kind = test.kind
        self.athletes = Athlete.inTileOrder(athletes)
        board = FieldTestFinishBoard(test: test, athleteIDs: self.athletes.map(\.id), beforeOut: missesBeforeOut)
        startedAt = Date()
    }

    /// The athlete was not on the line for a beep; tapped again for the same line, they are done.
    /// `now` is when the thumb came down, to tell a second tap from a bounce.
    func miss(_ athleteID: UUID, at time: TimeInterval, now: Date = Date()) -> FieldTestFinishBoard.Outcome {
        guard !isStopped else { return .ignored }
        if let last = lastTaps[athleteID], now.timeIntervalSince(last) < Self.bounceWindow { return .ignored }
        let outcome = board.miss(athleteID, at: time)
        if outcome.isIgnored, board.misses(of: athleteID) != nil {
            // Tapped again to be done, but no run is clean yet to score.
            showToast("field_test_live_first_shuttle".localized)
        }
        if !outcome.isIgnored { lastTaps[athleteID] = now }
        return outcome
    }

    /// They give up, or the coach takes them off. Nil while nothing is done yet.
    @discardableResult
    func withdrawFinish(_ athleteID: UUID, at time: TimeInterval) -> FieldTestFinishBoard.Finish? {
        guard !isStopped else { return nil }
        return board.withdraw(athleteID, at: time)
    }

    /// They give up, or the coach takes them off. False while nothing is done yet.
    @discardableResult
    func withdraw(_ athleteID: UUID, at time: TimeInterval) -> Bool {
        withdrawFinish(athleteID, at: time) != nil
    }

    @discardableResult
    func undo() -> UUID? {
        guard !isStopped else { return nil }
        guard let id = board.undo() else { return nil }
        lastTaps[id] = nil
        toastTask?.cancel()
        toast = nil
        return id
    }

    /// Only a natural finish or an explicit "score the rest" may award more results.
    func finish(at time: TimeInterval, scoreRemaining: Bool = true) {
        guard !isStopped else { return }
        if scoreRemaining { board.finishAll(at: time) }
        isStopped = true
    }

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled { self.toast = nil }
        }
    }
}

private extension FieldTestFinishBoard.Outcome {
    var isIgnored: Bool {
        if case .ignored = self { return true }
        return false
    }
}

// MARK: - Toast

/// A short message at the top of a screen; it never takes a tap.
struct FieldTestToast: View {
    var message: String?

    var body: some View {
        Group {
            if let message {
                Text(message)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .padding(.horizontal, DS.Space.lg)
                    .padding(.vertical, DS.Space.sm + 2)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .fill(DS.Colors.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .stroke(DS.Colors.border, lineWidth: 1)
                    )
                    .padding(.top, DS.Space.sm)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(DS.Motion.enter, value: message)
    }
}

// MARK: - Export

enum FieldTestExport {
    struct File: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    /// A day the way file names and spreadsheets want it — 2026-11-28 — in the
    /// local time zone, never shifted by a UTC offset.
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func fileName(kind: FieldTestKind, date: Date, ext: String) -> String {
        "PaceCoach \(kind.rawValue) \(dayFormatter.string(from: date)).\(ext)"
    }

    static func write(_ data: Data, named fileName: String) -> File? {
        let url = FileManager.default.temporaryDirectory.appending(component: fileName)
        do {
            try data.write(to: url, options: .atomic)
            return File(url: url)
        } catch {
            return nil
        }
    }

    /// One A4 page: the filled record sheet, or the same grid blank to print and fill by hand.
    @MainActor
    static func pdf(kind: FieldTestKind, date: Date, results: [FieldTestResult], athletes: [UUID: Athlete]) -> Data? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = ImageRenderer(content: FieldTestPrintSheet(kind: kind, date: date, results: results, athletes: athletes))
        renderer.proposedSize = ProposedViewSize(width: page.width, height: page.height)
        // Twice the page resolution keeps the small type legible in print.
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextCreator as String: "PaceCoach"]
        return UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { context in
            context.beginPage()
            UIImage(cgImage: image).draw(in: page)
        }
    }

    /// UTF-8 with a byte-order mark so Excel opens Chinese names; one row per result, oldest first.
    static func csv(results: [FieldTestResult], athletes: [UUID: Athlete]) -> String {
        let time = Date.FormatStyle(time: .shortened).locale(LocalizationManager.shared.locale)
        let includesIR1 = results.contains { $0.kind == .yoyoIR1 }
        var headers = [
            "export_col_date", "export_col_time", "export_col_test", "export_col_name", "export_col_number",
            "export_col_result", "export_col_distance", "export_col_speed", "export_col_vo2max", "export_col_mas", "export_col_mas_source"
        ]
        if includesIR1 { headers.append("export_col_mas_kmh") }
        var lines = [headers.map { csvField($0.localized) }.joined(separator: ",")]
        for result in results.sorted(by: { $0.date < $1.date }) {
            let athlete = athletes[result.athleteID]
            let mas = FieldTestMarker.masMps(for: result)
            let masType = result.kind.family == .shuttleBeep ? "export_mas_test" : "export_mas_estimate"
            let ir1 = FieldTestMarker.IR1Speed(result)
            var row = [
                dayFormatter.string(from: result.date),
                time.format(result.date),
                result.kind.nameKey.localized,
                athlete?.name ?? "",
                athlete?.number ?? "",
                FieldTestLook.headline(result.score),
                // No thousands separator: a spreadsheet has to read it as a number.
                String(Int(result.score.distance.rounded())),
                (ir1?.lastShuttleKmh ?? result.score.finalSpeedKmh).map { FieldTestLook.speed($0) } ?? "",
                result.score.vo2maxEstimate.map { FieldTestLook.decimal($0, places: 1) } ?? "",
                mas.map { FieldTestLook.decimal($0) } ?? "",
                mas == nil ? "" : (ir1 == nil ? masType : "export_mas_ir1").localized
            ]
            if includesIR1 {
                let kmh = ir1?.estimatedMASKmh ?? mas.map { $0 * 3.6 }
                row.append(kmh.map { FieldTestLook.decimal($0) } ?? "")
            }
            lines.append(row.map(csvField).joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Quotes a field that holds a separator, a quote or a line break.
    nonisolated static func csvField(_ text: String) -> String {
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

// MARK: - Share

/// The system share sheet for one exported file.
struct FieldTestShareSheet: UIViewControllerRepresentable {
    let file: FieldTestExport.File

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
