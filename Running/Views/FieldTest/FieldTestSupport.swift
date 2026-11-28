import Combine
import SwiftUI
import UIKit

// MARK: - Names

extension FieldTestFamily {
    var labelKey: String { "field_test_family_" + rawValue }
}

extension FieldTestKind {
    /// The short name used on a chip: "恢复 1 级", "28 m 篮球场".
    var shortNameKey: String { "field_test_short_" + rawValue }

    /// The variant's family-specific description, with its court and rest filled in.
    @MainActor
    var detail: String {
        switch family {
        case .yoyo:
            let rest = Int(FieldTestProtocol.of(self).segments.first?.rest ?? 0)
            return "field_test_detail_yoyo".localized(with: rest)
        case .intermittentFitness:
            let court = self == .ift28m ? 28 : 40
            return "field_test_detail_ift".localized(with: court, court / 2)
        case .shuttleBeep:
            let length = FieldTestProtocol.of(self).segments.first?.distance ?? 20
            return "field_test_detail_srbt".localized(with: FieldTestLook.speed(length))
        }
    }
}

// MARK: - Figures

nonisolated enum FieldTestLook {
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

    /// "+80", "−40" with a true minus sign.
    static func signed(_ value: Double) -> String {
        (value > 0 ? "+" : value < 0 ? "−" : "") + decimal(abs(value), places: value.rounded() == value ? 0 : 1)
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

    func configure(kind: FieldTestKind, athletes: [Athlete]) {
        self.kind = kind
        self.athletes = athletes
        board = FieldTestFinishBoard(test: .of(kind), athleteIDs: athletes.map(\.id))
        startedAt = Date()
    }

    /// The athlete was not on the line for a beep.
    func miss(_ athleteID: UUID, at time: TimeInterval) -> Bool {
        guard !isStopped else { return false }
        return !board.miss(athleteID, at: time).isIgnored
    }

    /// They give up, or the coach takes them off. False while nothing is done yet.
    @discardableResult
    func withdraw(_ athleteID: UUID, at time: TimeInterval) -> Bool {
        guard !isStopped else { return false }
        return board.withdraw(athleteID, at: time) != nil
    }

    @discardableResult
    func undo() -> UUID? {
        guard !isStopped else { return nil }
        return board.undo()
    }

    /// Scores everyone still going with what they have done and closes the sitting.
    func finish(at time: TimeInterval) {
        guard !isStopped else { return }
        board.finishAll(at: time)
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
        var lines = [
            [
                "export_col_date", "export_col_time", "export_col_test", "export_col_name", "export_col_number",
                "export_col_result", "export_col_distance", "export_col_speed", "export_col_vo2max", "export_col_mas"
            ].map { csvField($0.localized) }.joined(separator: ",")
        ]
        for result in results.sorted(by: { $0.date < $1.date }) {
            let athlete = athletes[result.athleteID]
            let row = [
                dayFormatter.string(from: result.date),
                time.format(result.date),
                result.kind.nameKey.localized,
                athlete?.name ?? "",
                athlete?.number ?? "",
                FieldTestLook.headline(result.score),
                // No thousands separator: a spreadsheet has to read it as a number.
                String(Int(result.score.distance.rounded())),
                result.score.finalSpeedKmh.map { FieldTestLook.speed($0) } ?? "",
                result.score.vo2maxEstimate.map { FieldTestLook.decimal($0, places: 1) } ?? "",
                FieldTestMarker.masMps(for: result).map { FieldTestLook.decimal($0) } ?? ""
            ]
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
