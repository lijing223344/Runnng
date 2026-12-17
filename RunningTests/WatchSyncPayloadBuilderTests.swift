import XCTest
import WatchConnectivity
@testable import Running

final class WatchSyncPayloadBuilderTests: XCTestCase {
    @MainActor
    func testRecordContextConfirmsOnlyStoredIDsAndAdvancesOneRecordAtATime() async throws {
        let storage = StorageManager.shared
        storage.resetForUITests()
        defer { storage.resetForUITests() }
        let manager = PhoneConnectivityManager.shared
        let first = TrainingRecord(configSnapshot: "First", completed: true, trainingSeconds: 19)
        let second = TrainingRecord(configSnapshot: "Second", completed: true, trainingSeconds: 21)
        let large = TrainingRecord(configSnapshot: String(repeating: "x", count: 32 * 1024))
        XCTAssertNil(WatchRecordHandoff.next(in: []))
        XCTAssertNil(WatchRecordHandoff.next(in: [large]))

        func receive(_ data: Data?) async {
            var context: [String: Any] = ["type": "plan_received", "handoff": "unrelated"]
            context["pendingRecord"] = data
            manager.session(WCSession.default, didReceiveApplicationContext: context)
            await withCheckedContinuation { resume in DispatchQueue.main.async { resume.resume() } }
        }

        await receive(nil)
        await receive(Data())
        XCTAssertNil(manager.savedWatchRecord)
        XCTAssertTrue(storage.loadTrainingRecords().isEmpty)
        let head = try XCTUnwrap(WatchRecordHandoff.next(in: [large, first, second]))
        await receive(head)
        await receive(head)
        XCTAssertEqual(manager.savedWatchRecord, first.id)
        XCTAssertEqual(storage.loadTrainingRecords().map(\.id), [first.id])
        await receive(WatchRecordHandoff.next(in: [second]))
        XCTAssertEqual(manager.savedWatchRecord, second.id)
        XCTAssertEqual(Set(storage.loadTrainingRecords().map(\.id)), [first.id, second.id])
        await receive(nil)
        XCTAssertNil(manager.savedWatchRecord)
    }

    @MainActor
    func testWatchReceivesAcknowledgementOnlyAfterTheRecordIsStoredOnce() async throws {
        let storage = StorageManager.shared
        storage.resetForUITests()
        defer { storage.resetForUITests() }
        let record = TrainingRecord(configSnapshot: "Intervals", completed: true, trainingSeconds: 15)
        let data = try JSONEncoder().encode(record)
        let manager = PhoneConnectivityManager.shared
        func send(_ payload: Data) async -> String? {
            await withCheckedContinuation { continuation in
                manager.session(WCSession.default, didReceiveMessage: ["type": "training_record", "data": payload]) {
                    continuation.resume(returning: $0["status"] as? String)
                }
            }
        }
        for payload in [data, data, Data()] {
            let status = await send(payload)
            XCTAssertEqual(status, payload.isEmpty ? "invalid" : "ok")
            XCTAssertEqual(storage.loadTrainingRecords().map(\.id), [record.id])
            XCTAssertEqual(storage.loadTrainingRecords().first?.duration, 15)
        }
    }

    func testMakeContextIncludesPlansLanguageVibrationAndVolume() throws {
        let plan = SavedPlan(
            name: "Test Plan",
            trainingType: .paceRun,
            configData: Data([0x01, 0x02, 0x03])
        )
        let settings = UserSettings(
            userId: "user-1",
            language: "zh-Hans",
            soundConfig: SoundConfig(volume: 0.42, vibrationEnabled: false),
            countdownSeconds: 5,
            autoConnectBluetooth: true,
            speedUnit: 1
        )

        let context = WatchSyncPayloadBuilder.makeContext(plans: [plan], settings: settings)

        XCTAssertEqual(context["language"] as? String, "zh-Hans")
        XCTAssertEqual(context["vibrationEnabled"] as? Bool, false)
        let volume = try XCTUnwrap(context["soundVolume"] as? Float)
        XCTAssertEqual(volume, 0.42, accuracy: 0.0001)

        let plansData = try XCTUnwrap(context["plans"] as? Data)
        let decodedPlans = try JSONDecoder().decode([SavedPlan].self, from: plansData)
        XCTAssertEqual(decodedPlans.count, 1)
        XCTAssertEqual(decodedPlans.first?.name, "Test Plan")
    }

    /// Team lanes belong on the coach's device. A watch can select one
    /// group from a personal plan without receiving a team roster.
    @MainActor
    func testLanesStayOnThePhoneAndEverythingElseGoesToTheWatch() throws {
        let lanes = IntervalGroup(name: "A", runDistance: 81, runTime: 15, restTime: 15, repetitions: 8, setCount: 2,
                                  setRestTime: 180, athletes: ["7 李明", "12 王强"])
        let noRoster = IntervalGroup(name: "B", runDistance: 73, runTime: 15, restTime: 15, repetitions: 8,
                                     setCount: 2, setRestTime: 180, athletes: [])
        let intervals = IntervalGroup(name: "200 m", runDistance: 200, runTime: 40, restTime: 60, repetitions: 6)
        let plans = [
            SavedPlan(name: "Lanes", trainingType: .intervalTraining,
                      configData: try JSONEncoder().encode(IntervalTraining(name: "Lanes", groups: [lanes]))),
            SavedPlan(name: "Intervals", trainingType: .intervalTraining,
                      configData: try JSONEncoder().encode(IntervalTraining(name: "Intervals", groups: [noRoster, intervals]))),
            SavedPlan(name: "Pace", trainingType: .paceRun, configData: Data("pace".utf8)),
            // Sent as it always was: the watch reads it or shows nothing new.
            SavedPlan(name: "Unreadable", trainingType: .intervalTraining, configData: Data("junk".utf8)),
        ]

        XCTAssertEqual(WatchSyncPayloadBuilder.runnableOnWatch(plans).map(\.name), ["Intervals", "Pace", "Unreadable"])

        // The context the watch reads while the phone is not reachable carries the same plans.
        let context = WatchSyncPayloadBuilder.makeContext(plans: plans, settings: UserSettings())
        let sent = try JSONDecoder().decode([SavedPlan].self, from: XCTUnwrap(context["plans"] as? Data))
        XCTAssertEqual(sent.map(\.name), ["Intervals", "Pace", "Unreadable"])
    }
}

