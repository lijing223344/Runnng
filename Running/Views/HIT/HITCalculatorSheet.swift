import SwiftUI

/// Three of the workbook's ways to "Calculate MAS and MSS", the ones that need
/// one watch and a tape: a time trial, one sprint, or a known MAS and one long
/// sprint. The result goes straight into the athlete's profile.
struct HITCalculatorSheet: View {
    typealias Goal = HITCalculatorEntry.Goal

    let goal: Goal
    /// Needed by the method that builds a sprint speed on a known MAS.
    let knownMAS: Double?
    let onUse: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var method = 0

    private var methods: [Method] { goal == .mas ? [.timeTrial] : [.sprint, .longSprint] }

    private enum Method { case timeTrial, sprint, longSprint }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: DS.Space.lg) {
                    if methods.count > 1 {
                        DSSegmentedPicker(selection: $method, options: Array(methods.indices), accent: DS.Colors.hit) { index in
                            title(methods[index])
                        }
                    }
                    fields(methods[min(method, methods.count - 1)])
                    hint(methods[min(method, methods.count - 1)])
                    resultCard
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
                    title: "hit_calculator_title".localized,
                    leadingTitle: "cancel".localized,
                    trailingTitle: "hit_calculator_use".localized,
                    trailingIdentifier: "hit_calculator_use",
                    trailingDisabled: result == nil
                ) {
                    dismiss()
                } trailingAction: {
                    if let result { onUse(result) }
                    dismiss()
                }
            }
        }
        .presentationDetents([.large, .medium])
        .accessibilityIdentifier("hit_calculator")
    }

    // MARK: The method's inputs

    @State private var distance = ""
    @State private var minutes = ""
    @State private var seconds = ""
    /// Method #3 takes the start off a long sprint; the workbook's own default is one second.
    @State private var startLoss = 1.0

    private func fields(_ method: Method) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            numberField("hit_distance".localized, text: $distance, unit: "field_test_unit_m".localized, identifier: "hit_calc_distance")
            HStack(spacing: DS.Space.sm) {
                if method == .timeTrial {
                    numberField("hit_minutes".localized, text: $minutes, unit: "hit_unit_min".localized, identifier: "hit_calc_minutes")
                }
                numberField("hit_seconds".localized, text: $seconds, unit: "hit_unit_sec".localized, identifier: "hit_calc_seconds")
            }
            if method == .longSprint {
                HITLossStepper(title: "hit_calc_start_loss".localized, value: $startLoss)
                if knownMAS == nil {
                    Text("hit_needs_mas".localized)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colors.warning)
                }
            }
        }
        .padding(DS.Space.lg)
        .dsCard()
    }

    private func hint(_ method: Method) -> some View {
        Text(hintKey(method).localized)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colors.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func hintKey(_ method: Method) -> String {
        switch method {
        case .timeTrial: return "hit_calc_hint_trial"
        case .sprint: return "hit_calc_hint_sprint"
        case .longSprint: return "hit_calc_hint_long"
        }
    }

    private func title(_ method: Method) -> String {
        switch method {
        case .timeTrial: return "hit_calc_trial".localized
        case .sprint: return "hit_calc_sprint".localized
        case .longSprint: return "hit_calc_long".localized
        }
    }

    private var resultCard: some View {
        let range = predictionRange
        return HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(goal == .mas ? "MAS" : "MSS")
                    .font(DS.Typo.sectionLabel)
                    .foregroundStyle(DS.Colors.textTertiary)
                if let range {
                    Text(range)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
            Spacer(minLength: DS.Space.sm)
            Text(result.map { HITPlanBuilder.number(($0 * 100).rounded() / 100) } ?? "—")
                .font(.system(size: 44, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(result == nil ? DS.Colors.textHint : DS.Colors.hitInk)
                .accessibilityIdentifier("hit_calc_result")
            Text("unit_mps".localized)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colors.textTertiary)
        }
        .padding(DS.Space.lg)
        .dsCard()
    }

    // MARK: The arithmetic

    private var entry: HITCalculatorEntry {
        HITCalculatorEntry(distance: distance, minutes: minutes, seconds: seconds, startLoss: startLoss)
    }

    private var sprint: HITCalculatorEntry.Sprint {
        methods[min(method, methods.count - 1)] == .longSprint ? .longSprint : .oneSprint
    }

    private var result: Double? { entry.speed(for: goal, sprint: sprint, knownMAS: knownMAS) }

    /// One sprint gives a range as well: the workbook widens τ from 0.65 to 0.85 s.
    private var predictionRange: String? {
        guard sprint == .oneSprint, let range = entry.sprintRange() else { return nil }
        return HITPlanBuilder.number(range.lowerBound) + " – " + HITPlanBuilder.number(range.upperBound)
    }

    // MARK: Pieces

    private func numberField(_ title: String, text: Binding<String>, unit: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(title)
                .font(DS.Typo.sectionLabel)
                .foregroundStyle(DS.Colors.textTertiary)
            HStack(spacing: DS.Space.xs) {
                TextField("0", text: text)
                    .keyboardType(.decimalPad)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(unit)
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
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
}

/// A time loss in half-second steps, from zero to three.
private struct HITLossStepper: View {
    var title: String
    @Binding var value: Double

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(DS.Colors.textTertiary)
            Spacer(minLength: DS.Space.xs)
            step("minus", enabled: value > 0) { value = max(0, value - 0.5) }
            Text(HITPlanBuilder.number(value) + " s")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(minWidth: 38)
            step("plus", enabled: value < 3) { value += 0.5 }
        }
        .frame(minHeight: 36)
    }

    private func step(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(enabled ? DS.Colors.textPrimary : DS.Colors.textHint)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(DS.Colors.field)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}
