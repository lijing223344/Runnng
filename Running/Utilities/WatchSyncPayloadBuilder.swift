import Foundation

enum WatchSyncPayloadBuilder {
    static func makeContext(plans: [SavedPlan], settings: UserSettings) -> [String: Any] {
        var context: [String: Any] = [:]

        if let plansData = try? JSONEncoder().encode(runnableOnWatch(plans)) {
            context["plans"] = plansData
        }

        context["language"] = settings.language
        context["vibrationEnabled"] = settings.soundConfig.vibrationEnabled
        context["soundVolume"] = settings.soundConfig.volume

        return context
    }

    /// The plans the watch can run as they are.
    static func runnableOnWatch(_ plans: [SavedPlan]) -> [SavedPlan] {
        plans.filter(WatchPlanPolicy.includes)
    }
}
