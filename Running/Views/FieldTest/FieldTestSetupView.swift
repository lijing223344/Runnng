import SwiftUI

// MARK: - Setup

/// A sitting about to start: the test, everyone taking it, and whether it talks.
struct FieldTestSessionLaunch: Identifiable {
    var id: UUID = UUID()
    var kind: FieldTestKind
    var athletes: [Athlete]
    var speaks = true
    var language = "en"
    var classicYoYo = true
    /// The rule the coach set for this test: missed lines that end an athlete.
    var missesBeforeOut = FieldTestSettings.defaultMissesBeforeOut(.yoyo)
}

/// What to test and who is taking it, opened with the last test the coach ran.
struct FieldTestSetupView: View {
    /// Set when the screen stands on its own, over the generator.
    var onClose: (() -> Void)?
    /// The only athletes to have in at first; everyone when empty.
    private let only: Set<UUID>

    @ObservedObject private var sound = SoundManager.shared
    @ObservedObject private var storage = StorageManager.shared
    @AppStorage("fieldTestClassicYoYo") private var classicYoYo = true
    @State private var settings: FieldTestSettings
    @State private var family: FieldTestFamily
    /// The variant last picked in each family, so switching back and forth keeps both.
    @State private var variants: [FieldTestFamily: FieldTestKind]
    @State private var athletes: [Athlete] = []
    @State private var selected: Set<UUID> = []
    /// Everyone already on the roster when the screen first loaded; anyone added after joins the selection.
    @State private var known: Set<UUID> = []
    @State private var session: FieldTestSessionLaunch?
    @State private var preview: FieldTestAudioController?
    @State private var previewTask: Task<Void, Never>?
    @State private var toast: String?

    /// `startingWith` opens on that test in place of the last one run.
    init(startingWith kind: FieldTestKind? = nil, only ids: Set<UUID> = [], onClose: (() -> Void)? = nil) {
        self.onClose = onClose
        self.only = ids
        let settings = StorageManager.shared.loadFieldTestSettings()
        _settings = State(initialValue: settings)
        let open = kind ?? settings.lastKind
        _family = State(initialValue: open.family)
        _variants = State(initialValue: [
            .yoyo: open.family == .yoyo ? open : .yoyoIR1,
            .intermittentFitness: open.family == .intermittentFitness ? open : .ift28m,
            .shuttleBeep: open.family == .shuttleBeep ? open : .srbt28m
        ])
    }

    private var kind: FieldTestKind { variants[family] ?? .yoyoIR1 }
    private var variantsInFamily: [FieldTestKind] { FieldTestKind.allCases.filter { $0.family == family } }
    private var test: FieldTestProtocol { .of(kind) }
    private var participants: [Athlete] { athletes.filter { selected.contains($0.id) } }

