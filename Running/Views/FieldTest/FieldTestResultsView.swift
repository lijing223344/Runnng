import SwiftUI

// MARK: - Results

/// The list and the record sheet of one sitting of a test.
struct FieldTestResultsBody: View {
    enum ViewMode: Hashable { case list, sheet }

    let kind: FieldTestKind
    let results: [FieldTestResult]
    let athletes: [UUID: Athlete]
    /// Earlier results of the same athletes, for the change column.
    let earlier: [FieldTestResult]
    /// Moves an athlete's result by a number of segments; nil when read-only.
    var onAdjust: ((UUID, Int) -> Void)?

    @State var mode: ViewMode = .list

    private var ranked: [FieldTestResult] {
        FieldTestReport.ranked(results, order: Athlete.inTileOrder(Array(athletes.values)).map(\.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            if let gaps = results.compactMap(\.audioGaps).first, !gaps.isEmpty {
                FieldAudioGapSummary(gaps: gaps)
            }
            // A list or a sheet is a choice once there is something to show.
            if !ranked.isEmpty {
                DSSegmentedPicker(selection: $mode, options: [ViewMode.list, .sheet], accent: FieldTestLook.accent) {
                    ($0 == .list ? "field_test_results_list" : "field_test_results_sheet").localized
                }
                .accessibilityIdentifier("field_test_results_mode")
            }

            if ranked.isEmpty {
                emptyState
            } else if mode == .list {
                resultsList
                if kind == .yoyoIR1 {
                    Text("field_test_ir1_estimate".localized)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                FieldTestSheetGrid(kind: kind, results: ranked, athletes: athletes)
                    .dsCard()
                Text(sheetCaption)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colors.textTertiary)
            }
        }
    }

    // MARK: List

    private var resultsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(summaryLine)
                .font(DS.Typo.cardSubtitle)
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.horizontal, DS.Space.lg)
                .padding(.bottom, DS.Space.md)
                .accessibilityIdentifier("field_test_results_summary")

