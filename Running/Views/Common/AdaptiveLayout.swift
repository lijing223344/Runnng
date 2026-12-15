import SwiftUI

enum DSLayout {
    static let wideBreakpoint: CGFloat = 700
    static func isWide(_ width: CGFloat) -> Bool { width >= wideBreakpoint }
}

/// Reserves the controls' actual height when the device rotates or an
/// authorization hint appears. Both controls and timer use the same safe area.
struct TrainingSessionScreen<Content: View>: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ScaledMetric(relativeTo: .body) private var controlFont: CGFloat = 17
    @ObservedObject private var sound = SoundManager.shared
    let accent: Color
    let isPaused: Bool
    let isComplete: Bool
    let showsActivityHint: Bool
    let onPause: () -> Void
    let onRestart: () -> Void
    let onStop: () -> Void
    let content: Content

    init(accent: Color, isPaused: Bool, isComplete: Bool, showsActivityHint: Bool,
         onPause: @escaping () -> Void, onRestart: @escaping () -> Void, onStop: @escaping () -> Void,
         @ViewBuilder content: () -> Content) {
        self.accent = accent
        self.isPaused = isPaused
        self.isComplete = isComplete
        self.showsActivityHint = showsActivityHint
        self.onPause = onPause
        self.onRestart = onRestart
        self.onStop = onStop
        self.content = content()
    }

    var body: some View {
        let compact = verticalSizeClass == .compact
        let fontSize = min(controlFont, compact ? 22 : 30)
        let height = max(compact ? 44 : 56, fontSize * 2.4)
        let highlighted = isComplete || isPaused
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if sound.audioInterrupted && !isPaused && !isComplete {
                Label("tool_interrupted".localized, systemImage: "speaker.slash.fill")
                    .font(.caption.bold()).foregroundStyle(DS.Colors.warning)
            } else if showsActivityHint {
                LiveActivityUnavailableHint()
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
            }
            HStack(spacing: 12) {
                Button(action: isComplete ? onRestart : onPause) {
                    Label((isComplete ? "restart_training" : isPaused ? "resume" : "pause").localized,
                          systemImage: isComplete ? "arrow.clockwise" : isPaused ? "play.fill" : "pause.fill")
                        .foregroundStyle(highlighted ? .white : DS.Colors.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                        .trainingControlSurface(highlighted: highlighted, accent: accent)
                }
                .accessibilityIdentifier("training_pause_resume")
                Button(action: onStop) {
                    Label((isComplete ? "done" : "stop").localized, systemImage: isComplete ? "checkmark" : "stop.fill")
                        .foregroundStyle(isComplete ? DS.Colors.textPrimary : DS.Colors.error)
                        .frame(minWidth: 94, idealWidth: 110, minHeight: height, maxHeight: height)
                        .padding(.horizontal, 8)
                        .trainingStopSurface()
                }
            }
            .labelStyle(.titleAndIcon)
            .font(.system(size: fontSize, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .padding(.horizontal, 16)
            .padding(.top, compact ? 4 : 12)
            .padding(.bottom, compact ? 4 : 32)
        }
        .background(Color.black.ignoresSafeArea())
    }
}

/// Two-pane session shell. Each pane scrolls independently so the timer never
/// moves off screen while the coach browses the remaining work.
struct DSTrainingSplit<Leading: View, Trailing: View>: View {
    let width: CGFloat
    /// Optional floor for the content height so a short block sits in the
    /// optical middle of a tall canvas instead of hugging the top edge.
    var fillHeight: CGFloat = 0
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                leading()
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: fillHeight, alignment: .center)
            }
            .frame(width: max(340, min(width * 0.54, 560)))

            Rectangle()
                .fill(DS.Colors.borderLight)
                .frame(width: 1)

            ScrollView(showsIndicators: false) {
                trailing()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: fillHeight, alignment: .center)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension View {
    /// Keeps long reading columns comfortable on a wide canvas instead of
    /// stretching line length across the whole display.
    func dsReadableColumn(_ maxWidth: CGFloat = 860) -> some View {
        // A single cap is enough: the scroll container proposes its own finite
        // width, so the frame shrinks to the screen on a phone and to the cap on
        // a wide canvas. A second maxWidth: .infinity here would propose
        // infinity and force 720 pt even on a 402 pt phone, clipping the right
        // edge of every card.
        frame(maxWidth: maxWidth)
    }
}

/// Keep the setup alongside its participants or generated lanes on iPad.
/// Both columns move together, and collapse in Split View and at larger type.
struct CoachingColumns<Setup: View, Roster: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var compactTool = false
    @ViewBuilder var setup: () -> Setup
    @ViewBuilder var roster: () -> Roster

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 810 && typeSize <= .xLarge
                && (!compactTool || proxy.size.width > proxy.size.height)
            let center = compactTool && proxy.size.width >= DSLayout.wideBreakpoint
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.xl))
                              : AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.lg))
            ScrollView(showsIndicators: false) {
                layout {
                    VStack(alignment: .leading, spacing: DS.Space.lg, content: setup)
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: DS.Space.lg, content: roster)
                        .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: wide ? 1120 : 600)
                .padding(.horizontal, DS.Space.page)
                .padding(.top, DS.Space.sm)
                .padding(.bottom, DS.Space.lg)
                .frame(maxWidth: .infinity, minHeight: center ? proxy.size.height : nil)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }
}

/// Keep each pair together. A narrow split view or large type gets one field per row.
struct PlanControlGrid<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if typeSize <= .xLarge {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
                          spacing: 10, content: content)
                    .frame(minWidth: 302)
            }
            VStack(spacing: 10, content: content)
        }
    }
}

struct PlanControl<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            content()
                .frame(minHeight: 44)
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background(DS.Colors.field, in: RoundedRectangle(cornerRadius: DS.Radius.md))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.md).stroke(DS.Colors.fieldBorder))
    }
}

struct PlanSetsEditor: View {
    @Binding var count: Int?
    @Binding var rest: Double?
    let maxSets: Int
    let maxRest: Double

    var body: some View {
        PlanControlGrid {
            PlanControl(title: "hit_sets".localized) {
                FloatingIntInputField(placeholder: "1", title: "hit_sets".localized, value: Binding(
                    get: { count ?? 1 }, set: { count = min(maxSets, max(1, $0)) }
                ), minValue: 1, maxValue: maxSets, accessibilityIdentifier: "plan_set_count", planUnit: "")
            }
            PlanControl(title: "hit_set_rest".localized) {
                if (count ?? 1) > 1 {
                    FloatingDoubleInputField(placeholder: "0", title: "hit_set_rest".localized, value: Binding(
                        get: { rest ?? 0 }, set: { rest = min(maxRest, max(0, $0)) }
                    ), minValue: 0, maxValue: maxRest, precision: 0...2, accessibilityIdentifier: "plan_set_rest",
                       planUnit: "sec_label".localized)
                } else {
                    Text("—").foregroundStyle(DS.Colors.textSecondary)
                }
            }
        }
    }
}
