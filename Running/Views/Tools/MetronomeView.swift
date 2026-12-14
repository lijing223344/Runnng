import SwiftUI

struct ToolAction: View {
    let title: String
    let icon: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 54)
                .trainingPrimaryActionForeground(isEnabled: true)
                .trainingPrimaryActionSurface(isEnabled: true)
        }
        .accessibilityIdentifier(id)
        .buttonStyle(.plain)
        .frame(maxWidth: 560)
        .padding(.horizontal, DS.Space.page)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(DS.Colors.bg)
    }
}

struct ToolMutedWarning: View {
    @State private var showsSound = false
    var body: some View {
        Button { showsSound = true } label: {
            Label("tool_muted".localized, systemImage: "speaker.slash.fill")
                .font(.subheadline).foregroundStyle(DS.Colors.warning)
                .frame(minHeight: 44)
        }
        .fullScreenCover(isPresented: $showsSound) { SoundSettingsView() }
    }
}

struct MetronomeView: View {
    @State private var settings = StorageManager.shared.metronome
    @State private var taps = TapTempo()
    @StateObject private var player = MetronomePlayer()
    @ObservedObject private var sound = SoundManager.shared
    @State private var dragging = false
    @State private var tapRevision = 0
    @State private var interrupted = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    private let ink = DS.Colors.model400Ink

    var body: some View {
        CoachingColumns(compactTool: true) {
            VStack(spacing: 10) {
                pulses
                HStack {
                    adjust(-1)
                    VStack(spacing: 0) {
                        Text("\(settings.bpm)")
                            .monospacedDigit()
                            .font(.system(size: sizeClass == .regular ? 108 : 76, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.45)
                            .accessibilityIdentifier("tempo_bpm")
                        Text("BPM").font(.headline).foregroundStyle(ink)
                    }
                    .frame(maxWidth: .infinity)
                    adjust(1)
                }
                Slider(value: Binding(get: { Double(settings.bpm) }, set: { settings.bpm = Int($0) }),
                       in: 40...240, step: 1, onEditingChanged: { dragging = $0 })
                    .tint(ink)
                    .accessibilityLabel("BPM")
                HStack(spacing: 8) {
                    ForEach([120, 150, 160, 170, 180], id: \.self) { bpm in
                        Button("\(bpm)") { settings.bpm = bpm }
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(bpm == settings.bpm ? ink : DS.Colors.textSecondary)
                            .background(DS.Colors.field, in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityIdentifier("tempo_\(bpm)")
                    }
                }
            }
            .dsCard(padding: 14)
            Button {
                tapRevision += 1
                if let bpm = taps.tap(at: FieldTestHostClock.now) { settings.bpm = bpm }
            } label: {
                Label("tempo_tap".localized, systemImage: "hand.tap.fill")
                    .font(.headline).foregroundStyle(ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .trainingCardContainer()
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: tapRevision) { _, _ in sound.vibrationEnabled }
            .accessibilityIdentifier("tempo_tap")
        } roster: {
            VStack(alignment: .leading, spacing: 12) {
                Text("tempo_accent".localized).font(.headline)
                Picker("tempo_accent".localized, selection: $settings.beats) {
                    Text("tempo_even".localized).tag(1)
                    ForEach(2...4, id: \.self) { Text("tempo_every".localized(with: $0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("tempo_accent")
                Divider()
                Text("tempo_voice".localized).font(.headline)
                PlanControlGrid {
                    ForEach(MetronomeSettings.Timbre.allCases, id: \.self) { tone in
                        voiceButton(tone)
                    }
                }
            }
            .dsCard()
        }
        .navigationTitle("metronome".localized)
        .navigationBarTitleDisplayMode(.inline)
        .background(DS.Colors.bg.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if player.unavailable || interrupted {
                    Text((interrupted ? "tool_interrupted" : "tool_unavailable").localized)
                        .font(.subheadline).foregroundStyle(DS.Colors.warning)
                } else if sound.volume == 0 { ToolMutedWarning() }
                ToolAction(title: (player.playing ? "stop" : "start_training").localized,
                           icon: player.playing ? "stop.fill" : "play.fill", id: "tempo_play") {
                    interrupted = false
                    player.playing ? player.stop() : player.start(settings)
                }
            }
            .background(DS.Colors.bg)
        }
        .onChange(of: settings) { _, _ in if !dragging { update() } }
        .onChange(of: dragging) { _, moving in if !moving { update() } }
        .onReceive(TrainingToolAudio.interruptions) {
            if player.playing { player.stop(); interrupted = true }
        }
        .onDisappear { player.stop() }
    }

    private func voiceButton(_ tone: MetronomeSettings.Timbre) -> some View {
        let selected = tone == settings.timbre
        return Button {
            settings.timbre = tone
            if !player.playing { sound.playSound(tone.sound) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selected ? "checkmark.circle.fill" : "speaker.wave.1")
                Text((tone == .gate ? "sound_gate_split" : "sound_group_" + tone.rawValue).localized)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(selected ? ink : DS.Colors.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .trainingSelectableCardContainer(accent: ink, isSelected: selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("tempo_" + tone.rawValue)
    }

    private func update() {
        StorageManager.shared.metronome = settings
        if player.playing { player.start(settings) }
    }

    private func adjust(_ delta: Int) -> some View {
        Button { settings.bpm += delta } label: {
            Image(systemName: delta == 1 ? "plus" : "minus").font(.title3.bold())
                .frame(width: 52, height: 52)
                .background(DS.Colors.field, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!MetronomeSettings.range.contains(settings.bpm + delta))
        .accessibilityLabel(delta == 1 ? "+1 BPM" : "−1 BPM")
        .accessibilityIdentifier(delta == 1 ? "tempo_plus" : "tempo_minus")
    }

    private var pulses: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.playing)) { _ in
            let beat = player.beat(at: FieldTestHostClock.now)
            let count = settings.beats == 1 ? 4 : settings.beats
            HStack(spacing: 8) {
                ForEach(0..<count, id: \.self) { index in
                    let active = player.playing && (beat ?? 0) % count == index
                    Capsule().fill(active ? ink : DS.Colors.field)
                        .frame(height: settings.beats > 1 && index == 0 ? 14 : 8)
                }
            }
            .frame(height: 16)
        }
        .accessibilityHidden(true)
    }
}