    var body: some View {
        ZStack {
            DS.Colors.bg.ignoresSafeArea()
            CoachingColumns {
                DSSegmentedPicker(selection: $family, options: FieldTestFamily.allCases, accent: FieldTestLook.accent) {
                    $0.labelKey.localized
                }
                .accessibilityIdentifier("field_test_family_picker")

                variantSection
                optionsRow
                ruleSection
                DisclosureGroup {
                    Text("field_audio_check_detail".localized)
                        .font(.subheadline).foregroundStyle(DS.Colors.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                } label: {
                    Label("field_audio_check".localized, systemImage: "speaker.wave.2")
                        .font(.subheadline.weight(.medium))
                }
                .tint(FieldTestLook.ink)
                .accessibilityIdentifier("field_audio_check")
            } roster: {
                participantsCard
            }
            .accessibilityIdentifier("field_test_setup_scroll")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if sound.volume == 0 { ToolMutedWarning() }
                startBar
            }
            .background(DS.Colors.bg)
        }
        .navigationTitle("field_test_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(DS.Colors.bg, for: .navigationBar)
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("field_test_close".localized)
                    .accessibilityIdentifier("field_test_setup_close")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                toolbar
            }
        }
        .fullScreenCover(item: $session, onDismiss: {
            // Sent from the generator for one athlete: the sitting over, go straight back to it.
            if let onClose {
                onClose()
            } else {
                reloadAthletes()
            }
        }) { launch in
            FieldTestSessionView(launch: launch, returnsToGenerator: onClose != nil) { results in
                storage.addFieldTestResults(results)
            }
        }
        .onAppear(perform: reloadAthletes)
        .onDisappear { stopPreview() }
        .onChange(of: kind) { _, _ in stopPreview() }
        .onChange(of: classicYoYo) { _, _ in stopPreview() }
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
            // One tile is one protocol, and a protocol is one audio track: it
            // fixes the starting speed and the steps, and the court where there is a choice.
            // Two columns for four, three for the seven beep tests, so the
            // athletes below stay on the first screen.
            let columns = variantsInFamily.count == 4
                ? Array(repeating: GridItem(.flexible(), spacing: DS.Space.sm), count: 2)
                : [GridItem(.adaptive(minimum: 100), spacing: DS.Space.sm)]
            LazyVGrid(columns: columns, spacing: DS.Space.sm) {
                ForEach(variantsInFamily) { variant in
                    DSPresetTile(title: variant.shortNameKey.localized, isSelected: variant == kind) {
                        variants[family] = variant
                    }
                    .accessibilityIdentifier("field_test_variant_\(variant.rawValue)")
                }
            }
            FieldCourseDiagram(test: test)
                .accessibilityIdentifier("field_test_course_setup")
            if family == .yoyo {
                Picker("field_test_signal".localized, selection: $classicYoYo) {
                    Text("field_test_signal_classic".localized).tag(true)
                    Text("field_test_signal_direction".localized).tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("field_test_yoyo_signal")
            }
            Text(kind.detail(beforeOut: settings.missesBeforeOut(for: family)))
                .font(DS.Typo.cardSubtitle)
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(kind.speedLine())
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(DS.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("field_test_speeds")
        }
        .dsCard()
    }

    // MARK: Out rule

