import Foundation
import WatchConnectivity
import Combine
import OSLog

/// Manages Watch Connectivity on the watchOS side.
/// Receives plans from iPhone, sends training records back.
class WatchConnectivityManager: NSObject, ObservableObject {
    static let shared = WatchConnectivityManager()

    @Published var receivedPlans: [SavedPlan] = []
    @Published private(set) var isReachable = false
    @Published private var requestID: UUID?
    var isSyncing: Bool { requestID != nil }
    @Published private(set) var preparedID: String?
    private let receiptQueue = DispatchQueue(label: "com.pacecoach.watch.receipts", qos: .userInitiated)
    private let preparedKey = "watch_prepared_plan"
    private let revisionKey = "watch_plan_revision"

    @Published private(set) var pendingCount = 0

    /// Keep a durable copy until the phone confirms its write.
    private var pendingRecords: [TrainingRecord] = []
    private let pendingKey = "watch_pending_records"
    private let pendingQueue = DispatchQueue(label: "com.pacecoach.pending-records", qos: .userInitiated)

    private override init() {
        super.init()
        loadPendingRecords()
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
        }
        loadLocalPlans()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui_testing_sample_plans") { injectSamplePlansIfEmpty() }
        #endif
    }

    // MARK: - Local Storage

    private let logger = Logger(subsystem: "com.pacecoach.watch", category: "sync")
    private let plansKey = "watch_saved_plans"

    private func loadLocalPlans() {
        guard let data = UserDefaults.standard.data(forKey: plansKey),
              let plans = try? JSONDecoder().decode([SavedPlan].self, from: data) else {
            return
        }
        receivedPlans = plans.filter(WatchPlanPolicy.includes)
        preparedID = UserDefaults.standard.string(forKey: preparedKey)
    }

    private func saveLocalPlans() {
        guard let data = try? JSONEncoder().encode(receivedPlans) else { return }
        UserDefaults.standard.set(data, forKey: plansKey)
    }

    // MARK: - Pending Records Queue (P3)

    private func loadPendingRecords() {
        guard let data = UserDefaults.standard.data(forKey: pendingKey),
              let records = try? JSONDecoder().decode([TrainingRecord].self, from: data) else { return }
        pendingRecords = records
        pendingCount = records.count
    }

    private func savePendingRecords() {
        guard let data = try? JSONEncoder().encode(pendingRecords) else { return }
        UserDefaults.standard.set(data, forKey: pendingKey)
        publishPendingRecord()
        let count = pendingRecords.count
        DispatchQueue.main.async { [weak self] in self?.pendingCount = count }
    }

    // transferUserInfo may stall even while application contexts are arriving.
    // Offer one outstanding record at a time. Advance only after a phone write.
    private func publishPendingRecord() {
        let data = WatchRecordHandoff.next(in: pendingRecords)
        updateContext(pending: data)
    }

    // The watch has just one outgoing context. Serialize read/modify/write so
    // plan receipts never replace an outstanding record (or vice versa).
    private func updateContext(receipt: [String: String]? = nil, pending: Data? = nil) {
        receiptQueue.async { [self] in
            let session = WCSession.default
            guard session.activationState == .activated else { return }
            var context = session.applicationContext
            if let receipt {
                guard context["handoff"] as? String != receipt["handoff"] else { return }
                for (key, value) in receipt { context[key] = value }
            } else {
                guard context["pendingRecord"] as? Data != pending else { return }
                context["pendingRecord"] = pending
                if context.isEmpty { context["type"] = "records_cleared" }
            }
            do { try session.updateApplicationContext(context) }
            catch { logger.error("Watch context failed: \(error.localizedDescription)") }
        }
    }

    func sendTrainingRecord(_ record: TrainingRecord) {
        pendingQueue.async { [weak self] in
            guard let self else { return }
            guard !self.pendingRecords.contains(where: { $0.id == record.id }) else { return }
            self.pendingRecords.append(record)
            self.savePendingRecords()
            self.transmit(record)
        }
    }

    private func removePendingRecord(_ id: UUID) {
        pendingQueue.async { [weak self] in
            guard let self else { return }
            guard let index = self.pendingRecords.firstIndex(where: { $0.id == id }) else { return }
            self.pendingRecords.remove(at: index)
            self.savePendingRecords()
        }
    }

    /// Retry sending all pending records when iPhone becomes reachable
    func syncNow() {
        requestPlansSync()
        if pendingCount > 0 { flushPendingRecords() }
    }

    private func flushPendingRecords() {
        pendingQueue.async { [weak self] in
            guard let self else { return }
            self.publishPendingRecord()
            let records = self.pendingRecords
            guard !records.isEmpty else { return }
            // A transfer queued by the OS is not a write receipt from the phone.
            for record in records {
                self.transmit(record)
            }
        }
    }

    // MARK: - Send Training Record to iPhone

    private func transmit(_ record: TrainingRecord) {
        let session = WCSession.default
        guard session.activationState == .activated,
              let data = try? JSONEncoder().encode(record) else { return }
        let message: [String: Any] = ["type": "training_record", "id": record.id.uuidString, "data": data]
        func enqueueOnce() {
            guard session.activationState == .activated,
                  !session.outstandingUserInfoTransfers.contains(where: {
                      $0.userInfo["id"] as? String == record.id.uuidString
                  }) else { return }
            session.transferUserInfo(message)
        }
        if session.isReachable {
            session.sendMessage(message, replyHandler: { [weak self] reply in
                guard reply["status"] as? String == "ok" else { return }
                guard reply["id"] as? String == record.id.uuidString else { return }
                self?.removePendingRecord(record.id)
            }, errorHandler: { _ in enqueueOnce() })
        } else {
            enqueueOnce()
        }
    }

    // MARK: - Notify Plan Used

    func notifyPlanUsed(planId: UUID) {
        guard WCSession.default.activationState == .activated else { return }
        let message: [String: Any] = [
            "type": "plan_used",
            "planId": planId.uuidString
        ]
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(message, replyHandler: nil) { _ in
                // sendMessage failed — fall back to guaranteed delivery
                WCSession.default.transferUserInfo(message)
            }
        } else {
            WCSession.default.transferUserInfo(message)
        }
        // Also update local cache
        if let idx = receivedPlans.firstIndex(where: { $0.id == planId }) {
            receivedPlans[idx].lastUsedAt = Date()
            saveLocalPlans()
        }
    }

    // MARK: - Request Plans from iPhone

    // WCSession may still report reachable after the phone goes offline.
    // Only a live reply or interactive push confirms contact, never cached data.
    private func updateContact(_ live: Bool) {
        if requestID != nil { requestID = nil }
        guard isReachable != live else { return }
        isReachable = live
        if live && pendingCount > 0 { flushPendingRecords() }
    }

    func requestPlansSync() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        guard session.isReachable else {
            updateContact(false)
            handleUnifiedContext(session.receivedApplicationContext)
            return
        }
        guard requestID == nil else { return }
        let id = UUID()
        requestID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.requestID == id else { return }
            self.updateContact(false)
        }
        session.sendMessage(["type": "request_plans"], replyHandler: { [weak self] reply in
            self?.applyPlans(from: reply, interactive: true)
        }, errorHandler: { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.requestID == id else { return }
                self.updateContact(false)
                self.handleUnifiedContext(session.receivedApplicationContext)
            }
        })
    }

    // MARK: - Debug Sample Data

    #if DEBUG
    private func injectSamplePlansIfEmpty() {
        guard receivedPlans.isEmpty else { return }

        // Sample pace run group
        let paceGroup = PaceRunGroup(
            name: "800m 节奏跑",
            colorHex: "#3357FF",
            totalDistance: 800,
            segmentDistance: 200,
            totalTime: 240.0,
            countdownSeconds: 3,
            segmentSound: .whistleShort,
            startSound: .whistleStandard,
            endSound: .whistleShort,
            sortOrder: 0
        )
        let paceTraining = PaceRunTraining(
            name: "800m 节奏跑",
            groups: [paceGroup],
            countdownSeconds: 3
        )

        // Sample interval group
        let intervalGroup = IntervalGroup(
            name: "200m 间歇",
            colorHex: "#FF8C33",
            runDistance: 200,
            runTime: 40,
            restTime: 60,
            repetitions: 6,
            startSound: .whistleStandard,
            restSound: .whistleShort,
            endSound: .whistleShort,
            sortOrder: 0
        )
        let intervalTraining = IntervalTraining(
            name: "200m×6 间歇训练",
            groups: [intervalGroup],
            countdownSeconds: 3
        )

        // Encode as SavedPlans
        var plans: [SavedPlan] = []
        if let paceData = try? JSONEncoder().encode(paceTraining) {
            plans.append(SavedPlan(
                name: "800m 节奏跑",
                trainingType: .paceRun,
                configData: paceData
            ))
        }
        if let intervalData = try? JSONEncoder().encode(intervalTraining) {
            plans.append(SavedPlan(
                name: "200m×6 间歇训练",
                trainingType: .intervalTraining,
                configData: intervalData
            ))
        }

        receivedPlans = plans
        saveLocalPlans()
    }
    #endif
}

