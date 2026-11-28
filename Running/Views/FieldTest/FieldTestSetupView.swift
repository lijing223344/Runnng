import SwiftUI

// MARK: - Setup

/// A sitting about to start: the test, everyone taking it, and whether it talks.
struct FieldTestSessionLaunch: Identifiable {
    var id: UUID = UUID()
    var kind: FieldTestKind
    var athletes: [Athlete]
    var speaks = true
}

/// What to test and who is taking it, opened with the last test the coach ran.
struct FieldTestSetupView: View {
    @ObservedObject private var storage = StorageManager.shared
    @State private var settings: FieldTestSettings
    @State private var family: FieldTestFamily
    /// The variant last picked in each family, so switching back and forth keeps both.
    @State private var variants: [FieldTestFamily: FieldTestKind]
    @State private var athletes: [Athlete] = []
    @State private var selected: Set<UUID> = []
    /// Everyone already on the roster when the screen first loaded; anyone added after joins the selection.
    @State private var known: Set<UUID> = []
    @State private var session: FieldTestSessionLaunch?
    @State private var toast: String?

    init() {
        let settings = StorageManager.shared.loadFieldTestSettings()
        _settings = State(initialValue: settings)
        _family = State(initialValue: settings.lastKind.family)
        _variants = State(initialValue: [
            .yoyo: settings.lastKind.family == .yoyo ? settings.lastKind : .yoyoIR1,
            .intermittentFitness: settings.lastKind.family == .intermittentFitness ? settings.lastKind : .ift28m,
            .shuttleBeep: settings.lastKind.family == .shuttleBeep ? settings.lastKind : .srbt28m
        ])
    }

    private var kind: FieldTestKind { variants[family] ?? .yoyoIR1 }
    private var variantsInFamily: [FieldTestKind] { FieldTestKind.allCases.filter { $0.family == family } }
    private var test: FieldTestProtocol { .of(kind) }
    private var participants: [Athlete] { athletes.filter { selected.contains($0.id) } }

