import Foundation
import WatchConnectivity
import Combine

/// Manages Watch Connectivity on the iPhone side.
/// Sends plans to Watch, receives training records back.
class PhoneConnectivityManager: NSObject, ObservableObject {
    static let shared = PhoneConnectivityManager()

    @Published var isWatchReachable: Bool = false
    @Published var isPaired: Bool = false

    private override init() {
        super.init()
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
        }
    }

    /// Keep the last context current even when a live message reaches the watch.
    /// Otherwise relaunching offline can restore older plans or preferences.
    private func sendUnifiedApplicationContext(immediate: [String: Any]? = nil, sendPlans: Bool = false) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let session = WCSession.default
        guard session.isPaired else { return }
        let context = WatchSyncPayloadBuilder.makeContext(
            plans: StorageManager.shared.loadPlans(),
            settings: StorageManager.shared.loadSettings()
        )
        try? session.updateApplicationContext(context)
        guard session.isReachable else { return }
        if sendPlans, let plans = context["plans"] as? Data {
            session.sendMessage(["type": "sync_plans", "plans": plans], replyHandler: nil)
        } else if let immediate {
            session.sendMessage(immediate, replyHandler: nil)
        }
    }

    func syncPlansToWatch() {
        sendUnifiedApplicationContext(sendPlans: true)
    }

    func syncLanguageToWatch(_ language: String) {
        sendUnifiedApplicationContext(immediate: ["type": "sync_language", "language": language])
    }

    func syncVibrationToWatch(_ enabled: Bool) {
        sendUnifiedApplicationContext(immediate: ["type": "sync_vibration", "vibrationEnabled": enabled])
    }

    func syncSoundVolumeToWatch(_ volume: Float) {
        sendUnifiedApplicationContext(immediate: ["type": "sync_sound_volume", "soundVolume": volume])
    }
}

// MARK: - WCSessionDelegate

extension PhoneConnectivityManager: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            self.isWatchReachable = session.isReachable
            self.isPaired = session.isPaired
            if activationState == .activated, session.isPaired {
                self.sendUnifiedApplicationContext()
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
                let plans = WatchSyncPayloadBuilder.runnableOnWatch(StorageManager.shared.loadPlans())
                if let data = try? JSONEncoder().encode(plans) {
                    replyHandler(["plans": data])
                } else {
                    replyHandler(["error": "encode_failed"])
                }
            }
        case "training_record":
            // A reachable watch uses the reply path. Acknowledge only after
            // the same idempotent write used by background delivery.
            DispatchQueue.main.async {
                replyHandler(["status": self.storeTrainingRecord(message) != nil ? "ok" : "invalid"])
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