// MARK: - WCSessionDelegate

extension WatchConnectivityManager: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        handleUnifiedContext(session.receivedApplicationContext)
        DispatchQueue.main.async { self.requestPlansSync() }
        flushPendingRecords()
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            if session.isReachable { self.syncNow() }
            else { self.updateContact(false) }
        }
    }

    // Receive plans pushed from iPhone
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if message["type"] as? String == "sync_plans" {
            applyPlans(from: message, interactive: true)
            return
        }
        handleReceivedMessage(message)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if message["type"] as? String == "sync_plans" {
            applyPlans(from: message, interactive: true, reply: replyHandler)
        } else {
            handleReceivedMessage(message)
            replyHandler(["status": "ok"])
        }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        handleReceivedMessage(userInfo)
    }

    // Handle application context updates (background sync)
    // P0 fix: unified context now carries both plans + language in one dict
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handleUnifiedContext(applicationContext)
    }

    /// Handle per-type messages from sendMessage / transferUserInfo
    private func handleReceivedMessage(_ message: [String: Any]) {
        guard let type = message["type"] as? String else {
            // No "type" key — could be unified context via sendMessage fallback
            handleUnifiedContext(message)
            return
        }

        switch type {
        case "record_saved":
            if let raw = message["id"] as? String, let id = UUID(uuidString: raw) {
                removePendingRecord(id)
            }
        case "sync_plans":
            applyPlans(from: message)
        case "sync_language":
            DispatchQueue.main.async { self.applyLanguage(from: message) }
        case "sync_vibration":
            DispatchQueue.main.async { self.applyVibration(from: message) }
        case "sync_sound_volume":
            DispatchQueue.main.async { self.applySoundVolume(from: message) }
        default:
            break
        }
    }

    private func handleUnifiedContext(_ context: [String: Any]) {
        if let raw = context["savedRecord"] as? String, let id = UUID(uuidString: raw) {
            removePendingRecord(id)
        }
        if context["plans"] != nil {
            applyPlans(from: context)
        } else {
            DispatchQueue.main.async { self.applyPreferences(context) }
        }
    }

    private func applyPreferences(_ context: [String: Any]) {
        applyLanguage(from: context)
        applyVibration(from: context)
        applySoundVolume(from: context)
    }

    private func applyPlans(from message: [String: Any], interactive: Bool = false, reply: (([String: Any]) -> Void)? = nil) {
        guard let data = message["plans"] as? Data,
              let plans = try? JSONDecoder().decode([SavedPlan].self, from: data) else {
            reply?(["status": "invalid"])
            return
        }
        let accepted = plans.filter(WatchPlanPolicy.includes)
        let prepared = message["preparedID"] as? String
        let revision = message["revision"] as? Double
        let token = message["handoff"] as? String
        if let prepared {
            guard let plan = accepted.first(where: { $0.id.uuidString == prepared }),
                  !WatchTrainingTimeline.choices(for: plan).isEmpty else {
                reply?(["status": "invalid"])
                return
            }
        }
        DispatchQueue.main.async {
            if interactive { self.updateContact(WCSession.default.isReachable) }
            let defaults = UserDefaults.standard
            // A delayed cached context must not undo a newer pull or live message.
            if let revision, revision < defaults.double(forKey: self.revisionKey) {
                reply?(["status": "stale"])
                return
            }
            if let revision { defaults.set(revision, forKey: self.revisionKey) }
            self.applyPreferences(message)
            if defaults.data(forKey: self.plansKey) != data {
                self.receivedPlans = accepted
                if accepted.count == plans.count {
                    defaults.set(data, forKey: self.plansKey)
                } else {
                    self.saveLocalPlans()
                }
            }
            if prepared != self.preparedID {
                defaults.set(prepared, forKey: self.preparedKey)
                self.preparedID = prepared
            }
            guard let prepared else { reply?(["status": "invalid"]); return }
            self.logger.info("Validated plan \(prepared, privacy: .public) awaiting watch start")
            var receipt = ["status": "ok", "preparedID": prepared, "type": "plan_received"]
            receipt["handoff"] = token
            if let reply {
                reply(receipt)
            } else if token != nil && WCSession.default.isReachable {
                WCSession.default.sendMessage(receipt, replyHandler: nil)
            }
            // The most recent verified handoff remains available even if the
            // live reply is delayed or the phone goes away before processing it.
            if token != nil { self.updateContext(receipt: receipt) }
        }
    }

    private func applyLanguage(from message: [String: Any]) {
        if let lang = message["language"] as? String, UserDefaults.standard.string(forKey: "app_language") != lang {
            UserDefaults.standard.set(lang, forKey: "app_language")
            WatchLocalizationManager.shared.refresh()
        }
    }

    private func applyVibration(from message: [String: Any]) {
        if let enabled = message["vibrationEnabled"] as? Bool,
           enabled != WatchHapticManager.shared.phoneEnabled {
            WatchHapticManager.shared.phoneEnabled = enabled
        }
    }

    private func applySoundVolume(from message: [String: Any]) {
        if let volume = message["soundVolume"] as? NSNumber {
            WatchSoundManager.shared.setVolume(volume.floatValue)
        }
    }
}
