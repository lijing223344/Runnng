import SwiftUI

/// The console's cue palette. Browse mode when `selection` is nil, picker mode
/// otherwise. A speaker button auditions a cue without leaving the list.
struct SoundPaletteList: View {
    var selection: Binding<SoundType>?
    var showsHints: Bool = true
    var sounds: [SoundType] = SoundType.paletteOrder
    var accent: Color = DS.Colors.paceRun

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(sounds.enumerated()), id: \.element) { index, type in
                row(type)

                if index < sounds.count - 1 {
                    Rectangle()
                        .fill(DS.Colors.divider)
                        .frame(height: 1)
                        .padding(.leading, DS.Space.xxl)
                }
            }
        }
    }

    private func row(_ type: SoundType) -> some View {
        let isSelected = selection?.wrappedValue == type

        return HStack(spacing: DS.Space.md) {
            Button {
                if let selection {
                    selection.wrappedValue = type
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                SoundManager.shared.playSound(type)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(type.displayNameKey.localized)
                        .font(.system(size: 14, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? DS.Colors.textPrimary : DS.Colors.textSecondary)

                    if showsHints {
                        Text(type.roleHintKey.localized)
                            .font(.system(size: 11))
                            .foregroundStyle(DS.Colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("sound_palette_row_\(type.rawValue)")

            Button {
                SoundManager.shared.playSound(type)
            } label: {
                Image(systemName: "speaker.wave.2")
                    .font(.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("sound_preview_a11y".localized + " " + type.displayNameKey.localized)
            .accessibilityIdentifier("sound_preview_\(type.rawValue)")

            if let selection {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selection.wrappedValue == type ? accent : Color.clear)
                    .frame(width: 14)
            }
        }
        .padding(.vertical, DS.Space.xxs)
    }
}

/// One cue row in a group editor: current choice, opening a full cue picker.
struct SoundCueRow: View {
    var label: String
    @Binding var selection: SoundType
    var identifier: String? = nil
    var accent: Color = DS.Colors.paceRun

    @State private var isPickerPresented = false

    var body: some View {
        Button {
            isPickerPresented = true
        } label: {
            HStack(spacing: DS.Space.sm) {
                Text(label)
                    .font(.system(size: 15))
                    .foregroundStyle(DS.Colors.textPrimary)

                Spacer(minLength: DS.Space.sm)

                Text(selection.displayNameKey.localized)
                    .font(.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier ?? "sound_cue_row")
        .fullScreenCover(isPresented: $isPickerPresented) {
            SoundCuePickerScreen(title: label, selection: $selection, accent: accent)
        }
    }
}

/// Full-screen cue picker: every cue with its role hint, auditioned in place.
struct SoundCuePickerScreen: View {
    var title: String
    @Binding var selection: SoundType
    var accent: Color = DS.Colors.paceRun

    @Environment(\.dismiss) private var dismiss
    @State private var bankFilter = ""

    var body: some View {
        ZStack {
            DS.Colors.bg.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xl) {
                    SoundGroupFilter(selection: $bankFilter)
                    ForEach(SoundType.groups.filter { bankFilter.isEmpty || bankFilter == $0.title }, id: \.title) { bank in
                        group(bank.title, bank.sounds)
                    }
                }
                .padding(.horizontal, DS.Space.page)
                .padding(.top, DS.Space.lg)
                .padding(.bottom, DS.Space.xxxl)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            DSModalHeader(
                title: title,
                trailingTitle: "done".localized,
                trailingIdentifier: "sound_picker_done_button",
                trailingAction: { dismiss() }
            )
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func group(_ titleKey: String, _ sounds: [SoundType]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            DSSectionLabel(text: titleKey.localized)

            SoundPaletteList(selection: $selection, showsHints: true, sounds: sounds, accent: accent)
                .dsCard()
        }
    }
}

/// The middle event marks a split on a paced run and recovery during intervals.
/// Selecting a pack edits only this plan. Individual rows remain independent.
struct TrainingSoundSetMenu: View {
    @Binding var start: SoundType
    @Binding var middle: SoundType
    @Binding var finish: SoundType
    var isPace = false

    private var middleIndex: Int { isPace ? 1 : 2 }

    private var selected: String? {
        SoundType.sets.first { set in
            set.sounds[0] == start && set.sounds[middleIndex] == middle && set.sounds[3] == finish
        }?.title
    }

    var body: some View {
        Menu {
            ForEach(SoundType.sets, id: \.title) { set in
                Button {
                    start = set.sounds[0]
                    middle = set.sounds[middleIndex]
                    finish = set.sounds[3]
                } label: {
                    if selected == set.title {
                        Label(set.title.localized, systemImage: "checkmark")
                    } else {
                        Text(set.title.localized)
                    }
                }
                .accessibilityIdentifier("pack_" + set.sounds[0].rawValue)
            }
        } label: {
            HStack(spacing: DS.Space.sm) {
                Text("sound_pack".localized)
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer(minLength: DS.Space.xs)
                Text((selected ?? "sound_mix").localized)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(DS.Colors.textSecondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("training_sound_set")
    }
}

/// One filter for the plan picker and the audition library.
struct SoundGroupFilter: View {
    @Binding var selection: String

    var body: some View {
        HStack {
            Text("sound_jump".localized).font(.subheadline).foregroundStyle(DS.Colors.textSecondary)
            Spacer()
            Picker("sound_jump".localized, selection: $selection) {
                Text("sound_all_banks".localized).tag("")
                ForEach(SoundType.groups, id: \.title) { bank in
                    Text(bank.title.localized).tag(bank.title)
                }
            }
            .pickerStyle(.menu)
            .tint(DS.Colors.textPrimary)
            .accessibilityIdentifier("sound_bank_filter")
        }
        .frame(minHeight: 44)
    }
}