extension WatchSyncPayloadBuilderTests {
    @MainActor
    func testWatchDraftSurvivesRefreshWithoutStartingOrReplacingPhoneHistory() throws {
        let storage = StorageManager.shared
        storage.resetForUITests()
        defer { storage.resetForUITests() }
        let old = SavedPlan(name: "Old", configData: try JSONEncoder().encode(PaceRunTraining(groups: [PaceRunGroup()])))
        storage.addPlan(old)
        let plan = SavedPlan(name: "AW1216", trainingType: .intervalTraining,
                             configData: try JSONEncoder().encode(QuickInterval(work: 10, rest: 15, rounds: 2).training))
        XCTAssertTrue(storage.stageWatchPlan(plan))
        XCTAssertEqual(storage.loadWatchPlans().map(\.id), [plan.id, old.id])
        XCTAssertEqual(storage.loadPlans().map(\.id), [old.id])
        XCTAssertTrue(storage.loadTrainingRecords().isEmpty)
        let group = IntervalGroup(athletes: ["private"])
        let team = SavedPlan(trainingType: .intervalTraining,
                             configData: try JSONEncoder().encode(IntervalTraining(groups: [group])))
        XCTAssertFalse(storage.stageWatchPlan(team))
        XCTAssertEqual(storage.loadWatchPlans().first?.id, plan.id)
        XCTAssertTrue(storage.stageWatchPlan(old))
        XCTAssertEqual(storage.loadWatchPlans().map(\.id), [old.id])
        storage.deletePlan(old)
        XCTAssertTrue(storage.loadWatchPlans().isEmpty)
    }
}

extension WatchSyncPayloadBuilderTests {
    @MainActor
    func testReceiptContextSurvivesLateReplyAndDoesNotConfirmANewerSend() async throws {
        let storage = StorageManager.shared
        storage.resetForUITests()
        defer { storage.resetForUITests() }
        let plan = SavedPlan(trainingType: .intervalTraining, configData: try JSONEncoder().encode(QuickInterval().training))
        let manager = PhoneConnectivityManager.shared
        var notifications = [String]()
        let observation = manager.receipts.sink { token, result in
            if result == .delivered { notifications.append(token) }
        }
        defer { observation.cancel() }
        let old = UUID(), current = UUID()
        func deliver(_ token: UUID, type: String = "plan_received", live: Bool = false) async {
            let receipt = ["type": type, "handoff": token.uuidString, "preparedID": plan.id.uuidString, "status": "ok"]
            if live { manager.session(.default, didReceiveMessage: receipt) }
            else { manager.session(.default, didReceiveApplicationContext: receipt) }
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        XCTAssertTrue(storage.stageWatchPlan(plan, token: old))
        XCTAssertTrue(storage.stageWatchPlan(plan, token: current))
        await deliver(old)
        await deliver(current, type: "record_saved")
        XCTAssertEqual(storage.watchPending, current.uuidString)
        await deliver(current)
        XCTAssertNil(storage.watchPending)
        await deliver(current, live: true)
        XCTAssertEqual(notifications, [current.uuidString])
    }

    @MainActor
    func testOnlyCurrentValidatedPlanAndAttemptCanClearPendingDelivery() throws {
        let storage = StorageManager.shared
        storage.resetForUITests()
        defer { storage.resetForUITests() }
        let plan = SavedPlan(trainingType: .intervalTraining, configData: try JSONEncoder().encode(QuickInterval().training))
        let first = UUID(), latest = UUID()
        XCTAssertTrue(storage.stageWatchPlan(plan, token: first))
        XCTAssertTrue(storage.stageWatchPlan(plan, token: latest))
        var receipt = ["status": "ok", "preparedID": plan.id.uuidString, "handoff": first.uuidString]
        XCTAssertFalse(storage.confirmWatchPlan(receipt))
        receipt["handoff"] = latest.uuidString
        receipt["preparedID"] = UUID().uuidString
        XCTAssertFalse(storage.confirmWatchPlan(receipt))
        receipt["preparedID"] = plan.id.uuidString
        receipt["status"] = "invalid"
        XCTAssertFalse(storage.confirmWatchPlan(receipt))
        XCTAssertEqual(storage.watchPending, latest.uuidString)
        receipt["status"] = "ok"
        XCTAssertTrue(storage.confirmWatchPlan(receipt))
        XCTAssertNil(storage.watchPending)
        XCTAssertFalse(storage.confirmWatchPlan(receipt))
        XCTAssertEqual(storage.loadWatchPlans().first?.id, plan.id)
    }
}
