import SwiftUI

// MARK: - History

/// Every sitting, newest day first.
struct FieldTestHistoryView: View {
    @ObservedObject private var localization = LocalizationManager.shared
    @ObservedObject private var storage = StorageManager.shared
    @State private var sessions: [FieldTestReport.Session] = []
    @State private var athletes: [UUID: Athlete] = [:]

    private var grouped: [Date: [FieldTestReport.Session]] {
        Dictionary(grouping: sessions, by: \.day)
    }

    var body: some View {
        ZStack {
            DS.Colors.bg.ignoresSafeArea()
            if sessions.isEmpty { emptyState } else { list }
        }
        .navigationTitle("field_test_history_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(DS.Colors.bg, for: .navigationBar)
        .onAppear(perform: reload)
    }

    private var emptyState: some View {
        VStack(spacing: DS.Space.md) {
            Image(systemName: "figure.run")
                .font(.system(size: 44))
                .foregroundStyle(DS.Colors.textTertiary)
            Text("field_test_history_empty".localized)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(DS.Colors.textSecondary)
            Text("field_test_history_empty_hint".localized)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colors.textTertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, DS.Space.xxxl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        List {
            ForEach(grouped.keys.sorted(by: >), id: \.self) { day in
                Section {
                    ForEach(grouped[day] ?? []) { session in
                        NavigationLink(destination: FieldTestSessionDetailView(session: session)) {
                            FieldTestSessionRow(session: session, athletes: athletes)
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: DS.Space.page, bottom: 0, trailing: DS.Space.page))
                        .listRowBackground(DS.Colors.card)
                        .listRowSeparatorTint(DS.Colors.divider)
                        .accessibilityIdentifier("field_test_history_row_\(session.kind.rawValue)")
                    }
                } header: {
                    Text(dayLabel(day).uppercased())
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colors.textTertiary)
                        .padding(.leading, DS.Space.xxs)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 60)
        .contentMargins(.bottom, DS.Space.xxxl, for: .scrollContent)
    }

    private func dayLabel(_ day: Date) -> String {
        let format = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(localization.locale)
        return Calendar.current.isDateInToday(day) ? "field_test_history_today".localized : day.formatted(format)
    }

    private func reload() {
        let roster = StorageManager.shared.loadAthletes()
        athletes = Dictionary(roster.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        sessions = FieldTestReport.sessions(from: StorageManager.shared.loadFieldTestResults(), athletes: roster, separateSittings: true)
    }
}

private struct FieldTestSessionRow: View {
    let session: FieldTestReport.Session
    let athletes: [UUID: Athlete]

    var body: some View {
        HStack(spacing: DS.Space.md) {
            DSLaneTick(length: 16, color: FieldTestLook.accent)

            VStack(alignment: .leading, spacing: 3) {
                Text(session.kind.nameKey.localized)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(detail)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, DS.Space.sm + 2)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = [session.startedAt.formatted(date: .omitted, time: .shortened),
                     "field_test_history_athletes".localized(with: session.results.count)]
        if let best = session.best, let top = FieldTestReport.headline(of: best.score) {
            // A whole squad on one figure reads better as a count than as a list of names.
            let tied = session.results.filter { FieldTestReport.headline(of: $0.score) == top }
            let names = tied.compactMap { athletes[$0.athleteID]?.name }
            let who = names.count <= 2
                ? names.formatted(.list(type: .and, width: .short))
                : "field_test_history_tied".localized(with: tied.count)
            parts.append("field_test_results_best".localized + " " + FieldTestLook.headline(best.score) + " " + who)
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - One sitting from the history

struct FieldTestSessionDetailView: View {
    let session: FieldTestReport.Session

    @ObservedObject private var storage = StorageManager.shared
    @Environment(\.dismiss) private var dismiss
    @State var results: [FieldTestResult] = []
    @State var athletes: [UUID: Athlete] = [:]
    @State var earlier: [FieldTestResult] = []
    @State var showsDelete = false
    @State var showsGenerator = false

    var body: some View {
        ZStack {
            DS.Colors.bg.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: DS.Space.lg) {
                    Text(subline)
                        .font(DS.Typo.cardSubtitle)
                        .foregroundStyle(DS.Colors.textSecondary)
                    FieldTestResultsBody(kind: session.kind, results: results, athletes: athletes, earlier: earlier)
                    if !results.isEmpty {
                        FieldTestExportMenu(kind: session.kind, date: session.startedAt, results: results, athletes: athletes)
                    }
                }
                .padding(.horizontal, DS.Space.page)
                .padding(.top, DS.Space.sm)
                .padding(.bottom, DS.Space.md)
                .dsReadableColumn(680)
                .frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !results.isEmpty {
                Button { showsGenerator = true } label: {
                    Text("field_test_plan_hit".localized)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.Colors.bg)
                        .frame(maxWidth: 680)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .fill(DS.Colors.hitInk)
                        )
                        .padding(.horizontal, DS.Space.page)
                        .padding(.vertical, DS.Space.md)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ScaleButtonStyle())
                .accessibilityIdentifier("field_test_plan_hit")
                .background(DS.Colors.bg)
            }
        }
        // These athletes again, on whatever speeds the roster holds for them now.
        .fullScreenCover(isPresented: $showsGenerator) {
            NavigationStack {
                HITGeneratorView(preselected: Set(results.map(\.athleteID)),
                                 banner: FieldTestLook.testBanner(session.kind.nameKey.localized, count: results.count),
                                 measuredSpeed: session.kind.family.measuredSpeed,
                                 onClose: { showsGenerator = false })
            }
        }
        .navigationTitle(session.kind.nameKey.localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(DS.Colors.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { showsDelete = true } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 15))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("field_test_history_delete".localized)
                .accessibilityIdentifier("field_test_history_delete")
                .disabled(results.isEmpty)
            }
        }
        .confirmationDialog("field_test_history_delete".localized, isPresented: $showsDelete, titleVisibility: .visible) {
            Button("delete".localized, role: .destructive) {
                storage.deleteFieldTestResults(results.map(\.id))
                dismiss()
            }
        } message: {
            Text("field_test_history_delete_message".localized(with: results.count))
        }
        .onAppear(perform: reload)
    }

    private var subline: String {
        FieldTestLook.day(session.day) + " · "
            + "field_test_results_sub".localized(with: results.count, results.count)
    }

    private func reload() {
        let all = StorageManager.shared.loadFieldTestResults()
        results = all.filter { $0.kind == session.kind && $0.date == session.startedAt }
        earlier = all.filter { $0.kind == session.kind && $0.date < session.startedAt }
        athletes = Dictionary(StorageManager.shared.loadAthletes().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
