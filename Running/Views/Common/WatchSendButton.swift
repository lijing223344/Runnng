import SwiftUI

/// A transfer never presents the phone timer or starts a workout.
struct WatchSendButton: View {
    let enabled: Bool
    let makePlan: () -> SavedPlan?
    @ObservedObject private var phone = PhoneConnectivityManager.shared
    @State private var status: PhoneConnectivityManager.Delivery?
    @State private var sending = false
    @State private var attempt: UUID?

    private var visible: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui_testing_watch_paired") { return true }
        #endif
        return phone.isPaired
    }

    var body: some View {
        if visible {
            Button(action: send) {
                Label((status?.rawValue ?? (sending ? "sync_syncing" : "watch_send")).localized,
                      systemImage: status == .delivered ? "checkmark" : "applewatch")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.md))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.Colors.textPrimary)
            .disabled(!enabled || sending)
            .accessibilityIdentifier("watch_send")
            .accessibilityHint(status == .queued ? "watch_send".localized : "")
            .onReceive(phone.receipts) { token, result in
                guard token == attempt?.uuidString else { return }
                sending = false
                status = result
                AccessibilityNotification.Announcement(result.rawValue.localized).post()
            }
            .task(id: attempt) {
                guard attempt != nil else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                if sending {
                    sending = false
                    status = .queued
                }
            }
            .task(id: status) {
                guard status != nil, status != .queued else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                status = nil
            }
        }
    }

    private func send() {
        let token = UUID()
        attempt = token
        status = nil
        guard let plan = makePlan() else { status = .invalid; return }
        sending = true
        phone.sendToWatch(plan, token: token)
    }
}
