import SwiftUI
import UIKit

// MARK: - Auto-focus UITextField wrapper

/// A UITextField wrapped for SwiftUI that calls becomeFirstResponder immediately
/// on appearance, bypassing SwiftUI's @FocusState timing issues with sheets.
private struct AutoFocusTextField: UIViewRepresentable {
    let placeholder: String
    let keyboardType: UIKeyboardType
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let tf = UITextField()
        tf.placeholder = placeholder
        // The compact iPad keypad consumes the first tap outside its popover.
        // Use the docked numeric layout so Confirm and Clear stay reachable.
        let numeric = keyboardType == .decimalPad || keyboardType == .numberPad
        tf.keyboardType = numeric && UIDevice.current.userInterfaceIdiom == .pad
            ? .numbersAndPunctuation : keyboardType
        tf.font = .systemFont(ofSize: 20, weight: .semibold)
        tf.textColor = .white
        tf.tintColor = .white
        tf.returnKeyType = .done
        tf.delegate = context.coordinator
        tf.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        // Become first responder on next run loop — fires before sheet animation ends
        DispatchQueue.main.async { tf.becomeFirstResponder() }
        return tf
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        if uiView.text != text { uiView.text = text }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: AutoFocusTextField
        init(_ parent: AutoFocusTextField) { self.parent = parent }

        @objc func textChanged(_ sender: UITextField) {
            parent.text = sender.text ?? ""
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            return true
        }
    }
}

// MARK: - Editor Sheet

