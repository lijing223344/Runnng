import SwiftUI

// MARK: - Record sheet, on screen

/// The record sheet as shown on the phone: speed level by shuttle for the
/// Yo-Yo, athlete by speed for the others — the shape of the paper sheets.
struct FieldTestSheetGrid: View {
    let kind: FieldTestKind
    /// Best first.
    let results: [FieldTestResult]
    let athletes: [UUID: Athlete]

    private var test: FieldTestProtocol { .of(kind) }

    var body: some View {
        Group {
            switch kind.family {
            case .yoyo: yoyoGrid
            case .intermittentFitness, .shuttleBeep: speedGrid
            }
        }
        .padding(.vertical, DS.Space.xs)
    }

    // MARK: Yo-Yo

    private struct YoYoHit {
        var stage: Int
        var shuttle: Int
    }

    /// Where each result lands: "15.4" is the fourth shuttle of the level printed "15".
    private var yoyoHits: [YoYoHit] {
        results.compactMap { result in
            guard let label = result.score.levelShuttle,
                  let dot = label.lastIndex(of: "."),
                  let shuttle = Int(label[label.index(after: dot)...]),
                  let stage = test.stages.firstIndex(where: { $0.label == String(label[..<dot]) }) else { return nil }
            return YoYoHit(stage: stage, shuttle: shuttle)
        }
    }