    var body: some View {
        ZStack {
            DS.Colors.bg.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: DS.Space.lg) {
                    DSSegmentedPicker(selection: $family, options: FieldTestFamily.allCases, accent: FieldTestLook.accent) {
                        $0.labelKey.localized
                    }
                    .accessibilityIdentifier("field_test_family_picker")

                    variantSection
                    optionsRow
                    participantsCard
                }
                .padding(.horizontal, DS.Space.page)
                .padding(.top, DS.Space.sm)
                .padding(.bottom, DS.Space.lg)
                .dsReadableColumn(640)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("field_test_setup_scroll")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { startBar }
        .navigationTitle("field_test_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(DS.Colors.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                toolbar
            }
        }
        .fullScreenCover(item: $session, onDismiss: reloadAthletes) { launch in
            FieldTestSessionView(launch: launch) { results in
                storage.addFieldTestResults(results)
            }
        }
        .onAppear(perform: reloadAthletes)
        .overlay(alignment: .top) { toastView }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: DS.Space.sm) {
            NavigationLink(destination: AnyView(AthleteRosterView())) {
                Image(systemName: "person.2")
                    .font(.system(size: 15))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("athlete_roster_title".localized)
            .accessibilityIdentifier("field_test_open_roster")

            NavigationLink(destination: AnyView(FieldTestHistoryView())) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 15))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("field_test_history_title".localized)
            .accessibilityIdentifier("field_test_open_history")
        }
    }

    // MARK: Variant

    private var variantSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            DSSectionLabel(text: "field_test_variant".localized)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: DS.Space.sm)], spacing: DS.Space.sm) {
                ForEach(variantsInFamily) { variant in
                    DSPresetTile(title: variant.shortNameKey.localized, isSelected: variant == kind) {
                        variants[family] = variant
                    }
                    .accessibilityIdentifier("field_test_variant_\(variant.rawValue)")
                }
            }
            Text(kind.detail)
                .font(DS.Typo.cardSubtitle)
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .dsCard()
    }

    // MARK: Participants

    private var participantsCard: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("field_test_participants".localized)
                    .font(DS.Typo.cardTitle)
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("\(participants.count)")
                    .font(DS.Typo.timerSmall)
                    .monospacedDigit()
                    .foregroundStyle(FieldTestLook.ink)
                Spacer(minLength: DS.Space.sm)
                if !athletes.isEmpty {
                    Button(action: toggleEveryone) {
                        Text((selected.count == athletes.count ? "field_test_deselect_all" : "field_test_select_all").localized)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("field_test_select_all")
                }
            }

            if athletes.isEmpty {
                emptyRoster
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: DS.Space.sm)], spacing: DS.Space.sm) {
                    ForEach(athletes) { athlete in
                        DSPresetTile(title: athlete.label, isSelected: selected.contains(athlete.id)) {
                            toggle(athlete.id)
                        }
                        .accessibilityIdentifier("field_test_participant_\(athlete.name)")
                    }
                }
            }
        }
        .dsCard()
    }

    private var emptyRoster: some View {
        HStack(spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text("field_test_roster_empty".localized)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                Text("field_test_roster_empty_hint".localized)
                    .font(.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DS.Space.sm)
            NavigationLink(destination: AnyView(AthleteRosterView())) {
                Text("field_test_roster_add".localized)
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
            .accessibilityIdentifier("field_test_roster_add")
        }
    }

    // MARK: Options

    private var optionsRow: some View {
        HStack(alignment: .center, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text("field_test_start_speed".localized)
                    .font(DS.Typo.sectionLabel)
                    .foregroundStyle(DS.Colors.textTertiary)
                Text(firstLevel)
                    .font(DS.Typo.cardSubtitle)
                    .foregroundStyle(DS.Colors.textPrimary)
            }
            Spacer(minLength: DS.Space.sm)
            Button {
                settings.voiceEnabled.toggle()
                StorageManager.shared.saveFieldTestSettings(settings)
            } label: {
                Text((settings.voiceEnabled ? "field_test_voice_on" : "field_test_voice_off").localized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(settings.voiceEnabled ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                    .lineLimit(1)
                    .padding(.horizontal, DS.Space.md)
                    .frame(height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .fill(settings.voiceEnabled ? DS.Colors.field : DS.Colors.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .stroke(settings.voiceEnabled ? DS.Colors.border : DS.Colors.borderLight, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(settings.voiceEnabled ? .isSelected : [])
            .accessibilityIdentifier("field_test_voice_toggle")
        }
        .padding(.horizontal, DS.Space.xs)
    }

    private var firstLevel: String {
        guard let first = test.stages.first else { return "" }
        let speed = FieldTestLook.speed(first.speedKmh)
        return kind.family == .yoyo
            ? "field_test_first_level_yoyo".localized(with: speed, first.label)
            : "field_test_first_level_stage".localized(with: speed, 1)
    }

    // MARK: Start

    private var startBar: some View {
        Button(action: start) {
            Text("field_test_start_button".localized(with: participants.count))
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(participants.isEmpty ? DS.Colors.card : DS.Colors.textPrimary)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .stroke(participants.isEmpty ? DS.Colors.borderLight : Color.white.opacity(0.20), lineWidth: 1)
                )
                .foregroundStyle(participants.isEmpty ? DS.Colors.textTertiary : DS.Colors.bg)
                .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle())
        .disabled(participants.isEmpty)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DS.Space.page)
        .padding(.vertical, DS.Space.md)
        .background(DS.Colors.bg)
        .accessibilityIdentifier("field_test_start_button")
    }

    private var toastView: some View {
        Group {
            if let toast {
                Text(toast)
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
        .animation(DS.Motion.enter, value: toast)
    }

    // MARK: Actions

    private func toggle(_ athleteID: UUID) {
        if selected.contains(athleteID) { selected.remove(athleteID) } else { selected.insert(athleteID) }
    }

    private func toggleEveryone() {
        selected = selected.count == athletes.count ? [] : Set(athletes.map(\.id))
    }

    private func reloadAthletes() {
        athletes = StorageManager.shared.loadAthletes()
        // A whole squad is the usual sitting: newcomers are in unless taken out.
        for athlete in athletes where !known.contains(athlete.id) { selected.insert(athlete.id) }
        known = Set(athletes.map(\.id))
        selected = selected.filter { id in athletes.contains { $0.id == id } }
    }

    private func start() {
        guard !participants.isEmpty else { return }
        var next = settings
        next.lastKind = kind
        settings = next
        StorageManager.shared.saveFieldTestSettings(next)
        session = FieldTestSessionLaunch(kind: kind, athletes: participants, speaks: settings.voiceEnabled)
    }
}