private struct FloatingInputEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let placeholder: String
    let currentValue: String?
    let keyboardType: UIKeyboardType
    let confirmEnabled: (String) -> Bool
    let onConfirm: (String) -> Void

    @Binding var draft: String

    private var canConfirm: Bool {
        guard confirmEnabled(draft) else { return false }
        let input = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty { return true }
        switch keyboardType {
        case .numberPad:
            return Int(input) != nil
        case .decimalPad:
            return Double(input.replacingOccurrences(of: ",", with: "."))?.isFinite == true
        default:
            return true
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { dismiss() } label: {
                    Text("cancel".localized)
                        .frame(minWidth: 48, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("floating_input_cancel")
                Spacer()
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button {
                    onConfirm(draft)
                    dismiss()
                } label: {
                    Text("confirm".localized)
                        .frame(minWidth: 48, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .fontWeight(.semibold)
                .disabled(!canConfirm)
                .accessibilityIdentifier("floating_input_confirm")
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            if let currentValue, !currentValue.isEmpty {
                HStack {
                    Text("current_value".localized)
                        .font(.system(size: 13))
                        .foregroundStyle(DS.Colors.textSecondary)
                    Spacer()
                    Text(currentValue)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .padding(.horizontal, 20)
            }

            HStack(spacing: 8) {
                AutoFocusTextField(
                    placeholder: placeholder,
                    keyboardType: keyboardType,
                    text: $draft
                )
                .frame(height: 48)
                .accessibilityIdentifier("floating_input_textfield")
                if !draft.isEmpty {
                    Button {
                        draft = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("input_clear_value".localized)
                    .accessibilityIdentifier("floating_input_clear")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(DS.Colors.field)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .stroke(DS.Colors.fieldBorder, lineWidth: 1)
            )
            .padding(.horizontal, 20)
            .onAppear { draft = "" }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.bottom, 8)
        .background(DS.Colors.card.ignoresSafeArea())
        .presentationDetents([.height(240), .large])
        .presentationDragIndicator(.visible)
    }
}

struct FloatingTextInputField: View {
    let placeholder: String
    let title: String
    @Binding var value: String
    var width: CGFloat? = nil
    var keyboardType: UIKeyboardType = .default
    var allowEmpty: Bool = true
    var normalize: (String) -> String = { $0 }
    var accessibilityIdentifier: String? = nil

    @State private var showEditor = false
    @State private var draft = ""

    private var fieldWidth: CGFloat? { width }

    var body: some View {
        Button {
            draft = ""
            showEditor = true
        } label: {
            Text(value.isEmpty ? placeholder : value)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(value.isEmpty ? .secondary : .primary)
                .padding(.horizontal, 2)
                .frame(width: fieldWidth, alignment: .leading)
                .frame(maxWidth: fieldWidth == nil ? .infinity : nil, alignment: .leading)
                .frame(minHeight: 34, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier ?? "floating_text_input_field")
        .sheet(isPresented: $showEditor) {
            FloatingInputEditorSheet(
                title: title,
                placeholder: placeholder,
                currentValue: value,
                keyboardType: keyboardType,
                confirmEnabled: { input in
                    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
                    return allowEmpty ? true : !trimmed.isEmpty
                },
                onConfirm: { input in
                    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !allowEmpty && trimmed.isEmpty { return }
                    value = normalize(trimmed)
                },
                draft: $draft
            )
        }
    }
}

private struct PlanNumberLabel: View {
    let value: String
    let unit: String

    var body: some View {
        HStack(spacing: 5) {
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if !unit.isEmpty { Text(unit).font(.subheadline) }
            Image(systemName: "square.and.pencil")
                .font(.footnote)
                .foregroundStyle(DS.Colors.textSecondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }
}

struct FloatingIntInputField: View {
    let placeholder: String
    let title: String
    @Binding var value: Int
    var width: CGFloat? = nil
    var minValue: Int? = nil
    var maxValue: Int? = nil
    var accessibilityIdentifier: String? = nil
    var planUnit: String? = nil

    @State private var showEditor = false
    @State private var draft = ""

    var body: some View {
        Button {
            draft = ""
            showEditor = true
        } label: {
            if let planUnit {
                PlanNumberLabel(value: "\(value)", unit: planUnit)
                    .accessibilityLabel(title)
                    .accessibilityValue("\(value)" + " " + planUnit)
            } else {
                Text("\(value)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 2)
                    .frame(width: width, alignment: .trailing)
                    .frame(minHeight: 34, alignment: .trailing)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier ?? "floating_int_input_field")
        .sheet(isPresented: $showEditor) {
            FloatingInputEditorSheet(
                title: title,
                placeholder: placeholder,
                currentValue: "\(value)",
                keyboardType: .numberPad,
                confirmEnabled: { input in
                    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
                    return !trimmed.isEmpty
                },
                onConfirm: { input in
                    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let parsed = Int(trimmed) else { return }
                    var normalized = parsed
                    if let minValue { normalized = max(minValue, normalized) }
                    if let maxValue { normalized = min(maxValue, normalized) }
                    value = normalized
                },
                draft: $draft
            )
        }
    }
}

struct FloatingDoubleInputField: View {
    let placeholder: String
    let title: String
    @Binding var value: Double
    var width: CGFloat? = nil
    var minValue: Double? = nil
    var maxValue: Double? = nil
    var precision: ClosedRange<Int> = 0...2
    var accessibilityIdentifier: String? = nil
    var planUnit: String? = nil

    @State private var showEditor = false
    @State private var draft = ""

    private var displayText: String {
        let maxFraction = max(0, precision.upperBound)
        return String(format: "%.\(maxFraction)f", value)
    }

    var body: some View {
        Button {
            draft = ""
            showEditor = true
        } label: {
            if let planUnit {
                PlanNumberLabel(value: displayText, unit: planUnit)
                    .accessibilityLabel(title)
                    .accessibilityValue(displayText + " " + planUnit)
            } else {
                Text(displayText)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 2)
                    .frame(width: width, alignment: .trailing)
                    .frame(minHeight: 34, alignment: .trailing)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier ?? "floating_double_input_field")
        .sheet(isPresented: $showEditor) {
            FloatingInputEditorSheet(
                title: title,
                placeholder: placeholder,
                currentValue: displayText,
                keyboardType: .decimalPad,
                confirmEnabled: { input in
                    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
                    return !trimmed.isEmpty
                },
                onConfirm: { input in
                    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                    guard let parsed = Double(trimmed) else { return }
                    var normalized = parsed
                    if let minValue { normalized = max(minValue, normalized) }
                    if let maxValue { normalized = min(maxValue, normalized) }
                    value = normalized
                },
                draft: $draft
            )
        }
    }
}
