import SwiftUI

// MARK: - HIT generator

/// A prescription, the speed it asks of each athlete, and lanes that keep a squad
/// together — then straight into the interval training that already runs it.
struct HITGeneratorView: View {
    private static let startTemplate = "N-PSI 15:15"

    /// The athletes of a test the coach arrives from; everyone when empty.
    var preselected: Set<UUID> = []
    /// A line at the top on where these athletes and their speeds come from.
    var banner: String?
    var measuredSpeed: HITMarker?
    /// Set when the generator stands on its own, over a test.
    var onClose: (() -> Void)?

    @State private var athletes: [Athlete] = []
    @State private var selected: Set<UUID> = []
    @State private var didLoad = false
    /// Everyone on the roster at the last load; anyone added since joins the selection.
    @State private var known: Set<UUID> = []
    @State private var category = "N-PSI"
    @State private var templateID = HITGeneratorView.startTemplate
    @State private var method: HITMethod = .ift
    @State private var intensity: Double = 95
    @State private var reps = 8
    @State private var sets = 2
    @State private var setRestSeconds = 180
    @State private var restSeconds: Double = 15
    @State private var shuttles = 1
    @State private var startSound = SoundType.coachStart
    @State private var restSound = SoundType.coachRest
    @State private var endSound = SoundType.coachFinish
    @State private var courseExpanded = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var startLoss: Double = 0
    @State private var turnLoss: Double = 1
    /// How far an athlete may sit from the lane's distance, in percent.
    @State private var allowedDiff: Double = 7.5
    @State private var editor: AthleteEditorMode?
    @State private var trainingToStart: IntervalTraining?
    @State private var testToRun: HITTestRun?

    private var template: HITTemplate { HITLibrary.all.first { $0.id == templateID } ?? HITLibrary.all[0] }
    private var pool: [Athlete] { athletes.filter { selected.contains($0.id) } }

    private var plan: (plans: [HITAthletePlan], missing: [UUID]) {
        HITEngine.plans(athletes: pool.map { (id: $0.id, markers: $0.markers) }, method: method, intensityPercent: intensity,
                        workSeconds: template.workSeconds, shuttles: shuttles, startLoss: startLoss, turnLoss: turnLoss)
    }

    private var lanes: [HITGroup] { HITEngine.groups(for: plan.plans, allowedDiff: allowedDiff / 100) }

