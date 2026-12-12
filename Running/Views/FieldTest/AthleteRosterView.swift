import SwiftUI

// MARK: - Editor mode

enum AthleteEditorMode: Identifiable {
    case add
    case edit(Athlete)

    var id: String {
        switch self {
        case .add: return "add"
        case .edit(let athlete): return athlete.id.uuidString
        }
    }
}

// MARK: - Roster

/// Everyone the coach tests, in one fixed order so a name is always in the same place.
struct AthleteRosterView: View {
    @State private var athletes: [Athlete] = []
    /// The newest result of each athlete, for the line under the name.
    @State private var latest: [UUID: FieldTestResult] = [:]
    @State private var query = ""
    @State private var editor: AthleteEditorMode?
    @State private var athleteToDelete: Athlete?
    @State private var showsDelete = false
    @State private var toast: String?

    private var visible: [Athlete] {
        let search = Athlete.trimmed(query)
        guard !search.isEmpty else { return athletes }
        return athletes.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.number == search }
    }

    /// The mini-hurdle profiles may already name the squad.
    private var importableProfiles: [MiniHurdleAthleteProfile] {
        let names = Set(athletes.map(\.name))
        return StorageManager.shared.loadMiniHurdleProfiles().filter { !names.contains($0.name) }
    }

    var body: some View {
        ZStack {
            DS.Colors.bg.ignoresSafeArea()
            if athletes.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .navigationTitle("athlete_roster_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(DS.Colors.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editor = .add } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("athlete_roster_add".localized)
                .accessibilityIdentifier("athlete_roster_add")
            }
        }
        .fullScreenCover(item: $editor, onDismiss: reload) { mode in
            AthleteEditorSheet(mode: mode, existing: athletes, onDelete: delete)
        }
        .onAppear(perform: reload)
        .overlay(alignment: .top) { FieldTestToast(message: toast) }
    }

    // MARK: List

    private var list: some View {
        List {
            Section {
                Text("athlete_roster_count".localized(with: athletes.count))
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colors.textTertiary)
                    .listRowInsets(EdgeInsets(top: 0, leading: DS.Space.page, bottom: DS.Space.sm, trailing: DS.Space.page))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                if visible.isEmpty {
                    Text("athlete_roster_no_match".localized)
                        .font(.system(size: 14))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .listRowBackground(DS.Colors.card)
                }
                ForEach(visible) { athlete in
                    NavigationLink(destination: AthleteDetailView(athleteID: athlete.id)) {
                        AthleteRow(athlete: athlete, latest: latest[athlete.id])
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: DS.Space.page, bottom: 0, trailing: DS.Space.page))
                    .listRowBackground(DS.Colors.card)
                    .listRowSeparatorTint(DS.Colors.divider)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            athleteToDelete = athlete
                            showsDelete = true
                        } label: {
                            Label("delete".localized, systemImage: "trash")
                        }
                        Button {
                            editor = .edit(athlete)
                        } label: {
                            Label("athlete_roster_edit".localized, systemImage: "pencil")
                        }
                        .tint(FieldTestLook.athleteInk)
                    }
                    .accessibilityIdentifier("athlete_roster_row_\(athlete.name)")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 60)
        .searchable(text: $query, prompt: "athlete_roster_search".localized)
        .confirmationDialog("athlete_delete".localized, isPresented: $showsDelete, titleVisibility: .visible) {
            Button("delete".localized, role: .destructive) {
                if let athleteToDelete { delete(athleteToDelete) }
            }
        } message: {
            let count = athleteToDelete.map { StorageManager.shared.fieldTestResultCount(athleteID: $0.id) } ?? 0
            Text(count > 0 ? "athlete_delete_message".localized(with: count) : "athlete_delete_message_plain".localized)
        }
    }

    private var emptyState: some View {
        VStack(spacing: DS.Space.md) {
            Image(systemName: "person.2")
                .font(.system(size: 44))
                .foregroundStyle(DS.Colors.textTertiary)
            Text("athlete_roster_empty".localized)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(DS.Colors.textSecondary)
            Text("athlete_roster_empty_hint".localized)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colors.textTertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, DS.Space.xxxl)

            Button { editor = .add } label: {
                Text("athlete_roster_add".localized)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.bg)
                    .padding(.horizontal, DS.Space.xxl)
                    .frame(height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .fill(DS.Colors.textPrimary)
                    )
            }
            .buttonStyle(ScaleButtonStyle())
            .padding(.top, DS.Space.sm)
            .accessibilityIdentifier("athlete_roster_add")

            if !importableProfiles.isEmpty {
                Button(action: importHurdleProfiles) {
                    Text("athlete_roster_import_hurdles".localized)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .padding(.horizontal, DS.Space.md)
                        .frame(height: 40)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .fill(DS.Colors.field)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .stroke(DS.Colors.border, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("athlete_roster_import_hurdles")
            }
        }
        .padding(.top, DS.Space.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Data

    private func reload() {
        athletes = StorageManager.shared.loadAthletes()
        // Newest first, so the first result of an athlete is the latest.
        latest = Dictionary(StorageManager.shared.loadFieldTestResults().map { ($0.athleteID, $0) },
                            uniquingKeysWith: { first, _ in first })
    }

    private func delete(_ athlete: Athlete) {
        StorageManager.shared.deleteAthlete(athlete.id)
        athleteToDelete = nil
        reload()
    }

    /// The mini-hurdle profiles already name the squad; no need to type them twice.
    private func importHurdleProfiles() {
        let imported = importableProfiles
        for profile in imported {
            StorageManager.shared.upsertAthlete(Athlete(name: profile.name))
        }
        reload()
        toast = "athlete_added_toast".localized(with: imported.count)
    }
}

private struct AthleteRow: View {
    let athlete: Athlete
    let latest: FieldTestResult?

    var body: some View {
        HStack(spacing: DS.Space.md) {
            DSLaneTick(length: 16, color: FieldTestLook.athleteAccent)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                    Text(athlete.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(1)
                    if !athlete.number.isEmpty {
                        Text("#" + athlete.number)
                            .font(DS.Typo.meta)
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                }
                Text(summary)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if athlete.mas != nil || athlete.mss != nil || athlete.vift != nil {
                    // Each speed with its day; two lines rather than a squeezed one.
                    Text(markersLine)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(DS.Colors.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, DS.Space.sm + 2)
        .accessibilityElement(children: .combine)
    }

    private var markersLine: String {
        [HITMarker.mas, .mss, .vift].map { marker in
            guard let speed = athlete.speed(marker) else { return marker.title + " —" }
            let age = FieldTestLook.age(athlete.testedAt(marker))
            return marker.title + " " + FieldTestLook.decimal(speed) + (age.isEmpty ? "" : " (" + age + ")")
        }.joined(separator: " · ")
    }

    private var summary: String {
        guard let latest else { return "athlete_no_results".localized }
        return latest.kind.shortNameKey.localized + " · " + FieldTestLook.headline(latest.score) + " · "
            + FieldTestLook.day(latest.date)
    }
}

// MARK: - One athlete

struct AthleteDetailView: View {
    let athleteID: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var athlete: Athlete?
    @State private var results: [FieldTestResult] = []
    @State private var editor: AthleteEditorMode?
    @State private var wasDeleted = false

    /// The tests this athlete has done, the most recent one first.
    private var kinds: [FieldTestKind] {
        var order: [FieldTestKind] = []
        for result in results where !order.contains(result.kind) { order.append(result.kind) }
        return order
    }

    var body: some View {
        ZStack {
            DS.Colors.bg.ignoresSafeArea()
            if let athlete {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: DS.Space.lg) {
                        header(athlete)
                        markersCard(athlete)
                        HStack(spacing: DS.Space.md) {
                            NavigationLink {
                                FieldTestSetupView(only: [athlete.id])
                            } label: {
                                Label("field_test_title".localized, systemImage: "stopwatch")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .tint(DS.Colors.fieldTestInk)
                            .accessibilityIdentifier("athlete_start_test")
                            NavigationLink {
                                HITGeneratorView(preselected: [athlete.id])
                            } label: {
                                Label("field_test_plan_hit".localized, systemImage: "bolt")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .tint(DS.Colors.hitInk)
                            .accessibilityIdentifier("athlete_plan_hit")
                        }
                        .buttonStyle(.bordered)
                        .font(.subheadline.weight(.semibold))
                        if results.isEmpty {
                            noResults
                        } else {
                            ForEach(kinds, id: \.self) { kind in kindCard(kind) }
                        }
                    }
                    .padding(.horizontal, DS.Space.page)
                    .padding(.top, DS.Space.sm)
                    .padding(.bottom, DS.Space.xxxl)
                    .dsReadableColumn()
                }
            }
        }
        // The header names the athlete; the bar only names the screen.
        .navigationTitle("athlete_roster_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(DS.Colors.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let athlete {
                    Button { editor = .edit(athlete) } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 15))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("athlete_roster_edit".localized)
                }
            }
        }
        .fullScreenCover(item: $editor, onDismiss: {
            if wasDeleted { dismiss() } else { reload() }
        }) { mode in
            AthleteEditorSheet(mode: mode, existing: StorageManager.shared.loadAthletes()) { deleted in
                StorageManager.shared.deleteAthlete(deleted.id)
                wasDeleted = true
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        athlete = StorageManager.shared.loadAthletes().first { $0.id == athleteID }
        results = StorageManager.shared.loadFieldTestResults().filter { $0.athleteID == athleteID }
    }

    private func header(_ athlete: Athlete) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
            DSLaneTick(length: 22, color: FieldTestLook.athleteAccent)
            Text(athlete.name)
                .font(DS.Typo.pageTitle)
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if !athlete.number.isEmpty {
                Text("#" + athlete.number)
                    .font(DS.Typo.pageDate)
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Spacer(minLength: DS.Space.sm)
            Text("athlete_result_count".localized(with: results.count))
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colors.textTertiary)
        }
        .padding(.bottom, DS.Space.xxs)
    }

    /// The speeds the HIT generator prescribes with. A MAS worked out from the
    /// 30-15 is shown as the estimate it is.
    private func markersCard(_ athlete: Athlete) -> some View {
        let markers = athlete.markers
        let reserve = markers.mss.flatMap { mss in markers.effectiveMAS.map { mss - $0 } }
        return HStack(alignment: .top, spacing: 0) {
            // A MAS assumed from the 30-15 is as old as that 30-15.
            marker("MAS", markers.effectiveMAS, date: athlete.masTestedAt ?? athlete.viftTestedAt, estimated: markers.masIsEstimated)
            markerDivider
            marker("MSS", markers.mss, date: athlete.mssTestedAt)
            markerDivider
            marker("VIFT", markers.vift, date: athlete.viftTestedAt)
            markerDivider
            marker("ASR", reserve, date: Self.older(athlete.mssTestedAt, athlete.masTestedAt))
        }
        .padding(.vertical, DS.Space.lg)
        .dsCard(radius: DS.Radius.lg, padding: 0)
        .accessibilityIdentifier("athlete_markers_card")
    }

    /// A figure worked out from two speeds is as old as the older of them.
    private static func older(_ first: Date?, _ second: Date?) -> Date? {
        switch (first, second) {
        case let (first?, second?): return min(first, second)
        case let (first?, nil): return first
        case let (nil, second?): return second
        default: return nil
        }
    }

    private func marker(_ title: String, _ speed: Double?, date: Date?, estimated: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(speed.map { FieldTestLook.decimal($0) } ?? "—")
                .font(DS.Typo.figure)
                .monospacedDigit()
                .foregroundStyle(speed == nil ? DS.Colors.textHint : FieldTestLook.athleteInk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            HStack(spacing: DS.Space.xxs) {
                Text(title)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colors.textTertiary)
                if estimated {
                    Text("hit_estimated".localized)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(DS.Colors.warning)
                }
            }
            .lineLimit(1)
            // How old the figure is; an empty line keeps the four figures level.
            Text(FieldTestLook.age(date))
                .font(.system(size: 10))
                .foregroundStyle(DS.Colors.textHint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DS.Space.lg)
        .accessibilityElement(children: .combine)
    }

    private var markerDivider: some View {
        Rectangle()
            .fill(DS.Colors.divider)
            .frame(width: 1, height: 40)
            .padding(.top, DS.Space.xxs)
    }

    private var noResults: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Image(systemName: "figure.run")
                .font(.system(size: 20))
                .foregroundStyle(DS.Colors.textTertiary)
            Text("athlete_no_results".localized)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(DS.Colors.textSecondary)
            Text("athlete_no_results_hint".localized)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    /// One test the athlete has done: every sitting, newest first, with the change from the one before.
    private func kindCard(_ kind: FieldTestKind) -> some View {
        let sittings = results.filter { $0.kind == kind }
        let best = FieldTestReport.ranked(sittings).first
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
                Text(kind.nameKey.localized)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: DS.Space.sm)
                if let best {
                    Text("athlete_best".localized + " " + FieldTestLook.headline(best.score))
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(FieldTestLook.athleteInk)
                }
            }
            .padding(.horizontal, DS.Space.lg)
            .padding(.top, DS.Space.md)
            .padding(.bottom, DS.Space.sm)

            Rectangle().fill(DS.Colors.divider).frame(height: 1)

            ForEach(Array(sittings.enumerated()), id: \.offset) { index, result in
                HStack(spacing: DS.Space.md) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(FieldTestLook.dayAndTime(result.date))
                            .font(DS.Typo.meta)
                            .foregroundStyle(DS.Colors.textTertiary)
                        if let speed = FieldTestMarker.IR1Speed(result)?.estimatedMASKmh {
                            Text("field_test_col_mas".localized + " " + FieldTestLook.ir1MAS(speed))
                                .lineLimit(2)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(DS.Colors.textSecondary)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    Spacer(minLength: DS.Space.sm)
                    Text(changeText(result))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(changeTint(result))
                    Text(FieldTestLook.headline(result.score))
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(FieldTestLook.athleteInk)
                }
                .padding(.horizontal, DS.Space.lg)
                .padding(.vertical, DS.Space.sm + 2)
                .accessibilityElement(children: .combine)
                if index < sittings.count - 1 {
                    Rectangle().fill(DS.Colors.borderLight).frame(height: 1).padding(.leading, DS.Space.lg)
                }
            }
        }
        .padding(.bottom, DS.Space.sm)
        .dsCard(radius: DS.Radius.lg, padding: 0)
        .accessibilityIdentifier("athlete_kind_card_\(kind.rawValue)")
    }

    /// The change from the sitting before, in metres for the Yo-Yo and km/h for the others.
    private func changeText(_ result: FieldTestResult) -> String {
        guard let change = FieldTestReport.change(of: result, in: results) else { return "" }
        return FieldTestLook.signed(change) + (result.kind.family == .yoyo ? " m" : " km/h")
    }

    private func changeTint(_ result: FieldTestResult) -> Color {
        guard let change = FieldTestReport.change(of: result, in: results) else { return .clear }
        return change >= 0 ? DS.Colors.success : DS.Colors.error
    }
}