    private var yoyoGrid: some View {
        let hits = yoyoHits
        let first = max(0, (hits.map(\.stage).min() ?? 0) - 1)
        let last = min(test.stages.count - 1, (hits.map(\.stage).max() ?? test.stages.count - 1) + 1)
        let rows = Array(first...max(first, last))
        let columns = Array(1...((rows.map { test.stages[$0].shuttles }.max() ?? 1)))
        return ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .trailing, horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    Color.clear.frame(width: 62, height: 20, alignment: .leading)
                    ForEach(columns, id: \.self) { column in
                        Text("\(column)")
                            .font(DS.Typo.meta)
                            .foregroundStyle(DS.Colors.textTertiary)
                            .frame(width: 36, height: 20)
                    }
                }
                ForEach(rows, id: \.self) { row in
                    GridRow {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(test.stages[row].label)
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundStyle(DS.Colors.textPrimary)
                            Text(FieldTestLook.speed(test.stages[row].speedKmh))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(DS.Colors.textTertiary)
                        }
                        .frame(width: 62, alignment: .leading)
                        ForEach(columns, id: \.self) { column in
                            let count = column <= test.stages[row].shuttles
                                ? hits.filter { $0.stage == row && $0.shuttle == column }.count : -1
                            Text(count > 0 ? "\(count)" : "")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(count > 0 ? FieldTestLook.ink : DS.Colors.textTertiary)
                                .frame(width: 36, height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                        .fill(count > 0 ? DS.Colors.cardHover : count == 0 ? DS.Colors.card : Color.clear)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                        .stroke(count > 0 ? FieldTestLook.accent.opacity(0.45) : DS.Colors.borderLight, lineWidth: 1)
                                )
                        }
                    }
                }
            }
        }
    }

    // MARK: Speed tests

    private var speedGrid: some View {
        let speeds = results.compactMap { $0.score.finalSpeedKmh }
        let low = ((speeds.min() ?? 10) * 2).rounded(.down) / 2 - 0.5
        let high = ((speeds.max() ?? 10) * 2).rounded(.up) / 2 + 0.5
        let columns = stride(from: low, through: high + 0.001, by: 0.5).map { ($0 * 10).rounded() / 10 }
        return HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                Text("field_test_col_name".localized)
                    .font(DS.Typo.meta).foregroundStyle(DS.Colors.textTertiary)
                    .frame(width: 88, height: 20, alignment: .leading)
                ForEach(results) { result in
                    Text(athletes[result.athleteID]?.name ?? "—")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(width: 88, height: 28, alignment: .leading)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        ForEach(columns, id: \.self) { speed in
                            Text(FieldTestLook.speed(speed))
                                .font(DS.Typo.meta).foregroundStyle(DS.Colors.textTertiary)
                                .frame(width: 40, height: 20)
                        }
                    }
                    ForEach(results) { result in
                        HStack(spacing: 4) {
                            ForEach(columns, id: \.self) { speed in
                                let isHit = result.score.finalSpeedKmh == speed
                                Text(isHit ? FieldTestLook.speed(speed) : "")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(isHit ? FieldTestLook.ink : DS.Colors.textTertiary)
                                    .frame(width: 40, height: 28)
                                    .background(
                                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                            .fill(isHit ? DS.Colors.cardHover : DS.Colors.card)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                            .stroke(isHit ? FieldTestLook.accent.opacity(0.45) : DS.Colors.borderLight, lineWidth: 1)
                                    )
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Record sheet, for paper

/// One A4 page in light print colours: a title block, one row per athlete and
/// blank lines to write on when there are no results yet.
struct FieldTestPrintSheet: View {
    let kind: FieldTestKind
    let date: Date
    let results: [FieldTestResult]
    let athletes: [UUID: Athlete]

    private static let ink = Color(white: 0.08)
    private static let faint = Color(white: 0.48)
    private static let rule = Color(white: 0.72)
    private static let lineWidth: CGFloat = 0.6
    /// Enough lines for a squad when the sheet is printed blank.
    private static let blankLines = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ruleLine
            table
            Spacer(minLength: 0)
            footer
        }
        .padding(40)
        .frame(width: 595, height: 842, alignment: .topLeading)
        .background(Color.white)
    }

    private var rows: [FieldTestResult?] {
        results.isEmpty ? Array(repeating: nil, count: Self.blankLines) : results.map { $0 }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(kind.nameKey.localized)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Self.ink)
            HStack(spacing: 18) {
                Text("export_col_date".localized + "  " + FieldTestLook.day(date))
                Text("print_sheet_place".localized + "  ________________")
                Text("print_sheet_recorder".localized + "  ________________")
            }
            .font(.system(size: 10))
            .foregroundStyle(Self.faint)
        }
        .padding(.bottom, 14)
    }

    private var ruleLine: some View {
        Rectangle().fill(Self.ink).frame(height: 1.2)
    }

    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                    Text(column.title)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Self.faint)
                        .modifier(PrintColumnWidth(width: column.width))
                        .padding(.vertical, 6)
                }
            }
            Rectangle().fill(Self.rule).frame(height: Self.lineWidth).gridCellUnsizedAxes(.horizontal)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                        Text(column.text(row, athletes))
                            .font(.system(size: 10.5))
                            .foregroundStyle(Self.ink)
                            .lineLimit(1)
                            .modifier(PrintColumnWidth(width: column.width))
                            .padding(.vertical, 7)
                    }
                }
                Rectangle().fill(Self.rule).frame(height: Self.lineWidth).gridCellUnsizedAxes(.horizontal)
            }
        }
    }

    private var columns: [PrintColumn] {
        let name = PrintColumn(title: "field_test_col_name".localized, width: kind == .yoyoIR1 ? 92 : 132) { row, athletes in
            row.flatMap { athletes[$0.athleteID]?.name } ?? ""
        }
        let number = PrintColumn(title: "field_test_col_number_short".localized, width: 46) { row, athletes in
            row.flatMap { athletes[$0.athleteID]?.number } ?? ""
        }
        let result = PrintColumn(title: "export_col_result".localized, width: kind == .yoyoIR1 ? 64 : 76) { row, _ in
            row.map { FieldTestLook.headline($0.score) } ?? ""
        }
        let distance = PrintColumn(title: "field_test_col_distance".localized + " (m)", width: kind == .yoyoIR1 ? 68 : 80) { row, _ in
            row.map { FieldTestLook.distance($0.score.distance) } ?? ""
        }
        let speed = PrintColumn(title: "field_test_col_speed".localized + " (km/h)", width: 92) { row, _ in
            row.flatMap { $0.score.finalSpeedKmh.map(FieldTestLook.speed) } ?? ""
        }
        let vo2 = PrintColumn(title: "field_test_col_vo2max".localized, width: 72) { row, _ in
            row.flatMap { $0.score.vo2maxEstimate.map { FieldTestLook.decimal($0, places: 1) } } ?? ""
        }
        let masTitle = kind.family == .shuttleBeep ? "field_test_col_mas_plain" : "field_test_col_mas"
        let mas = PrintColumn(title: masTitle.localized + " (m/s)", width: 94) { row, _ in
            row.flatMap { FieldTestMarker.masMps(for: $0).map { FieldTestLook.decimal($0) } } ?? ""
        }
        let note = PrintColumn(title: "print_sheet_note_col".localized, width: nil) { _, _ in "" }
        switch kind.family {
        case .yoyo where kind == .yoyoIR1:
            let estimate = PrintColumn(title: masTitle.localized + " (km/h · m/s)", width: 120) { row, _ in
                guard let row, let kmh = FieldTestMarker.IR1Speed(row)?.estimatedMASKmh else { return "" }
                return FieldTestLook.decimal(kmh) + " · " + FieldTestLook.decimal(kmh / 3.6)
            }
            return [name, number, result, distance, vo2, estimate]
        case .yoyo where kind == .yoyoIR2: return [name, number, result, distance, vo2, note]
        case .yoyo: return [name, number, result, distance, note]
        case .intermittentFitness, .shuttleBeep: return [name, number, result, speed, mas, note]
        }
    }

    private var footNote: String {
        switch kind.family {
        case .yoyo where kind == .yoyoIR1: return "print_sheet_note_yoyo".localized + "\n" + "field_test_ir1_estimate".localized
        case .yoyo: return (kind == .yoyoIR2 ? "print_sheet_note_yoyo" : "print_sheet_note_ie").localized
        case .intermittentFitness: return "print_sheet_note_ift".localized
        case .shuttleBeep: return "print_sheet_note_srbt".localized(with: FieldTestLook.speed(kind.beepTest.turnAllowance))
        }
    }

    private var footer: some View {
        HStack {
            Text(footNote)
            Spacer()
            Text("PaceCoach")
        }
        .font(.system(size: 8.5))
        .foregroundStyle(Self.faint)
        .padding(.top, 12)
    }

    private struct PrintColumn {
        var title: String
        var width: CGFloat?
        var text: (FieldTestResult?, [UUID: Athlete]) -> String
    }

    /// A fixed width, or the rest of the row for the last column.
    private struct PrintColumnWidth: ViewModifier {
        var width: CGFloat?

        func body(content: Content) -> some View {
            if let width {
                content.frame(width: width, alignment: .leading)
            } else {
                content.frame(maxWidth: .infinity, alignment: .leading).gridCellUnsizedAxes(.horizontal)
            }
        }
    }
}

