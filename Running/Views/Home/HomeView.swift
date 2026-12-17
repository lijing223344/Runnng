import SwiftUI

struct HomeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var localization = LocalizationManager.shared
    @ObservedObject private var storage = StorageManager.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedTab: HomeTab = .training
    @State private var recentPlans: [SavedPlan] = []
    @State private var weekSessions = 0
    @State private var weekSeconds: TimeInterval = 0
    @State private var lastSessionDate: Date?

    private enum HomeTab { case training, history, settings }

    // Dates follow the interface language, not the device region, so an
    // English session does not show a Chinese date line.
    private var displayLocale: Locale { localization.locale }

    var body: some View {
        NavigationStack {
            ZStack {
                DS.Colors.bg.ignoresSafeArea()

                VStack(spacing: 0) {
                    Group {
                        switch selectedTab {
                        case .training: trainingContent
                        case .history:  HistoryView()
                        case .settings: SettingsView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(selectedTab)
                    .transition(.opacity)
                    .animation(reduceMotion ? nil : DS.Motion.curve, value: selectedTab)

                    bottomNav
                }
            }
            .navigationBarHidden(true)
        }
        .onChange(of: storage.recordsRevision) { _, _ in refreshDashboard() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshDashboard()
                if storage.watchPending != nil { PhoneConnectivityManager.shared.syncPlansToWatch() }
            }
        }
    }

    // MARK: - Training Tab

    private var trainingContent: some View {
        GeometryReader { proxy in
            let wide = DSLayout.isWide(proxy.size.width) && !typeSize.isAccessibilitySize
            let roomy = wide && proxy.size.height >= 900
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: wide ? 22 : 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            title.fixedSize()
                            Spacer(minLength: DS.Space.md)
                            today
                        }
                        VStack(alignment: .leading) {
                            title.fixedSize(horizontal: false, vertical: true)
                            today
                        }
                    }
                    weekBand
                        .dynamicTypeSize(roomy ? .xLarge ... .accessibility5 : .xSmall ... .accessibility5)
                    if storage.watchPending != nil, let plan = storage.watchDraft {
                        Label("watch_queued".localized + " · " + plan.name, systemImage: "applewatch")
                            .font(.subheadline)
                            .foregroundStyle(DS.Colors.textSecondary)
                            .accessibilityIdentifier("watch_pending_plan")
                    }
                    let tools = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
                    tools {
                        toolLink("quick_timer", symbol: "timer", ink: DS.Colors.intervalInk) { QuickIntervalView() }
                        toolLink("metronome", symbol: "metronome.fill", ink: DS.Colors.model400Ink) { MetronomeView() }
                    }
                    .padding(.vertical, roomy ? 5 : 0)
                    if !recentPlans.isEmpty {
                        VStack(alignment: .leading, spacing: DS.Space.sm) {
                            sectionTitle("recent_plans".localized)
                            entryPanel {
                                ForEach(recentPlans) { plan in
                                    if plan.id != recentPlans.first?.id { rowDivider }
                                    recentRow(plan)
                                }
                            }
                        }
                    }
                    let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 22))
                                      : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    layout {
                        VStack(alignment: .leading, spacing: DS.Space.sm) {
                            sectionTitle("training_items".localized)
                            entriesPanel
                        }
                        VStack(alignment: .leading, spacing: DS.Space.sm) {
                            sectionTitle("field_test_home_section".localized)
                            testEntriesPanel
                        }
                    }
                    .environment(\.wideTrainingMenu, wide)
                    .environment(\.roomyTrainingMenu, roomy)
                    .dynamicTypeSize(roomy ? .xLarge ... .accessibility5 : .xSmall ... .accessibility5)
                }
                .frame(maxWidth: 1060)
                .padding(.horizontal, wide ? 32 : 18)
                .padding(.top, wide ? 32 : 10)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear(perform: refreshDashboard)
    }

    private var title: some View {
        Text("app_name".localized)
            .font(.title.bold())
            .foregroundStyle(DS.Colors.textPrimary)
    }

    private var today: some View {
        Text(Date.now.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(displayLocale)))
            .font(.subheadline)
            .foregroundStyle(DS.Colors.textSecondary)
            .fixedSize()
    }

    private func sectionTitle(_ label: String) -> some View {
        Text(label)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(DS.Colors.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - This week (the screen's one moment: real figures)

    private var weekBand: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(alignment: .top, spacing: 0) {
                figureColumn(
                    value: "\(weekSessions)",
                    label: "home_week_sessions".localized
                )
                columnDivider
                figureColumn(
                    value: formatDuration(weekSeconds),
                    label: "home_week_time".localized
                )
                .padding(.leading, DS.Space.md)
                columnDivider
                figureColumn(
                    value: lastSessionDate.map {
                        $0.formatted(.dateTime.month(.defaultDigits).day().locale(displayLocale))
                    } ?? "no_records".localized,
                    label: "last_session".localized
                )
                .padding(.leading, DS.Space.md)
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .padding(.vertical, DS.Space.md)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(DS.Colors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .stroke(DS.Colors.borderLight, lineWidth: 1)
        )
    }

    private func figureColumn(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(value)
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(DS.Colors.textPrimary)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var columnDivider: some View {
        Rectangle()
            .fill(DS.Colors.divider)
            .frame(width: 1, height: 34)
            .padding(.top, DS.Space.xxs)
    }

    private func recentRow(_ plan: SavedPlan) -> some View {
        let pace = plan.trainingType == .paceRun
        let type = plan.trainingType.rawValue.localized
        let used = plan.lastUsedAt.formatted(.dateTime.month(.defaultDigits).day().hour().minute().locale(displayLocale))
        return entryRow(
            icon: pace ? "figure.run" : "repeat",
            title: plan.name.isEmpty ? type : plan.name,
            subtitle: plan.name.isEmpty || plan.name == type ? used : type + " · " + used,
            accent: pace ? DS.Colors.paceRunInk : DS.Colors.intervalInk,
            accessibilityID: "home_recent_\(plan.trainingType.rawValue)",
            destination: pace ? AnyView(PaceRunSetupView(recentPlanID: plan.id))
                              : AnyView(IntervalTrainingSetupView(recentPlanID: plan.id))
        )
    }

    // MARK: - Entries

    private func toolLink<Destination: View>(_ key: String, symbol: String, ink: Color,
                                              @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination()) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(ink)
                Text(key.localized).font(.subheadline.bold()).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(DS.Colors.textSecondary)
            }
            .foregroundStyle(DS.Colors.textPrimary)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 54)
            .trainingCardContainer()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home_" + key)
    }

    private var entriesPanel: some View {
        entryPanel {
            entryRow(
                icon: "figure.run",
                title: "pace_run".localized,
                subtitle: "pace_run_desc".localized,
                accent: DS.Colors.paceRunInk,
                accessibilityID: "pace_manage_button",
                destination: AnyView(PaceRunSetupView())
            )
            rowDivider
            entryRow(
                icon: "repeat",
                title: "interval_training".localized,
                subtitle: "interval_training_desc".localized,
                accent: DS.Colors.intervalInk,
                accessibilityID: "interval_manage_button",
                destination: AnyView(IntervalTrainingSetupView())
            )
            rowDivider
            entryRow(
                icon: "gauge.with.needle",
                title: "model_400_title".localized,
                subtitle: "model_400_home_desc".localized,
                accent: DS.Colors.model400Ink,
                accessibilityID: "model_400_open_button",
                destination: AnyView(FourHundredModelGeneratorView())
            )
            rowDivider
            entryRow(
                icon: "ruler",
                title: "mini_hurdle_title".localized,
                subtitle: "mini_hurdle_home_desc".localized,
                accent: DS.Colors.miniHurdleInk,
                accessibilityID: "mini_hurdle_open_button",
                destination: AnyView(MiniHurdleSpacingView())
            )
        }
    }

    // MARK: Tests & programming

    private var testEntriesPanel: some View {
        entryPanel {
            entryRow(
                icon: "stopwatch",
                title: "field_test_title".localized,
                subtitle: "field_test_home_desc".localized,
                accent: DS.Colors.fieldTestInk,
                accessibilityID: "field_test_open_button",
                destination: AnyView(FieldTestSetupView())
            )
            rowDivider
            entryRow(
                icon: "bolt",
                title: "hit_generator_title".localized,
                subtitle: "hit_generator_home_desc".localized,
                accent: DS.Colors.hitInk,
                accessibilityID: "hit_generator_open_button",
                destination: AnyView(HITGeneratorView())
            )
            rowDivider
            entryRow(
                icon: "person.2",
                title: "athlete_roster_title".localized,
                subtitle: "athlete_roster_home_desc".localized,
                accent: DS.Colors.athleteInk,
                accessibilityID: "athlete_roster_open_button",
                destination: AnyView(AthleteRosterView())
            )
            rowDivider
            entryRow(
                icon: "list.clipboard",
                title: "field_test_history_title".localized,
                subtitle: "home_test_history_detail".localized,
                accent: DS.Colors.fieldTestInk,
                accessibilityID: "field_test_history_open_button",
                destination: AnyView(FieldTestHistoryView())
            )
        }
    }

    private func entryPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(DS.Colors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .stroke(DS.Colors.borderLight, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(DS.Colors.divider)
            .frame(height: 1)
            .padding(.leading, 62)
    }

    private func entryRow(
        icon: String,
        title: String,
        subtitle: String,
        accent: Color,
        accessibilityID: String,
        destination: AnyView
    ) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: DS.Space.md) {
                Image(systemName: icon)
                    .font(.system(size: icon == "ruler" ? 16 : 18, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: DS.Space.sm)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Colors.textHint)
            }
            .padding(.horizontal, DS.Space.lg)
            .padding(.vertical, DS.Space.xs)
            .modifier(TrainingMenuRowHeight())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityID)
    }

    // MARK: - Bottom Nav

    private var bottomNav: some View {
        HStack(spacing: 0) {
            tabButton(icon: "figure.run", label: "training".localized, tab: .training, accessibilityID: "home_tab_training")
            tabButton(icon: "clock.arrow.circlepath", label: "history".localized, tab: .history, accessibilityID: "home_tab_history")
            tabButton(icon: "gearshape", label: "settings".localized, tab: .settings, accessibilityID: "home_tab_settings")
        }
        .padding(.horizontal, DS.Space.sm)
        .padding(.top, DS.Space.sm)
        .padding(.bottom, DS.Space.xxs)
        .background(
            DS.Colors.card
                .overlay(alignment: .top) {
                    Rectangle().fill(DS.Colors.divider).frame(height: 1)
                }
        )
    }

    private func tabButton(icon: String, label: String, tab: HomeTab, accessibilityID: String) -> some View {
        let active = selectedTab == tab
        return Button {
            guard selectedTab != tab else { return }
            selectedTab = tab
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(active ? DS.Colors.textPrimary : DS.Colors.textTertiary)
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(active ? DS.Colors.textPrimary : DS.Colors.textTertiary)
                DSLaneRule(color: active ? DS.Colors.paceRun : Color.clear, width: 14)
                    .padding(.top, 1)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .padding(.top, DS.Space.xxs)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(accessibilityID)
    }

    // MARK: - Data

    private func refreshDashboard() {
        recentPlans = Array(storage.loadPlans().prefix(2))
        let records = storage.loadTrainingRecords()
        let calendar = Calendar.current
        let week = calendar.dateInterval(of: .weekOfYear, for: Date())
        let inWeek = records.filter { week?.contains($0.startTime) ?? false }
        weekSessions = inWeek.count
        weekSeconds = inWeek.reduce(0) { $0 + $1.duration }
        lastSessionDate = records.map(\.startTime).max()
    }

    private func formatDuration(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }
}


private extension EnvironmentValues {
    @Entry var wideTrainingMenu = false
    @Entry var roomyTrainingMenu = false
}

private struct TrainingMenuRowHeight: ViewModifier {
    @Environment(\.wideTrainingMenu) private var wide
    @Environment(\.roomyTrainingMenu) private var roomy

    func body(content: Content) -> some View {
        content.frame(minHeight: roomy ? 106 : wide ? 86 : 52)
    }
}
