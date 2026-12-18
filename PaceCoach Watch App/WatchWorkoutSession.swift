import Combine
import HealthKit
import OSLog

/// Keep the workout delegate alive across SwiftUI redraws. A refused or
/// interrupted session must not leave the wearer relying on wrist-down cues.
@MainActor
final class WatchWorkoutSession: NSObject, ObservableObject, HKWorkoutSessionDelegate {
    @Published private(set) var foregroundOnly = false
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private let logger = Logger(subsystem: "com.pacecoach.watch", category: "workout")

    func authorize() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let workout = HKObjectType.workoutType()
        if store.authorizationStatus(for: workout) == .notDetermined {
            let types: Set<HKSampleType> = [
                workout, HKQuantityType(.activeEnergyBurned),
                HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning)
            ]
            do {
                try await store.requestAuthorization(toShare: types, read: types)
            } catch {
                logger.error("Workout authorization failed: \(error.localizedDescription)")
                return false
            }
        }
        return store.authorizationStatus(for: workout) == .sharingAuthorized
    }

    func start(authorized: Bool) {
        foregroundOnly = !authorized
        guard authorized else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .running
        configuration.locationType = .outdoor
        do {
            let active = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let live = active.associatedWorkoutBuilder()
            live.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            session = active
            builder = live
            active.delegate = self
            let now = Date()
            active.startActivity(with: now)
            live.beginCollection(withStart: now) { [weak self, weak active] ok, error in
                guard !ok, let self, let active else { return }
                let code = (error as NSError?)?.code ?? 0
                Task { @MainActor in
                    self.logger.error("Workout collection failed code=\(code)")
                    self.lostSession(active)
                }
            }
        } catch {
            foregroundOnly = true
            logger.error("Workout start failed: \(error.localizedDescription)")
        }
    }

    func paused(_ paused: Bool) {
        if paused { session?.pause() } else { session?.resume() }
    }

    func end(save: Bool) {
        let live = builder
        let active = session
        session = nil
        builder = nil
        active?.end()
        guard let live else { return }
        guard save else { live.discardWorkout(); return }
        let logger = logger
        live.endCollection(withEnd: .now) { success, _ in
            guard success else {
                logger.error("Failed to end workout collection")
                live.discardWorkout()
                return
            }
            live.finishWorkout { _, error in
                if let error { logger.error("Workout save failed: \(error.localizedDescription)") }
            }
        }
    }

    private func lostSession(_ affected: HKWorkoutSession) {
        guard affected === session else { return }
        logger.error("Workout unavailable. Continuing with foreground timer")
        foregroundOnly = true
        end(save: false)
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let code = (error as NSError).code
        Task { @MainActor in
            logger.error("Workout session failed code=\(code)")
            lostSession(workoutSession)
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard workoutSession === session else { return }
            logger.info("Workout state=\(toState.rawValue) running=\(toState == .running)")
            if toState == .ended { lostSession(workoutSession) }
        }
    }
}