// MARK: - Editor

/// Adds a whole pasted roster at once, or renames one athlete.
struct AthleteEditorSheet: View {
    let mode: AthleteEditorMode
    /// The roster as it stands, to pass over names already on it.
    let existing: [Athlete]
    /// Removes an athlete; called just before the sheet closes.
    var onDelete: (Athlete) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var name = ""
    @State private var number = ""
    @State private var masText = ""
    @State private var mssText = ""
    @State private var viftText = ""
    @State private var calculator: HITCalculatorSheet.Goal?
    @State private var showsDelete = false

    init(mode: AthleteEditorMode, existing: [Athlete], onDelete: @escaping (Athlete) -> Void = { _ in }) {
        self.mode = mode
        self.existing = existing
        self.onDelete = onDelete
        if case .edit(let athlete) = mode {
            _name = State(initialValue: athlete.name)
            _number = State(initialValue: athlete.number)
            _masText = State(initialValue: athlete.mas.map(Self.text) ?? "")
            _mssText = State(initialValue: athlete.mss.map(Self.text) ?? "")
            _viftText = State(initialValue: athlete.vift.map(Self.text) ?? "")
        }
    }

    /// A speed as it is typed back: "4.44", and "9" for a whole one.
    private nonisolated static func text(_ speed: Double) -> String { FieldTestSpeechText.speedText(speed) }