    var body: some View {
        ZStack {
            DS.Colors.bg.ignoresSafeArea()
            CoachingColumns {
                if let banner {
                    bannerCard(banner)
                }
                templateCard
                doseCard
                courseCard
            } roster: {
                lanesCard
                athletesCard
            }
            .accessibilityIdentifier("hit_generator_scroll")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { generateBar }
        .navigationTitle("hit_generator_title".localized)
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
                    .accessibilityIdentifier("hit_close")
                }
            }
        }
        .fullScreenCover(item: $editor, onDismiss: reload) { mode in
            AthleteEditorSheet(mode: mode, existing: athletes)
        }
        .fullScreenCover(item: $testToRun, onDismiss: reload) { run in
            // Back from the test, the speed it measured is in the roster.
            NavigationStack {
                FieldTestSetupView(startingWith: run.kind, only: [run.athlete.id]) { testToRun = nil }
            }
        }
        .fullScreenCover(item: $trainingToStart) { training in
            IntervalTrainingView(training: training)
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            reload()
            if measuredSpeed == .mas || (measuredSpeed == nil && !pool.isEmpty &&
                pool.allSatisfy({ $0.vift == nil }) && pool.contains(where: { $0.mas != nil })) {
                method = .mas
            }
            adopt(template)
        }
    }

    // MARK: Banner

    private func bannerCard(_ text: String) -> some View {
        HStack(alignment: .top, spacing: DS.Space.sm) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 15))
                .foregroundStyle(DS.Colors.hitInk)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DS.Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(DS.Colors.cardHover)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hit_fresh_banner")
    }

    // MARK: Athletes

    private var athletesCard: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("hit_athletes".localized)
                    .font(DS.Typo.cardTitle)
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("\(pool.count)")
                    .font(DS.Typo.timerSmall)
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.hitInk)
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
                    .accessibilityIdentifier("hit_select_all")
                }
            }
            if athletes.isEmpty {
                Text("hit_no_athletes".localized)
                    .font(DS.Typo.cardSubtitle)
                    .foregroundStyle(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: DS.Space.sm)], spacing: DS.Space.sm) {
                    // Jersey order, as on the test screens. Under each name the
                    // speed this prescription runs on, and how old it is.
                    ForEach(Athlete.inTileOrder(athletes)) { athlete in
                        DSPresetTile(title: athlete.label, isSelected: selected.contains(athlete.id),
                                     subtitle: FieldTestLook.measured(markerShown, of: athlete)) {
                            if selected.contains(athlete.id) { selected.remove(athlete.id) } else { selected.insert(athlete.id) }
                        }
                        .accessibilityIdentifier("hit_athlete_\(athlete.name)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    // MARK: Template

    private var templateCard: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(spacing: DS.Space.md) {
                Text("hit_template".localized).font(.headline)
                Spacer(minLength: 0)
                categoryMenu
            }
            let count = HITLibrary.templates(in: category).count
            let short = HITLibrary.templates(in: category).allSatisfy { $0.workSeconds < 60 && $0.defaultRestSeconds < 60 }
            let across = typeSize.isAccessibilitySize ? 1 : (short && count == 4 && typeSize <= .large ? 4 : 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: across), spacing: 6) {
                ForEach(HITLibrary.templates(in: category)) { option in
                    DSPresetTile(
                        title: HITPlanBuilder.workRestLabel(workSeconds: option.workSeconds, restSeconds: option.defaultRestSeconds),
                        isSelected: option.id == templateID, height: 44
                    ) {
                        templateID = option.id
                        adopt(option)
                    }
                    .accessibilityIdentifier("hit_template_\(option.id)")
                }
            }
            Text(templateSummary)
                .font(.footnote)
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("hit_template_summary")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private var categoryMenu: some View {
        Menu {
            ForEach(HITLibrary.categories, id: \.self) { code in
                Button(HITPlanBuilder.categoryName(code)) { switchCategory(code) }
            }
        } label: {
            HStack(spacing: DS.Space.xs) {
                Text(HITPlanBuilder.categoryName(category))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(DS.Colors.textPrimary)
            .padding(.horizontal, DS.Space.md)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(DS.Colors.field)
            )
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("hit_category_menu")
    }

    private var templateSummary: String {
        let volume = String(format: "hit_template_summary".localized, HITPlanBuilder.describe(template.volume),
                            HITPlanBuilder.describe(template.sets, unit: "sets"), HITPlanBuilder.describe(template.restBetweenSets))
        guard let guide = template.restGuide else { return volume }
        return volume + " · " + "hit_rest".localized + " " + HITPlanBuilder.describe(guide)
    }

    // MARK: Dose

    private var doseCard: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("hit_dose".localized).font(.headline)
                Spacer(minLength: DS.Space.sm)
                Text("hit_run_target".localized(with: HITPlanBuilder.clock(template.workSeconds)))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(DS.Colors.hitInk)
                    .accessibilityIdentifier("hit_run_target")
            }
            if template.methods.count > 1 {
                DSSegmentedPicker(selection: methodBinding, options: template.methods, accent: DS.Colors.hit) {
                    markerName($0)
                }
                .accessibilityIdentifier("hit_method_picker")
            }
            intensitySlider
            PlanControlGrid {
                HITStepper(key: "hit_reps", value: String(reps), canStepDown: reps > 1, canStepUp: reps < 200,
                           stepDown: { reps -= 1 }, stepUp: { reps += 1 })
                HITStepper(key: "hit_sets", value: String(sets), canStepDown: sets > 1, canStepUp: sets < 30,
                           stepDown: { sets -= 1 }, stepUp: { sets += 1 })
                HITStepper(key: "hit_rest", value: reps > 1 ? HITPlanBuilder.clock(restSeconds) : "—",
                           canStepDown: reps > 1 && restSeconds > 0.5, canStepUp: reps > 1 && restSeconds < 3600,
                           stepDown: { restSeconds = max(0.5, restSeconds - (restSeconds <= 60 ? 0.5 : 5)) },
                           stepUp: { restSeconds = min(3600, restSeconds + (restSeconds < 60 ? 0.5 : 5)) })
                HITStepper(key: "hit_set_rest", value: sets > 1 ? HITPlanBuilder.clock(Double(setRestSeconds)) : "—",
                           canStepDown: sets > 1 && setRestSeconds > 0, canStepUp: sets > 1 && setRestSeconds < 1800,
                           stepDown: { setRestSeconds = max(0, setRestSeconds - 15) },
                           stepUp: { setRestSeconds = min(1800, setRestSeconds + 15) })
            }
            if reps > 1, template.restKind == .active, let rest = activeRest {
                Text("hit_active_rest".localized(with: HITPlanBuilder.number(rest.from), HITPlanBuilder.number(rest.to),
                                                 markerName(activeRestMethod)))
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Text(totalText)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("hit_total")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private var activeRestMethod: HITMethod {
        method == .ift && template.restIFT != nil || template.restMAS == nil ? .ift : .mas
    }

    private var activeRest: HITDose? { activeRestMethod == .ift ? template.restIFT : template.restMAS }

    private var courseCard: some View {
        VStack(spacing: DS.Space.sm) {
            DisclosureGroup(isExpanded: $courseExpanded) {
                VStack(spacing: DS.Space.sm) {
                    HITStepper(key: "hit_shuttles", value: String(shuttles), canStepDown: shuttles > 1, canStepUp: shuttles < 10,
                               stepDown: { shuttles -= 1 }, stepUp: { shuttles += 1 })
                    PlanControlGrid {
                        HITStepper(key: "hit_start_loss", value: HITPlanBuilder.number(startLoss) + " s",
                                   canStepDown: startLoss > 0, canStepUp: startLoss < 5,
                                   stepDown: { startLoss -= 0.5 }, stepUp: { startLoss += 0.5 })
                        HITStepper(key: "hit_turn_loss", value: shuttles > 1 ? HITPlanBuilder.number(turnLoss) + " s" : "—",
                                   canStepDown: shuttles > 1 && turnLoss > 0, canStepUp: shuttles > 1 && turnLoss < 3,
                                   stepDown: { turnLoss -= 0.5 }, stepUp: { turnLoss += 0.5 })
                    }
                }
            } label: {
                HStack {
                    Text("hit_course".localized).font(.subheadline.weight(.medium))
                    Spacer()
                    Text(shuttles == 1 ? "hit_shuttles_straight".localized : "hit_course_legs".localized(with: shuttles, shuttles - 1))
                        .foregroundStyle(DS.Colors.textSecondary).font(.subheadline)
                }
                .frame(minHeight: 44)
            }
            .tint(DS.Colors.hitInk)
            Divider()
            TrainingSoundSetMenu(start: $startSound, middle: $restSound, finish: $endSound)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private var methodBinding: Binding<HITMethod> {
        Binding(get: { method }, set: { chosen in
            method = chosen
            // The lower bound of the range is the cautious place to start.
            if let dose = template.dose(for: chosen) { intensity = dose.from }
        })
    }

    private var intensitySlider: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                Text("hit_intensity".localized)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer(minLength: DS.Space.sm)
                Text(HITPlanBuilder.number(intensity))
                    .font(.system(size: 27, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.hitInk)
                    .accessibilityIdentifier("hit_intensity_value")
                Text(markerName(method))
                    .accessibilityIdentifier("hit_selected_method")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            if let dose = template.dose(for: method) {
                Slider(value: $intensity, in: dose.from...dose.to, step: 0.5) {
                    Text("hit_intensity".localized)
                }
                .tint(DS.Colors.hitInk)
                .accessibilityIdentifier("hit_intensity_slider")
                Text("hit_intensity_range".localized(with: HITPlanBuilder.number(dose.from), HITPlanBuilder.number(dose.to)))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(DS.Colors.textSecondary)
            }
        }
    }

    private var totalText: String {
        let work = template.workSeconds * Double(reps * sets)
        let rest = restSeconds * Double((reps - 1) * sets) + Double((sets - 1) * setRestSeconds)
        return "hit_total_format".localized(with: reps * sets, HITPlanBuilder.clock(work), HITPlanBuilder.clock(work + rest))
    }

    // MARK: Lanes

    private var lanesCard: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("hit_lanes".localized)
                    .font(DS.Typo.cardTitle)
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("\(lanes.count)")
                    .font(DS.Typo.timerSmall)
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.hitInk)
                    .accessibilityIdentifier("hit_lane_count")
                Spacer(minLength: DS.Space.sm)
                Text("hit_allowed_diff".localized + " " + HITPlanBuilder.number(allowedDiff) + "%")
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Slider(value: $allowedDiff, in: 2.5...15, step: 0.5) {
                Text("hit_allowed_diff".localized)
            }
            .tint(DS.Colors.hitInk)
            .accessibilityIdentifier("hit_allowed_diff_slider")

            ForEach(plan.missing.compactMap { id in athletes.first { $0.id == id } }) { athlete in
                missingRow(athlete)
            }
            ForEach(lanes) { lane in
                laneRow(lane)
            }
            if lanes.isEmpty, !plan.plans.isEmpty || plan.missing.isEmpty {
                Text((plan.plans.isEmpty ? "hit_no_lanes" : "hit_invalid_distance").localized)
                    .font(DS.Typo.cardSubtitle)
                    .foregroundStyle(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("hit_lanes_note".localized)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text(HITLibrary.attribution)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colors.textHint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private func missingRow(_ athlete: Athlete) -> some View {
        let missing = athlete.markers.missing(for: method) ?? .mas
        // Not combined: the two buttons stay each their own element.
        return HStack(spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 14))
                    .foregroundStyle(DS.Colors.warning)
                Text(athlete.label + " " + String(format: "hit_missing".localized, missing.title))
                    .font(.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: DS.Space.sm)
            // Measuring it beats typing a guess: the field test is a tap away.
            if let run = HITTestRun(measuring: missing, athlete: athlete) {
                Button {
                    testToRun = run
                } label: {
                    Text("hit_test_instead".localized)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .padding(.horizontal, DS.Space.md)
                        .frame(minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .fill(DS.Colors.field)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hit_test_\(athlete.name)")
            }
            Button {
                editor = .edit(athlete)
            } label: {
                Text("hit_enter".localized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .padding(.horizontal, DS.Space.md)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .fill(DS.Colors.field)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hit_enter_\(athlete.name)")
        }
    }

    private func laneRow(_ lane: HITGroup) -> some View {
        let index = HITGroup.letters.firstIndex(of: String(lane.letter.prefix(1))) ?? 0
        let color = Color(hex: GroupColor.allCases[index % GroupColor.allCases.count].rawValue) ?? .white
        let within = lane.maxDeviation <= allowedDiff / 100 + 1e-9
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            Rectangle().fill(DS.Colors.borderLight).frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(String(format: "hit_lane_title".localized, lane.letter, lane.members.count))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer(minLength: DS.Space.sm)
                Text(String(format: "hit_lane_distance".localized, lane.target))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textPrimary)
            }
            Text(membersLine(lane))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(minLength: 0)
                Text("hit_max_deviation".localized(with: HITPlanBuilder.number((lane.maxDeviation * 1000).rounded() / 10)) + "%")
                    .font(DS.Typo.meta)
                    .foregroundStyle(within ? DS.Colors.textSecondary : DS.Colors.warning)
            }
        }
        .padding(.vertical, DS.Space.sm + 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hit_lane_\(lane.letter)")
    }

    /// "王强 98 · 李明 95 (−3%)" — each athlete's own distance, and how far it sits from the lane's.
    private func membersLine(_ lane: HITGroup) -> String {
        lane.members.compactMap { member -> String? in
            guard let athlete = pool.first(where: { $0.id == member.athleteID }) else { return nil }
            let deviation = member.deviation(from: lane.target) * 100
            let signed = FieldTestLook.signed(deviation)
            return deviation == 0 ? "\(athlete.label) \(member.distance)" : "\(athlete.label) \(member.distance) (\(signed)%)"
        }
        .joined(separator: " · ")
    }

    // MARK: Generate

    private var generateBar: some View {
        Button(action: generate) {
            Text(lanes.count == 1 ? "hit_generate_one".localized : String(format: "hit_generate".localized, lanes.count))
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(lanes.isEmpty ? DS.Colors.card : DS.Colors.textPrimary)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .stroke(lanes.isEmpty ? DS.Colors.borderLight : Color.white.opacity(0.20), lineWidth: 1)
                )
                .foregroundStyle(lanes.isEmpty ? DS.Colors.textTertiary : DS.Colors.bg)
                .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle())
        .disabled(lanes.isEmpty)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DS.Space.page)
        .padding(.vertical, DS.Space.md)
        .background(DS.Colors.bg)
        .accessibilityIdentifier("hit_generate_button")
    }

    private func generate() {
        let names = Dictionary(pool.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
        var training = HITPlanBuilder.training(lanes: lanes, template: template, names: names, reps: reps, sets: sets,
                                               setRestSeconds: Double(setRestSeconds), restSeconds: restSeconds, shuttles: shuttles)
        for index in training.groups.indices {
            training.groups[index].startSound = startSound
            training.groups[index].restSound = restSound
            training.groups[index].endSound = endSound
        }
        // Kept with the interval plans, so it can be run again from there.
        if let data = try? JSONEncoder().encode(training) {
            StorageManager.shared.upsertPlan(name: training.name, trainingType: .intervalTraining, configData: data)
        }
        trainingToStart = training
    }

    // MARK: Actions

    /// "% MAS" is written against MAS; "VIFT" is what the workbook calls IFT.
    private func markerName(_ method: HITMethod) -> String {
        switch method {
        case .mas: return "% " + "hit_marker_mas".localized
        case .ift: return "% " + "hit_marker_vift".localized
        case .asr: return "% " + "hit_marker_asr".localized
        }
    }

    /// The one speed of the method's that each athlete is shown with: for the
    /// reserve it is the sprint speed, the one most often missing.
    private var markerShown: HITMarker {
        switch method {
        case .mas: return .mas
        case .ift: return .vift
        case .asr: return .mss
        }
    }

    private func reload() {
        athletes = StorageManager.shared.loadAthletes()
        let ids = Set(athletes.map(\.id))
        if known.isEmpty {
            // The whole squad is in until someone is taken out — unless the
            // coach arrived with the athletes of a test, who are the ones in.
            selected = preselected.isEmpty ? ids : preselected.intersection(ids)
        } else {
            for athlete in athletes where !known.contains(athlete.id) { selected.insert(athlete.id) }
        }
        known = ids
        selected = selected.intersection(ids)
    }

    private func toggleEveryone() {
        selected = selected.count == athletes.count ? [] : Set(athletes.map(\.id))
    }

    private func switchCategory(_ code: String) {
        guard let first = HITLibrary.templates(in: code).first else { return }
        category = code
        templateID = first.id
        adopt(first)
    }

    /// A template comes with its own dose: its lowest intensity, and as many
    /// repetitions, sets and as much rest as its shortest volume holds.
    private func adopt(_ template: HITTemplate) {
        if !template.methods.contains(method), let first = template.methods.first {
            method = template.methods.contains(.ift) ? .ift : first
        }
        if let dose = template.dose(for: method) { intensity = dose.from }
        reps = template.defaultReps
        sets = template.defaultSets
        setRestSeconds = Int(template.defaultSetRest)
        restSeconds = template.defaultRestSeconds
    }
}

/// A field test the generator sends an athlete off to, for the speed it is missing.
private struct HITTestRun: Identifiable {
    let athlete: Athlete
    let kind: FieldTestKind
    var id: UUID { athlete.id }

    /// The beep test measures the MAS, the 30-15 the VIFT — both on the 28 m
    /// basketball court. A sprint speed has no test here.
    init?(measuring marker: HITMarker, athlete: Athlete) {
        switch marker {
        case .mas: kind = .srbt28m
        case .vift: kind = .ift28m
        case .mss: return nil
        }
        self.athlete = athlete
    }
}

private struct HITStepper: View {
    let key: String
    let value: String
    let canStepDown, canStepUp: Bool
    let stepDown, stepUp: () -> Void

    var body: some View {
        PlanControl(title: key.localized) {
            HStack(spacing: 0) {
                button(symbol: "minus", enabled: canStepDown, action: stepDown)
                Text(value)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(canStepUp || canStepDown ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier(key + "_value")
                button(symbol: "plus", enabled: canStepUp, action: stepUp)
            }
            .frame(maxWidth: 214)
        }
        .accessibilityElement(children: .contain)
    }

    private func button(symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(enabled ? DS.Colors.hitInk : DS.Colors.textHint)
                .frame(width: 32, height: 32)
                .background(DS.Colors.card, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel((symbol == "plus" ? "hit_increase" : "hit_decrease").localized + " " + key.localized)
        .accessibilityValue(value)
        .accessibilityIdentifier(key + "_" + symbol)
    }
}