            Rectangle().fill(DS.Colors.divider).frame(height: 1)
            ForEach(ranked) { result in
                row(result)
                Rectangle().fill(DS.Colors.borderLight).frame(height: 1).padding(.leading, DS.Space.lg)
            }
        }
        .padding(.vertical, DS.Space.md)
        .dsCard(radius: DS.Radius.lg, padding: 0)
    }

    private var summaryLine: String {
        let figures = ranked.compactMap { FieldTestReport.headline(of: $0.score) }
        guard let best = figures.max(), let middle = FieldTestReport.median(of: figures) else { return "" }
        if kind.family == .yoyo {
            let level = ranked.first { FieldTestReport.headline(of: $0.score) == best }?.score.levelShuttle ?? ""
            return "field_test_summary_yoyo".localized(with: FieldTestLook.distance(best), level, FieldTestLook.distance(middle))
        }
        return "field_test_summary_speed".localized(with: FieldTestLook.speed(best), FieldTestLook.speed(middle))
    }

    private func row(_ result: FieldTestResult) -> some View {
        let athlete = athletes[result.athleteID]
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(alignment: .center, spacing: DS.Space.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                        Text(athlete?.name ?? "—")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if let number = athlete?.number, !number.isEmpty {
                            Text("#" + number)
                                .font(DS.Typo.meta)
                                .foregroundStyle(DS.Colors.textTertiary)
                        }
                    }
                    Text(detailLine(result))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(DS.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: DS.Space.sm)
                headline(result)
            }
            if let ir1 = FieldTestMarker.IR1Speed(result) {
                let last = "field_test_ir1_last".localized + " " + FieldTestLook.speed(ir1.lastShuttleKmh) + " km/h"
                let mas = ir1.estimatedMASKmh.map { "field_test_col_mas".localized + " " + FieldTestLook.ir1MAS($0) }
                Text([last, mas].compactMap { $0 }.joined(separator: "    "))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .padding(.vertical, DS.Space.sm + 2)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        // Contained, not ignored: the step buttons stay reachable.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("field_test_result_row_\(athlete?.name ?? "")")
    }

    /// The headline figure, with a way to move it when the result can be corrected.
    private func headline(_ result: FieldTestResult) -> some View {
        let text = Text(FieldTestLook.headline(result.score))
            .font(.system(size: 20, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(FieldTestLook.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        guard let onAdjust else {
            return AnyView(text.frame(minWidth: 52, alignment: .trailing))
        }
        return AnyView(HStack(spacing: 2) {
            stepButton("minus", delta: -1, for: result, action: onAdjust)
            text.frame(minWidth: 48, alignment: .trailing)
            stepButton("plus", delta: 1, for: result, action: onAdjust)
        })
    }

    private func stepButton(_ symbol: String, delta: Int, for result: FieldTestResult,
                            action: @escaping (UUID, Int) -> Void) -> some View {
        let enabled = result.adjustingSegments(by: delta) != nil
        let name = athletes[result.athleteID]?.name ?? ""
        return Button {
            action(result.athleteID, delta)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(enabled ? DS.Colors.textPrimary : DS.Colors.textHint)
                .frame(width: 30, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(DS.Colors.field)
                )
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(delta < 0 ? "field_test_step_down".localized : "field_test_step_up".localized)
        .accessibilityIdentifier("field_test_step_\(delta < 0 ? "down" : "up")_\(name)")
    }

    /// The rest of the row in one line: "1,600 m · 较上次 +80 m · VO₂max 49.8".
    /// A figure with no title (the distance) speaks for itself.
    private func detailLine(_ result: FieldTestResult) -> String {
        let parts = figures(result).map { $0.title.isEmpty ? $0.value : $0.title.localized + " " + $0.value }
        if kind == .yoyoIR1 {
            return parts.prefix(2).joined(separator: " · ") + "\n" + parts.dropFirst(2).joined(separator: " · ")
        }
        return parts.joined(separator: " · ")
    }

    private func figures(_ result: FieldTestResult) -> [(title: String, value: String)] {
        let metres = FieldTestLook.distance(result.score.distance) + " " + "field_test_unit_m".localized
        switch kind.family {
        case .yoyo:
            let change = FieldTestReport.change(of: result, in: earlier)
            let changeText = change.map { FieldTestLook.signed($0) + " " + "field_test_unit_m".localized }
                ?? "field_test_first_time".localized
            let vo2max = result.score.vo2maxEstimate.map { FieldTestLook.decimal($0, places: 1) } ?? "—"
            var columns = [("", metres), (change == nil ? "" : "field_test_col_change", changeText)]
            if result.score.vo2maxEstimate != nil { columns.append(("field_test_col_vo2max", vo2max)) }
            return columns
        case .intermittentFitness, .shuttleBeep:
            let masTitle = kind.family == .shuttleBeep ? "field_test_col_mas_plain" : "field_test_col_mas"
            let mas = FieldTestMarker.masMps(for: result).map { FieldTestLook.decimal($0) + " m/s" } ?? "—"
            var columns = [(masTitle, mas)]
            if kind.family == .shuttleBeep {
                columns.append(("field_test_col_shuttles", "\(result.score.completedSegments)"))
            }
            return columns
        }
    }

    private var sheetCaption: String {
        (kind.family == .yoyo ? "field_test_sheet_caption" : "field_test_sheet_caption_speed").localized
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Image(systemName: "figure.run")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(DS.Colors.textTertiary)
            Text("field_test_results_none".localized)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(DS.Colors.textSecondary)
            Text("field_test_results_none_hint".localized)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, DS.Space.xxl)
        .padding(.horizontal, DS.Space.lg)
        .dsCard(radius: DS.Radius.lg, padding: 0)
    }
}

// MARK: - Export

/// Share menu for one sitting: the filled record sheet, a blank one, or the numbers as CSV.
struct FieldTestExportMenu: View {
    let kind: FieldTestKind
    let date: Date
    let results: [FieldTestResult]
    let athletes: [UUID: Athlete]

    @State var file: FieldTestExport.File?

    var body: some View {
        Menu {
            Button { share(filled: true) } label: { Label("field_test_export_filled_pdf".localized, systemImage: "doc.text") }
            Button { share(filled: false) } label: { Label("field_test_export_blank_pdf".localized, systemImage: "doc") }
            Button { shareCSV() } label: { Label("field_test_export_csv".localized, systemImage: "tablecells") }
        } label: {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "square.and.arrow.up")
                Text("field_test_export".localized)
            }
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(DS.Colors.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .stroke(DS.Colors.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle())
        .accessibilityIdentifier("field_test_export_menu")
        .sheet(item: $file) { FieldTestShareSheet(file: $0) }
    }

    private func share(filled: Bool) {
        let data = FieldTestExport.pdf(kind: kind, date: date, results: filled ? results : [], athletes: athletes)
        file = data.flatMap {
            FieldTestExport.write($0, named: FieldTestExport.fileName(kind: kind, date: date, ext: "pdf"))
        }
    }

    private func shareCSV() {
        let data = Data(FieldTestExport.csv(results: results, athletes: athletes).utf8)
        file = FieldTestExport.write(data, named: FieldTestExport.fileName(kind: kind, date: date, ext: "csv"))
    }
}

// MARK: - Right after a test

struct FieldTestResultsView: View {
    let kind: FieldTestKind
    let date: Date
    let participants: [Athlete]
    @State var results: [FieldTestResult]
    /// Tested but without a score: out before the first clean segment, or still going when the coach ended it.
    let unscored: [Athlete]
    let earlier: [FieldTestResult]
    let returnsToGenerator: Bool
    let onSave: ([FieldTestResult]) -> Void
    let onClose: () -> Void

    @State var savedMessage: String?
    @State var hasSaved = false
    @State private var confirmsDiscard = false
    @State var showsGenerator = false

    private var names: [UUID: Athlete] {
        Dictionary(participants.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The speed this test writes into the roster, which HIT prescriptions read.
    private var measuredMarker: String? {
        switch kind.family {
        case .shuttleBeep: return "MAS"
        case .intermittentFitness: return "VIFT"
        case .yoyo: return nil
        }
    }

    /// What the generator opens on: the athletes of this sitting and what it says about them.
    private var generatorBanner: String {
        let title = kind.nameKey.localized
        let count = results.count
        guard let measuredMarker else { return FieldTestLook.testBanner(title, count: count) }
        let marker = String(format: "hit_fresh_markers".localized, measuredMarker)
        let key = count == 1 ? "hit_fresh_banner_one" : "hit_fresh_banner"
        return String(format: key.localized, title, count, marker)
    }

    private var adjustHandler: ((UUID, Int) -> Void)? {
        hasSaved ? nil : { athleteID, delta in adjust(athleteID, delta) }
    }

    private var unscoredLine: String {
        let names = unscored.map(\.label).formatted(.list(type: .and, width: .short))
        return "field_test_unscored".localized(with: unscored.count) + "  " + names
    }

    var body: some View {
        ZStack {
            DS.Colors.bg.ignoresSafeArea()
            page
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { saveBar }
        .navigationTitle("field_test_results_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        // The sitting is over; the live screen must not come back.
        .navigationBarBackButtonHidden(true)
        .toolbarBackground(DS.Colors.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { closeButton }
        }
        .overlay(alignment: .top) { FieldTestToast(message: savedMessage) }
        .task(id: savedMessage) {
            guard savedMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            savedMessage = nil
        }
        .alert("field_test_discard_title".localized, isPresented: $confirmsDiscard) {
            Button("cancel".localized, role: .cancel) {}
            Button("field_test_discard_confirm".localized, role: .destructive, action: onClose)
        } message: {
            Text("field_test_discard_message".localized(with: results.count))
        }
        // The results are in the roster: the lanes that use them are a tap away.
        .fullScreenCover(isPresented: $showsGenerator) {
            NavigationStack {
                HITGeneratorView(preselected: Set(results.map(\.athleteID)), banner: generatorBanner,
                                 measuredSpeed: kind.family.measuredSpeed,
                                 onClose: { showsGenerator = false })
            }
        }
    }

    private var page: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: DS.Space.lg) {
                Text(subline)
                    .font(DS.Typo.cardSubtitle)
                    .foregroundStyle(DS.Colors.textSecondary)
                resultsBody
                // Nothing scored: nothing to save, to link, to list.
                if !results.isEmpty && !hasSaved {
                    Text((kind.family.linkNoteKey).localized)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("field_test_link_note")
                }
                if !unscored.isEmpty, !results.isEmpty {
                    Text(unscoredLine)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, DS.Space.page)
            .padding(.top, DS.Space.sm)
            .padding(.bottom, DS.Space.lg)
            .dsReadableColumn(680)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var resultsBody: some View {
        FieldTestResultsBody(kind: kind, results: results, athletes: names, earlier: earlier, onAdjust: adjustHandler)
    }

    private var closeButton: some View {
        Button {
            if canSave { confirmsDiscard = true } else { onClose() }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("field_test_close".localized)
        .accessibilityIdentifier("field_test_results_close")
    }

    /// The test and its day on one line, who sat it on the next: on a phone
    /// the three never fit one line, and the count was what wrapped.
    private var subline: String {
        kind.nameKey.localized + " · " + FieldTestLook.day(date) + "\n"
            + "field_test_results_sub".localized(with: participants.count, results.count)
    }

    private var canSave: Bool { !hasSaved && !results.isEmpty }

    /// The way out: the one button when nobody scored, a quiet one once there is also a way on.
    private func doneButton(filled: Bool) -> some View {
        Button(action: onClose) {
            Text("done".localized)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(filled ? DS.Colors.bg : DS.Colors.textPrimary)
                .frame(maxWidth: filled ? .infinity : 96)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(filled ? DS.Colors.textPrimary : DS.Colors.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .stroke(filled ? Color.white.opacity(0.20) : DS.Colors.border, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle())
        .accessibilityIdentifier("field_test_results_done")
    }

    private var saveBar: some View {
        HStack(spacing: DS.Space.md) {
            if results.isEmpty {
                // Nobody scored: the only thing to do is leave.
                doneButton(filled: true)
            } else {
                FieldTestExportMenu(kind: kind, date: date, results: results, athletes: names)
                    .frame(maxWidth: hasSaved && !returnsToGenerator ? 98 : 120)
                if hasSaved {
                    // Saved: the way out, and the way on to what the results are for.
                    if !returnsToGenerator { doneButton(filled: false) }
                    Button {
                        if returnsToGenerator { onClose() } else { showsGenerator = true }
                    } label: {
                        Text((returnsToGenerator ? "field_test_return_hit" : "field_test_plan_hit").localized)
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(DS.Colors.bg)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(
                                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                    .fill(DS.Colors.hitInk)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                    .stroke(Color.white.opacity(0.20), lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ScaleButtonStyle())
                    .accessibilityIdentifier(returnsToGenerator ? "field_test_return_hit" : "field_test_plan_hit")
                } else {
                    saveButton
                }
            }
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DS.Space.page)
        .padding(.vertical, DS.Space.md)
        .background(DS.Colors.bg)
    }

    private var saveButton: some View {
        Button(action: save) {
            let label = Text("field_test_save_button".localized(with: results.count))
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(canSave ? DS.Colors.bg : DS.Colors.textTertiary)
            return label
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(canSave ? DS.Colors.textPrimary : DS.Colors.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .stroke(canSave ? Color.white.opacity(0.20) : DS.Colors.borderLight, lineWidth: 1)
                )
        }
        .buttonStyle(ScaleButtonStyle())
        .disabled(!canSave)
        .accessibilityIdentifier("field_test_save_button")
    }

    private func adjust(_ athleteID: UUID, _ delta: Int) {
        guard let index = results.firstIndex(where: { $0.athleteID == athleteID }),
              let next = results[index].adjustingSegments(by: delta) else { return }
        results[index] = next
    }

    private func save() {
        guard canSave else { return }
        onSave(results)
        hasSaved = true
        if let marker = measuredMarker {
            savedMessage = String(format: "field_test_saved_markers".localized, results.count, marker, results.count)
        } else {
            savedMessage = results.count == 1 ? "field_test_saved_one".localized
                : "field_test_saved_toast".localized(with: results.count)
        }
    }
}

/// A record of possible lost cues, not an assertion about what the team heard.
struct FieldAudioGapSummary: View {
    let gaps: [FieldAudioGap]
    private func stamp(_ seconds: Double) -> String {
        (seconds < 0 ? "−" : "") + FieldTestLook.clock(abs(seconds).rounded(.down))
    }

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(gaps.indices, id: \.self) { i in
                    let gap = gaps[i]
                    Text("\(stamp(gap.start)) – \(stamp(gap.end))  ·  " + "field_gap_cues".localized(with: gap.cues))
                        .monospacedDigit()
                }
                Text("field_gap_review".localized).foregroundStyle(DS.Colors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        } label: {
            Label("field_gap_title".localized(with: gaps.count), systemImage: "speaker.badge.exclamationmark")
        }
        .font(.subheadline)
        .foregroundStyle(DS.Colors.warning)
        .tint(DS.Colors.warning)
        .accessibilityIdentifier("field_audio_review")
    }
}