    /// How many missed lines end an athlete in this family. The manual's three
    /// warnings are the default and the coach may run it otherwise.
    private var ruleSection: some View {
        let count = settings.missesBeforeOut(for: family)
        return HStack(alignment: .center, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text("field_test_out_rule".localized)
                    .font(DS.Typo.sectionLabel)
                    .foregroundStyle(DS.Colors.textTertiary)
                Text(String(format: family.outCountKey.localized, count))
                    .font(DS.Typo.cardSubtitle)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .accessibilityIdentifier("field_test_out_count")
            }
            Spacer(minLength: DS.Space.sm)
            HStack(spacing: DS.Space.sm) {
                ruleButton("minus", "field_test_out_fewer".localized, enabled: count > FieldTestSettings.missesRange.lowerBound) {
                    setMisses(count - 1)
                }
                .accessibilityIdentifier("field_test_out_minus")
                Text("\(count)")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(minWidth: 20)
                ruleButton("plus", "field_test_out_more".localized, enabled: count < FieldTestSettings.missesRange.upperBound) {
                    setMisses(count + 1)
                }
                .accessibilityIdentifier("field_test_out_plus")
            }
        }
        .dsCard()
    }

    private func ruleButton(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled ? DS.Colors.textPrimary : DS.Colors.textHint)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(DS.Colors.field)
                )
                // A finger outdoors is not precise: the tap is taken well beyond the square.
                .padding(5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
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
                    // The order the live tiles will have, so picking here is finding there.
                    ForEach(Athlete.inTileOrder(athletes)) { athlete in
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

    @ViewBuilder private var optionsRow: some View {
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
            Menu {
                ForEach(FieldVoiceLanguage.allCases, id: \.self) { language in
                    Button {
                        stopPreview()
                        settings.voiceEnabled = true
                        settings.voiceLanguage = language
                        storage.saveFieldTestSettings(settings)
                    } label: {
                        Label(voiceLabel(language), systemImage: settings.voiceEnabled && settings.voiceLanguage == language ? "checkmark" : "waveform")
                    }
                    .accessibilityIdentifier("field_voice_" + language.rawValue)
                }
                Button {
                    stopPreview()
                    settings.voiceEnabled = false
                    storage.saveFieldTestSettings(settings)
                } label: {
                    Label("field_voice_tones".localized, systemImage: settings.voiceEnabled ? "speaker.wave.2" : "checkmark")
                }
                .accessibilityIdentifier("field_voice_tones")
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: settings.voiceEnabled ? "waveform" : "speaker.wave.2")
                    Text(settings.voiceEnabled ? (voiceCode == "zh" ? "普通话" : "English") : "field_voice_tones".localized)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(DS.Colors.textPrimary)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(DS.Colors.field, in: RoundedRectangle(cornerRadius: DS.Radius.md))
            }
            .accessibilityLabel("field_voice_language".localized)
            .accessibilityValue(settings.voiceEnabled ? voiceLabel(settings.voiceLanguage) : "field_voice_tones".localized)
            .accessibilityIdentifier("field_test_voice_toggle")
        }
        .padding(.horizontal, DS.Space.xs)
        Button {
            if preview != nil { stopPreview() } else { playPreview() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: preview == nil ? "play.circle.fill" : "stop.circle.fill")
                    .font(.title3)
                Text((preview == nil ? "field_preview" : "field_preview_stop").localized)
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 6)
                Text((settings.voiceEnabled ? "field_preview_count" : "field_voice_tones").localized)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .foregroundStyle(FieldTestLook.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.md))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("field_preview")
    }

    private var voiceCode: String {
        settings.voiceLanguage.resolved(appLanguage: LocalizationManager.shared.locale.language.languageCode?.identifier ?? "en")
    }

    private func voiceLabel(_ language: FieldVoiceLanguage) -> String {
        switch language {
        case .app: return "field_voice_app".localized
        case .mandarin: return "普通话"
        case .english: return "English"
        }
    }

    private func playPreview() {
        let player = FieldTestAudioController(test: .of(kind), language: voiceCode, speaks: settings.voiceEnabled,
                                              classicYoYo: classicYoYo, preview: true, sound: .shared)
        preview = player
        previewTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            await player.start()
            guard !Task.isCancelled else { return }
            if !player.isAudible || player.voiceDropped {
                toast = (player.isAudible ? "field_test_live_no_voice" : "field_test_live_no_audio").localized
                if !player.isAudible { try? await Task.sleep(for: .seconds(2)) }
            }
            while !Task.isCancelled, player.isAudible, player.phase == .running, player.currentTime < 1 {
                try? await Task.sleep(for: .milliseconds(80))
            }
            if preview === player { stopPreview() }
        }
    }

    private func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        preview?.stop()
        preview = nil
        toast = nil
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
                        .fill(participants.isEmpty || sound.volume == 0 ? DS.Colors.card : DS.Colors.textPrimary)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .stroke(participants.isEmpty || sound.volume == 0 ? DS.Colors.borderLight : Color.white.opacity(0.20), lineWidth: 1)
                )
                .foregroundStyle(participants.isEmpty || sound.volume == 0 ? DS.Colors.textTertiary : DS.Colors.bg)
                .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle())
        .disabled(participants.isEmpty || sound.volume == 0)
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
        // Sent from the generator, it is the one athlete sent for.
        if known.isEmpty, !only.isEmpty {
            selected = only
        } else {
            for athlete in athletes where !known.contains(athlete.id) { selected.insert(athlete.id) }
        }
        known = Set(athletes.map(\.id))
        selected = selected.filter { id in athletes.contains { $0.id == id } }
    }

    private func start() {
        guard !participants.isEmpty, sound.volume > 0 else { return }
        stopPreview()
        var next = settings
        next.lastKind = kind
        settings = next
        StorageManager.shared.saveFieldTestSettings(next)
        session = FieldTestSessionLaunch(kind: kind, athletes: participants, speaks: settings.voiceEnabled,
                                         language: voiceCode, classicYoYo: classicYoYo,
                                         missesBeforeOut: settings.missesBeforeOut(for: family))
    }

    /// The coach's rule for this family, kept from sitting to sitting.
    private func setMisses(_ count: Int) {
        var next = settings
        next.missesBeforeOut[family.rawValue] = FieldTestSettings.clampMisses(count)
        settings = next
        StorageManager.shared.saveFieldTestSettings(next)
    }
}