    /// The speed in a field, or nil when it is blank or not a number.
    private nonisolated static func speed(in field: String) -> Double? {
        guard let value = Double(Athlete.trimmed(field).replacingOccurrences(of: ",", with: ".")), value.isFinite, value > 0 else { return nil }
        return value
    }

    private var isAdding: Bool {
        if case .add = mode { return true }
        return false
    }

    private var parsed: (athletes: [Athlete], skipped: Int) {
        Athlete.parse(text, existing: existing)
    }

    private var canSave: Bool {
        if isAdding { return !parsed.athletes.isEmpty }
        return !Athlete.trimmed(name).isEmpty && [masText, mssText, viftText].allSatisfy {
            Athlete.trimmed($0).isEmpty || Self.speed(in: $0) != nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: DS.Space.lg) {
                    if isAdding {
                        addSection
                    } else {
                        editSection
                        markersSection
                        if case .edit(let athlete) = mode {
                            deleteButton(athlete)
                        }
                    }
                }
                .padding(.horizontal, DS.Space.page)
                .padding(.top, DS.Space.md)
                .padding(.bottom, DS.Space.xxxl)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(DS.Colors.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                DSModalHeader(
                    title: (isAdding ? "athlete_roster_add" : "athlete_roster_edit").localized,
                    leadingTitle: "cancel".localized,
                    trailingTitle: (isAdding ? "athlete_roster_add_short" : "save").localized,
                    trailingIdentifier: "athlete_editor_save",
                    trailingDisabled: !canSave
                ) {
                    dismiss()
                } trailingAction: {
                    save()
                }
            }
            .sheet(item: $calculator) { goal in
                HITCalculatorSheet(goal: goal, knownMAS: Self.speed(in: masText)) { value in
                    let field = Self.text(value)
                    switch goal {
                    case .mas: masText = field
                    case .mss: mssText = field
                    }
                }
            }
            .confirmationDialog("athlete_delete".localized, isPresented: $showsDelete, titleVisibility: .visible) {
                Button("delete".localized, role: .destructive) {
                    if case .edit(let athlete) = mode {
                        onDelete(athlete)
                        dismiss()
                    }
                }
            } message: {
                let count = StorageManager.shared.loadFieldTestResults().filter { result in
                    if case .edit(let athlete) = mode { return result.athleteID == athlete.id }
                    return false
                }.count
                Text(count > 0 ? "athlete_delete_message".localized(with: count) : "athlete_delete_message_plain".localized)
            }
        }
        .presentationDetents([.large])
    }

    private var addSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            Text("athlete_roster_add_hint".localized)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text("athlete_roster_add_speeds_hint".localized)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colors.textHint)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text)
                .font(.system(size: 16))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(minHeight: 240)
                .padding(.horizontal, DS.Space.sm + 2)
                .scrollContentBackground(.hidden)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(DS.Colors.field)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .stroke(DS.Colors.fieldBorder, lineWidth: 1)
                )
                .accessibilityIdentifier("athlete_editor_text")
            Text(previewLine)
                .font(DS.Typo.meta)
                .foregroundStyle(parsed.athletes.isEmpty ? DS.Colors.textTertiary : FieldTestLook.athleteInk)
                .accessibilityIdentifier("athlete_editor_preview")
        }
    }

    private var previewLine: String {
        var parts = ["athlete_roster_preview".localized(with: parsed.athletes.count)]
        if parsed.skipped > 0 { parts.append("athlete_roster_preview_skipped".localized(with: parsed.skipped)) }
        return parts.joined(separator: " · ")
    }

    private var editSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            field(title: "athlete_name".localized, text: $name, identifier: "athlete_editor_name")
            field(title: "athlete_number".localized, text: $number, identifier: "athlete_editor_number")
                .keyboardType(.numbersAndPunctuation)
        }
    }

    /// The three speeds the HIT generator prescribes with, in m/s, and the
    /// workbook's own ways of working two of them out from a test.
    private var markersSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(spacing: DS.Space.sm) {
                Text("athlete_markers".localized)
                    .font(DS.Typo.sectionLabel)
                    .foregroundStyle(DS.Colors.textTertiary)
                Spacer(minLength: DS.Space.sm)
                Menu {
                    Button("hit_calc_trial".localized) { calculator = .mas }
                    Button("hit_calc_sprint".localized) { calculator = .mss }
                    Button("hit_calc_long".localized) { calculator = .mss }
                } label: {
                    Label("hit_calculate".localized, systemImage: "function")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .padding(.horizontal, DS.Space.md)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .fill(DS.Colors.field)
                        )
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("athlete_markers_calculate")
            }
            HStack(spacing: DS.Space.sm) {
                speedField("MAS", text: $masText, identifier: "athlete_editor_mas")
                speedField("MSS", text: $mssText, identifier: "athlete_editor_mss")
                speedField("VIFT", text: $viftText, identifier: "athlete_editor_vift")
            }
            Text("athlete_markers_hint".localized)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colors.textHint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func speedField(_ title: String, text: Binding<String>, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(title)
                .font(DS.Typo.sectionLabel)
                .foregroundStyle(DS.Colors.textTertiary)
            TextField("—", text: text)
                .keyboardType(.decimalPad)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(DS.Colors.textPrimary)
                .padding(.horizontal, DS.Space.md)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(DS.Colors.field)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .stroke(DS.Colors.fieldBorder, lineWidth: 1)
                )
                .accessibilityIdentifier(identifier)
        }
    }

    private func field(title: String, text: Binding<String>, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(title)
                .font(DS.Typo.sectionLabel)
                .foregroundStyle(DS.Colors.textTertiary)
            TextField(title, text: text)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .padding(.horizontal, DS.Space.md)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(DS.Colors.field)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .stroke(DS.Colors.fieldBorder, lineWidth: 1)
                )
                .accessibilityIdentifier(identifier)
        }
    }

    private func deleteButton(_ athlete: Athlete) -> some View {
        Button { showsDelete = true } label: {
            Text("athlete_delete".localized)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(DS.Colors.error)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .stroke(DS.Colors.error.opacity(0.35), lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle())
        .padding(.top, DS.Space.xl)
        .accessibilityIdentifier("athlete_editor_delete")
    }

    private func save() {
        if isAdding {
            for athlete in parsed.athletes {
                StorageManager.shared.upsertAthlete(athlete)
            }
        } else if case .edit(let athlete) = mode {
            // Display values are rounded. Renaming an athlete must never round
            // a test measurement in storage or change its test date.
            var updated = athlete
            updated.name = name
            updated.number = number
            for (marker, input) in [(HITMarker.mas, masText), (.mss, mssText), (.vift, viftText)] {
                let original = athlete.speed(marker)
                if input != (original.map(Self.text) ?? ""), Self.speed(in: input) != original {
                    updated = updated.measuring(marker, Self.speed(in: input), at: Date())
                }
            }
            StorageManager.shared.upsertAthlete(updated)
        }
        dismiss()
    }
}
