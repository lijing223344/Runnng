import Foundation
import WatchConnectivity
import Combine
import OSLog

/// Manages Watch Connectivity on the iPhone side.
/// Sends plans to Watch, receives training records back.
class PhoneConnectivityManager: NSObject, ObservableObject {
    static let shared = PhoneConnectivityManager()

    @Published var isWatchReachable: Bool = false
    @Published var isPaired: Bool = false

    enum Delivery: String {
        case delivered = "watch_received"
        case queued = "watch_queued"
        case failed = "watch_send_failed"
        case unavailable = "watch_install"
        case invalid = "watch_unavailable_plan"
    }

    private let logger = Logger(subsystem: "com.pacecoach.phone", category: "watch")

    private let contextQueue = DispatchQueue(label: "com.pacecoach.phone.watch-context", qos: .userInitiated)

    private override init() {
        super.init()
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
        }
    }

    // A saved plan can be sent twice with different preparation times.
    // Only the matching attempt may complete the pending delivery.
    let receipts = PassthroughSubject<(String, Delivery), Never>()

    private(set) var savedWatchRecord: UUID?

    private func snapshot() -> [String: Any] {
        let storage = StorageManager.shared
        var context = WatchSyncPayloadBuilder.makeContext(
            plans: storage.loadWatchPlans(), settings: storage.loadSettings()
        )
        context["preparedID"] = storage.watchDraft?.id.uuidString
        context["handoff"] = storage.watchPending
        context["savedRecord"] = savedWatchRecord?.uuidString
        context["revision"] = Date().timeIntervalSince1970
        return context
    }

    private func acceptReceipt(_ reply: [String: Any], via channel: String) {
        guard let token = reply["handoff"] as? String,
              StorageManager.shared.confirmWatchPlan(reply) else { return }
        let id = reply["preparedID"] as? String ?? ""
        logger.info("Watch validated the pending plan \(id, privacy: .public) via \(channel, privacy: .public)")
        receipts.send((token, .delivered))
    }

    private var pendingVolumeUpdate: Task<Void, Never>?

    // Coalesce slider events so a drag does not send the whole library per frame.
    func volumeDidChange() {
        pendingVolumeUpdate?.cancel()
        pendingVolumeUpdate = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            syncPlansToWatch()
        }
    }

    // Use the same snapshot for interactive, background and pull paths.
    func syncPlansToWatch() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        var context = snapshot()
        let token = context["handoff"] as? String
        guard context["plans"] != nil else {
            if let token { receipts.send((token, .failed)) }
            return
        }
        // Context publication can block on the system service. Keep these
        // writes ordered without delaying the interactive message or UI.
        contextQueue.async { [context] in
            do {
                try session.updateApplicationContext(context)
            } catch {
                self.logger.error("Watch context failed: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    if let token, token == StorageManager.shared.watchPending {
                        self.receipts.send((token, .failed))
                    }
                }
            }
        }
        guard session.isReachable else {
            if let token { receipts.send((token, .queued)) }
            return
        }
        context["type"] = "sync_plans"
        guard let token else {
            session.sendMessage(context, replyHandler: nil)
            return
        }
        session.sendMessage(context, replyHandler: { reply in
            DispatchQueue.main.async {
                if reply["status"] as? String == "invalid" {
                    if token == StorageManager.shared.watchPending { self.receipts.send((token, .invalid)) }
                } else {
                    self.acceptReceipt(reply, via: "reply")
                }
            }
        }, errorHandler: { _ in
            DispatchQueue.main.async {
                if token == StorageManager.shared.watchPending { self.receipts.send((token, .queued)) }
            }
        })
    }

    func sendToWatch(_ plan: SavedPlan, token: UUID) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else {
            receipts.send((token.uuidString, .unavailable))
            return
        }
        guard StorageManager.shared.stageWatchPlan(plan, token: token) else {
            receipts.send((token.uuidString, .invalid))
            return
        }
        logger.info("Sending plan \(plan.id.uuidString, privacy: .public)")
        syncPlansToWatch()
    }
}

// MARK: - WCSessionDelegate

extension PhoneConnectivityManager: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            self.isWatchReachable = session.isReachable
            self.isPaired = session.isPaired
            if activationState == .activated, session.isPaired {
                self.receiveContext(session.receivedApplicationContext, publish: false)
                self.syncPlansToWatch()
            }
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isPaired = session.isPaired
            self.isWatchReachable = session.isReachable
            if session.isWatchAppInstalled { self.syncPlansToWatch() }
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isWatchReachable = session.isReachable
            if session.isReachable { self.syncPlansToWatch() }
        }
    }

    // Handle requests from Watch
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let type = message["type"] as? String else {
            replyHandler(["error": "unknown"])
            return
        }

        switch type {
        case "request_plans":
            DispatchQueue.main.async {
                replyHandler(self.snapshot())
            }
        case "training_record":
            // A reachable watch uses the reply path. Acknowledge only after
            // the same idempotent write used by background delivery.
            DispatchQueue.main.async {
                guard let id = self.storeTrainingRecord(message) else {
                    replyHandler(["status": "invalid"])
                    return
                }
                replyHandler(["status": "ok", "id": id.uuidString])
            }
        default:
            replyHandler(["error": "unknown"])
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleReceivedMessage(message)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        handleReceivedMessage(userInfo)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        DispatchQueue.main.async { self.receiveContext(applicationContext) }
    }

    private func receiveContext(_ context: [String: Any], publish: Bool = true) {
        if context["type"] as? String == "plan_received" {
            acceptReceipt(context, via: "context")
        }
        guard let data = context["pendingRecord"] as? Data else {
            savedWatchRecord = nil
            return
        }
        guard let id = storeTrainingRecord(["data": data]) else { return }
        savedWatchRecord = id
        logger.info("Saved watch record \(id.uuidString, privacy: .public) via context")
        if publish { syncPlansToWatch() }
    }

    private func storeTrainingRecord(_ message: [String: Any]) -> UUID? {
        guard let data = message["data"] as? Data,
              let record = try? JSONDecoder().decode(TrainingRecord.self, from: data) else { return nil }
        let storage = StorageManager.shared
        if !storage.loadTrainingRecords().contains(where: { $0.id == record.id }) {
            storage.addTrainingRecord(record)
            guard storage.loadTrainingRecords().contains(where: { $0.id == record.id }) else { return nil }
        }
        return record.id
    }

    private func handleReceivedMessage(_ message: [String: Any]) {
        guard let type = message["type"] as? String else { return }

        switch type {
        case "training_record":
            DispatchQueue.main.async {
                guard let id = self.storeTrainingRecord(message),
                      WCSession.default.activationState == .activated else { return }
                WCSession.default.transferUserInfo(["type": "record_saved", "id": id.uuidString])
            }

        case "plan_received":
            DispatchQueue.main.async { self.acceptReceipt(message, via: "message") }

        case "plan_used":
            guard let idString = message["planId"] as? String,
                  let planId = UUID(uuidString: idString) else { return }
            DispatchQueue.main.async {
                var plans = StorageManager.shared.loadPlans()
                if let idx = plans.firstIndex(where: { $0.id == planId }) {
                    plans[idx].lastUsedAt = Date()
                    StorageManager.shared.savePlans(plans)
                }
            }

        default:
            break
        }
    }
}
