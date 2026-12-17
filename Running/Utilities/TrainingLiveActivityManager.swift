import Foundation
import ActivityKit
import Combine
import UIKit
import os.log

/// Owns the Live Activity that mirrors an active session onto the Lock Screen,
/// Always-On Display and Dynamic Island.
///
/// The session UI is the source of truth: it hands over already-localized
/// strings plus an absolute block end date, so the widget can tick by itself
/// without waking the app every second.
///
/// Lifecycle contract: the activity follows the session, not the foreground
/// state. A running session keeps the process alive in the background through
/// its audio keep-alive, so the card deliberately stays on the Lock Screen and
/// Dynamic Island while the app is backgrounded — phase pushes keep coming
/// from the still-running process and the widget self-ticks between them. An
/// activity must never outlive the session, though: it is ended on explicit
/// stop/complete/disappear, best-effort on termination, and on next launch as
/// a sweep over anything a killed process left behind. If the process dies
/// anyway, the staleDate lets the system mark the card outdated instead of
/// presenting a frozen clock as if it were live.
@MainActor
final class TrainingLiveActivityManager {

    static let shared = TrainingLiveActivityManager()

    private let cards = TrainingCards()
    private var audioObserver: AnyCancellable?
    private var lostAudio = false
    private var lastState: TrainingActivityAttributes.ContentState?
    private var pendingUpdate: Task<Void, Never>?
    private var willTerminateObserver: NSObjectProtocol?

    private init() {
        registerLifecycleObservers()
        audioObserver = SoundManager.shared.$audioInterrupted.removeDuplicates().sink { [weak self] lost in
            guard let self else { return }
            self.lostAudio = lost
            if let state = self.lastState { self.update(state) }
        }
        enqueue { await $0.sweep() }
    }

    deinit {
        if let willTerminateObserver { NotificationCenter.default.removeObserver(willTerminateObserver) }
    }

    var isEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    // MARK: - Session lifecycle

    func begin(trainingID: UUID, state: TrainingActivityAttributes.ContentState) {
        begin(trainingID: trainingID.uuidString, state: state)
    }

    private func decorate(_ state: TrainingActivityAttributes.ContentState) -> TrainingActivityAttributes.ContentState {
        var copy = state
        copy.staleWarning = "activity_stale".localized
        copy.audioWarning = lostAudio && !state.isPaused && !state.isComplete ? "activity_audio".localized : nil
        return copy
    }

    func begin(trainingID: String, state raw: TrainingActivityAttributes.ContentState) {
        let state = decorate(raw)
        lastState = state
        enqueue { await $0.begin(trainingID: trainingID, state: state) }
    }

    // Actor isolation alone does not guarantee ordering across suspension
    // points. A stop or a new session must follow an in-flight request.
    private func enqueue(_ operation: @escaping @Sendable (TrainingCards) async -> Void) {
        let previous = pendingUpdate
        pendingUpdate = Task.detached(priority: .userInitiated) { [cards] in
            await previous?.value
            await operation(cards)
        }
    }

    /// Called from the training tick. ActivityKit re-renders the whole island
    /// on every push, so pushes are event-driven: only a changed phase, step,
    /// pause/complete flag, colour or a 10% progress step is sent. The clock
    /// itself is rendered by `Text(timerInterval:)` inside the widget, which
    /// means a quiet second never touches the island and it cannot wobble.
    func update(_ raw: TrainingActivityAttributes.ContentState) {
        guard lastState != nil else { return }
        let state = decorate(raw)
        guard state.needsUpdate(after: lastState) else { return }
        lastState = state
        enqueue { await $0.update(state) }
    }

    func end(final state: TrainingActivityAttributes.ContentState? = nil,
             keepVisibleFor seconds: TimeInterval = 0) {
        guard lastState != nil else { return }
        lastState = nil
        let until = seconds > 0 ? Date().addingTimeInterval(seconds) : nil
        enqueue { await $0.end(final: state, until: until) }
    }

    /// Ends every tracked activity immediately, with no grace card. Used when
    /// a different session takes over, or as a best-effort when the app is
    /// about to be terminated, so the island never keeps showing a session
    /// that is no longer running.
    func endAllImmediately() {
        end()
    }

    private func registerLifecycleObservers() {
        let center = NotificationCenter.default
        willTerminateObserver = center.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            MainActor.assumeIsolated { self.endAllImmediately() }
        }
    }
}

/// ActivityKit's synchronous registration can stall for longer than the first
/// countdown. Keep its entire lifecycle off the training UI's main actor.
private actor TrainingCards {
    typealias State = TrainingActivityAttributes.ContentState
    private var current: Activity<TrainingActivityAttributes>?
    private let log = Logger(subsystem: "SCTN.Running", category: "LiveActivity")

    private func content(_ state: State) -> ActivityContent<State> {
        ActivityContent(state: state, staleDate: state.isPaused || state.isComplete ? nil : state.endDate)
    }

    func begin(trainingID: String, state: State) async {
        if let current, current.attributes.trainingID == trainingID,
           current.activityState == .active || current.activityState == .stale {
            await update(state)
            return
        }
        await end(final: nil, until: nil)
        await sweep()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            let attributes = TrainingActivityAttributes(trainingID: trainingID)
            current = try Activity.request(attributes: attributes, content: content(state), pushType: nil)
            log.notice("started \(trainingID, privacy: .public)")
        } catch {
            log.error("request failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func update(_ state: State) async {
        await current?.update(content(state))
    }

    func end(final state: State?, until: Date?) async {
        guard let activity = current else { return }
        current = nil
        let dismissal = until.map { ActivityUIDismissalPolicy.after($0) } ?? .immediate
        await activity.end(state.map(content), dismissalPolicy: dismissal)
    }

    // Retire cards left by a process death or a previous session's grace period.
    func sweep() async {
        for activity in Activity<TrainingActivityAttributes>.activities {
            switch activity.activityState {
            case .active, .stale, .pending:
                await activity.end(nil, dismissalPolicy: .immediate)
            default:
                break
            }
        }
    }
}

extension TrainingActivityAttributes.ContentState {
    /// The system ticks the deadline between changes. A pause or new phase must
    /// reach the island even if the previous update was only a frame ago.
    func needsUpdate(after previous: Self?) -> Bool {
        guard let previous else { return true }
        if let endDate, let previousEnd = previous.endDate,
           abs(endDate.timeIntervalSince(previousEnd)) > 0.1 { return true }
        return (endDate == nil) != (previous.endDate == nil)
            || isPaused != previous.isPaused || isComplete != previous.isComplete
            || (endDate == nil && remainingText != previous.remainingText)
            || kindLabel != previous.kindLabel || planTitle != previous.planTitle
            || phaseLabel != previous.phaseLabel || detailLabel != previous.detailLabel
            || stepLabel != previous.stepLabel || compactLabel != previous.compactLabel
            || audioWarning != previous.audioWarning
            || statusLabel != previous.statusLabel || accentHex != previous.accentHex
            || Int(progress * 10) != Int(previous.progress * 10)
    }
}
