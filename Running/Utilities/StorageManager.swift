import Foundation
import Combine

class StorageManager: ObservableObject {
    static let shared = StorageManager()
    private let defaults = UserDefaults.standard
    private let sync = CloudSyncManager.shared
    private var cancellables = Set<AnyCancellable>()

    private enum Keys {
        static let userId = "user_id"; static let user = "user"; static let settings = "user_settings"
        static let paceRunConfigs = "pace_run_configs"; static let intervalTrainings = "interval_trainings"
        static let trainingRecords = "training_records"; static let isLoggedIn = "is_logged_in"; static let isGuest = "is_guest"
        static let paceRunTraining = "pace_run_training"; static let intervalTraining = "interval_training_single"; static let savedPlans = "saved_plans"
        static let miniHurdleProfiles = "mini_hurdle_profiles"; static let selectedMiniHurdleProfileID = "selected_mini_hurdle_profile_id"
        static let watchDraft = "watch_draft"
        static let watchPending = "watch_pending_send"
        static let quickInterval = "quick_interval"
        static let metronome = "metronome"
        static let soundCueMigration = "sound_cue_migration_v1"
        static let athletes = "athletes"; static let fieldTestResults = "field_test_results"; static let fieldTestSettings = "field_test_settings"
    }
    private init() {
        observeCloudChanges()
    }
    @Published private(set) var recordsRevision = 0
    @Published var currentUser: User?
    @Published var isLoggedIn: Bool = false
    @Published var isGuest: Bool = false

    // MARK: - Cloud Change Observation

    private func observeCloudChanges() {
        NotificationCenter.default.publisher(for: .cloudDataDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    // MARK: - User

    func saveUser(_ user: User) {
        currentUser = user
        isLoggedIn = true
        isGuest = false
        if let data = try? JSONEncoder().encode(user) {
            defaults.set(data, forKey: Keys.user)
            defaults.set(user.id, forKey: Keys.userId)
            defaults.set(true, forKey: Keys.isLoggedIn)
            defaults.set(false, forKey: Keys.isGuest)
        }
        sync.initialSync()
    }

    func loadUser() {
        isLoggedIn = defaults.bool(forKey: Keys.isLoggedIn)
        isGuest = (defaults.object(forKey: Keys.isGuest) as? Bool) ?? false

        if let data = defaults.data(forKey: Keys.user),
           let user = try? JSONDecoder().decode(User.self, from: data) {
            currentUser = user
        } else {
            currentUser = nil
            if isLoggedIn {
                isLoggedIn = false
                defaults.set(false, forKey: Keys.isLoggedIn)
            }
        }

        if isLoggedIn, let userId = currentUser?.id, !userId.isEmpty {
            migrateLegacyDataIfNeeded(for: userId)
            sync.initialSync()
        }
    }

    func logout() {
        currentUser = nil
        isLoggedIn = false
        isGuest = false
        defaults.removeObject(forKey: Keys.user)
        defaults.removeObject(forKey: Keys.userId)
        defaults.set(false, forKey: Keys.isLoggedIn)
        defaults.set(false, forKey: Keys.isGuest)
    }

    /// Permanently delete current account data on this device, then log out.
    /// If the user is logged in, synced data buckets are also removed from iCloud KVS.
    func deleteCurrentAccount() {
        guard isLoggedIn, let userId = currentUser?.id, !userId.isEmpty else {
            logout()
            return
        }

        let baseKeysToDelete = [
            Keys.settings,
            Keys.paceRunConfigs,
            Keys.intervalTrainings,
            Keys.trainingRecords,
            Keys.paceRunTraining,
            Keys.intervalTraining,
            Keys.savedPlans,
            Keys.miniHurdleProfiles,
            Keys.selectedMiniHurdleProfileID,
            Keys.athletes,
            Keys.fieldTestResults,
            Keys.fieldTestSettings
        ]

        defaults.removeObject(forKey: scopedKey(Keys.watchDraft, userId: userId))
        defaults.removeObject(forKey: scopedKey(Keys.watchPending, userId: userId))
        defaults.removeObject(forKey: scopedKey(Keys.quickInterval, userId: userId))
        defaults.removeObject(forKey: scopedKey(Keys.metronome, userId: userId))
        for baseKey in baseKeysToDelete {
            let key = scopedKey(baseKey, userId: userId)
            defaults.removeObject(forKey: key)
            sync.remove(key: key)
        }

        logout()
    }

    func loginAsGuest() {
        currentUser = nil
        isGuest = true
        isLoggedIn = false
        defaults.removeObject(forKey: Keys.user)
        defaults.removeObject(forKey: Keys.userId)
        defaults.set(true, forKey: Keys.isGuest)
        defaults.set(false, forKey: Keys.isLoggedIn)
    }

    // MARK: - Settings

    func saveSettings(_ settings: UserSettings) {
        let key = scopedKey(Keys.settings)
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
            if shouldSyncToCloud {
                sync.push(key: key, data: data)
            }
        }
    }

    func loadSettings() -> UserSettings {
        if let data = loadData(for: Keys.settings),
           let settings = try? JSONDecoder().decode(UserSettings.self, from: data) {
            return settings
        }
        return UserSettings()
    }

    // MARK: - Pace Run Configs (legacy)

    func savePaceRunConfigs(_ configs: [PaceRunConfig]) {
        if let data = try? JSONEncoder().encode(configs) {
            defaults.set(data, forKey: scopedKey(Keys.paceRunConfigs))
        }
    }

    func loadPaceRunConfigs() -> [PaceRunConfig] {
        if let data = loadData(for: Keys.paceRunConfigs),
           let configs = try? JSONDecoder().decode([PaceRunConfig].self, from: data) {
            return configs
        }
        return []
    }

    func addPaceRunConfig(_ config: PaceRunConfig) {
        var configs = loadPaceRunConfigs()
        configs.append(config)
        savePaceRunConfigs(configs)
    }

    func deletePaceRunConfig(_ config: PaceRunConfig) {
        var configs = loadPaceRunConfigs()
        configs.removeAll { $0.id == config.id }
        savePaceRunConfigs(configs)
    }

    // MARK: - Interval Trainings (legacy)

    func saveIntervalTrainings(_ trainings: [IntervalTraining]) {
        if let data = try? JSONEncoder().encode(trainings) {
            defaults.set(data, forKey: scopedKey(Keys.intervalTrainings))
        }
    }

    func loadIntervalTrainings() -> [IntervalTraining] {
        if let data = loadData(for: Keys.intervalTrainings),
           let trainings = try? JSONDecoder().decode([IntervalTraining].self, from: data) {
            return trainings
        }
        return []
    }

    func addIntervalTraining(_ training: IntervalTraining) {
        var trainings = loadIntervalTrainings()
        trainings.append(training)
        saveIntervalTrainings(trainings)
    }

    func deleteIntervalTraining(_ training: IntervalTraining) {
        var trainings = loadIntervalTrainings()
        trainings.removeAll { $0.id == training.id }
        saveIntervalTrainings(trainings)
    }

    // MARK: - Setup persistence (single training config for each mode)

    func savePaceRunTraining(_ training: PaceRunTraining) {
        let key = scopedKey(Keys.paceRunTraining)
        if let data = try? JSONEncoder().encode(training) {
            defaults.set(data, forKey: key)
            if shouldSyncToCloud {
                sync.push(key: key, data: data)
            }
        }
    }

    func loadPaceRunTraining() -> PaceRunTraining? {
        guard let data = loadData(for: Keys.paceRunTraining) else { return nil }
        return try? JSONDecoder().decode(PaceRunTraining.self, from: data)
    }

    func saveIntervalTrainingSingle(_ training: IntervalTraining) {
        let key = scopedKey(Keys.intervalTraining)
        if let data = try? JSONEncoder().encode(training) {
            defaults.set(data, forKey: key)
            if shouldSyncToCloud {
                sync.push(key: key, data: data)
            }
        }
    }

    func loadIntervalTrainingSingle() -> IntervalTraining? {
        guard let data = loadData(for: Keys.intervalTraining) else { return nil }
        return try? JSONDecoder().decode(IntervalTraining.self, from: data)
    }

    // MARK: - Training Records

    func saveTrainingRecords(_ records: [TrainingRecord]) {
        let key = scopedKey(Keys.trainingRecords)
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: key)
            recordsRevision &+= 1
            if shouldSyncToCloud {
                sync.push(key: key, data: data)
            }
        }
    }

    func loadTrainingRecords() -> [TrainingRecord] {
        if let data = loadData(for: Keys.trainingRecords),
           let records = try? JSONDecoder().decode([TrainingRecord].self, from: data) {
            return records.sorted { $0.createdAt > $1.createdAt }
        }
        return []
    }

    func addTrainingRecord(_ record: TrainingRecord) {
        var records = loadTrainingRecords()
        records.append(record)
        saveTrainingRecords(records)
    }

    func deleteTrainingRecord(_ record: TrainingRecord) {
        var records = loadTrainingRecords()
        records.removeAll { $0.id == record.id }
        saveTrainingRecords(records)
    }

    // MARK: - Sound cue migration (one-time)

    /// Groups created before the cue split stored the same whistle for go,
    /// split and finish, so the console repeated one blast. Only a group where
    /// all three cues are still the untouched legacy default is rewritten;
    /// any group the user already customised is left exactly as it is.
    func migrateLegacySoundCuesIfNeeded() {
        let flagKey = scopedKey(Keys.soundCueMigration)
        guard !defaults.bool(forKey: flagKey) else { return }

        if var training = loadPaceRunTraining(), migratePaceRunCues(&training) {
            savePaceRunTraining(training)
        }
        if var training = loadIntervalTrainingSingle(), migrateIntervalCues(&training) {
            saveIntervalTrainingSingle(training)
        }

        var plans = loadPlans()
        var plansChanged = false
        for idx in plans.indices {
            switch plans[idx].trainingType {
            case .paceRun:
                if var training = try? JSONDecoder().decode(PaceRunTraining.self, from: plans[idx].configData),
                   migratePaceRunCues(&training),
                   let data = try? JSONEncoder().encode(training) {
                    plans[idx].configData = data
                    plansChanged = true
                }
            case .intervalTraining:
                if var training = try? JSONDecoder().decode(IntervalTraining.self, from: plans[idx].configData),
                   migrateIntervalCues(&training),
                   let data = try? JSONEncoder().encode(training) {
                    plans[idx].configData = data
                    plansChanged = true
                }
            }
        }
        if plansChanged { savePlans(plans) }

        defaults.set(true, forKey: flagKey)
    }

    @discardableResult
    private func migratePaceRunCues(_ training: inout PaceRunTraining) -> Bool {
        var changed = false
        for idx in training.groups.indices {
            let group = training.groups[idx]
            guard group.startSound == .whistleShort,
                  group.segmentSound == .whistleShort,
                  group.endSound == .whistleShort else { continue }
            training.groups[idx].startSound = .startTriad
            training.groups[idx].segmentSound = .splitTick
            training.groups[idx].endSound = .finishArpeggio
            changed = true
        }
        return changed
    }

    @discardableResult
    private func migrateIntervalCues(_ training: inout IntervalTraining) -> Bool {
        var changed = false
        for idx in training.groups.indices {
            let group = training.groups[idx]
            guard group.startSound == .whistleShort,
                  group.restSound == .whistleShort,
                  group.endSound == .whistleShort else { continue }
            training.groups[idx].startSound = .startTriad
            training.groups[idx].restSound = .restBell
            training.groups[idx].endSound = .finishArpeggio
            changed = true
        }
        return changed
    }

    // MARK: - Saved Plans

    // A handoff is the latest selection, not a completed or started phone workout.
    // Keep it through context refreshes, manual pulls and relaunches.
    var watchDraft: SavedPlan? {
        guard let data = defaults.data(forKey: scopedKey(Keys.watchDraft)) else { return nil }
        return try? JSONDecoder().decode(SavedPlan.self, from: data)
    }

    var watchPending: String? { defaults.string(forKey: scopedKey(Keys.watchPending)) }

    @discardableResult
    func confirmWatchPlan(_ reply: [String: Any]) -> Bool {
        guard let token = watchPending, let draft = watchDraft,
              reply["status"] as? String == "ok",
              reply["preparedID"] as? String == draft.id.uuidString,
              reply["handoff"] as? String == token else { return false }
        objectWillChange.send()
        defaults.removeObject(forKey: scopedKey(Keys.watchPending))
        return true
    }

    func stageWatchPlan(_ plan: SavedPlan, token: UUID = UUID()) -> Bool {
        guard !WatchTrainingTimeline.choices(for: plan).isEmpty,
              let data = try? JSONEncoder().encode(plan) else { return false }
        objectWillChange.send()
        defaults.set(data, forKey: scopedKey(Keys.watchDraft))
        defaults.set(token.uuidString, forKey: scopedKey(Keys.watchPending))
        return true
    }

    func loadWatchPlans() -> [SavedPlan] {
        let plans = loadPlans()
        guard let draft = watchDraft else { return plans }
        return [draft] + plans.filter { $0.id != draft.id && $0.configData != draft.configData }
    }

    func savePlans(_ plans: [SavedPlan]) {
        let key = scopedKey(Keys.savedPlans)
        if let data = try? JSONEncoder().encode(plans) {
            defaults.set(data, forKey: key)
            if shouldSyncToCloud {
                sync.push(key: key, data: data)
            }
            // Sync plans to Watch whenever local plans change
            PhoneConnectivityManager.shared.syncPlansToWatch()
        }
    }

    func loadPlans() -> [SavedPlan] {
        if let data = loadData(for: Keys.savedPlans),
           let plans = try? JSONDecoder().decode([SavedPlan].self, from: data) {
            return plans.sorted { lhs, rhs in
                if lhs.lastUsedAt == rhs.lastUsedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
                return lhs.lastUsedAt > rhs.lastUsedAt
            }
        }
        return []
    }
    func addPlan(_ plan: SavedPlan) { var plans = loadPlans(); plans.append(plan); savePlans(plans) }
    func deletePlan(_ plan: SavedPlan) {
        if watchDraft?.id == plan.id {
            defaults.removeObject(forKey: scopedKey(Keys.watchDraft))
            defaults.removeObject(forKey: scopedKey(Keys.watchPending))
        }
        savePlans(loadPlans().filter { $0.id != plan.id })
    }
    func updatePlan(_ plan: SavedPlan) { var plans = loadPlans(); if let idx = plans.firstIndex(where: { $0.id == plan.id }) { plans[idx] = plan }; savePlans(plans) }

    // Regenerating the same session assigns new IDs to the plan, groups
    // and custom steps. Keep all coaching inputs, including order and names.
    private static func planContent(_ data: Data) -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["groups"] is [[String: Any]] else { return data }
        func content(_ value: Any) -> Any {
            if let fields = value as? [String: Any] {
                return fields.filter { !["id", "createdAt", "updatedAt"].contains($0.key) }.mapValues(content)
            }
            if let list = value as? [Any] { return list.map(content) }
            return value
        }
        return (try? JSONSerialization.data(withJSONObject: content(object), options: .sortedKeys)) ?? data
    }

    @discardableResult
    func upsertPlan(
        name: String,
        trainingType: TrainingType,
        configData: Data,
        lastUsedAt: Date = Date()
    ) -> SavedPlan {
        var plans = loadPlans()
        let content = Self.planContent(configData)
        if let idx = plans.firstIndex(where: {
            $0.trainingType == trainingType && ($0.configData == configData || Self.planContent($0.configData) == content)
        }) {
            plans[idx].name = name
            plans[idx].updatedAt = lastUsedAt
            plans[idx].lastUsedAt = lastUsedAt
            let updated = plans[idx]
            savePlans(plans)
            return updated
        }

        let newPlan = SavedPlan(
            name: name,
            trainingType: trainingType,
            configData: configData,
            createdAt: lastUsedAt,
            updatedAt: lastUsedAt,
            lastUsedAt: lastUsedAt
        )
        plans.append(newPlan)
        savePlans(plans)
        return newPlan
    }

    func touchPlanUsage(_ planId: UUID, at date: Date = Date()) {
        var plans = loadPlans()
        guard let idx = plans.firstIndex(where: { $0.id == planId }) else { return }
        plans[idx].updatedAt = max(plans[idx].updatedAt, date)
        plans[idx].lastUsedAt = date
        savePlans(plans)
    }

    // MARK: - Mini Hurdle Athlete Profiles

    func saveMiniHurdleProfiles(_ profiles: [MiniHurdleAthleteProfile]) {
        let key = scopedKey(Keys.miniHurdleProfiles)
        let sortedProfiles = sortMiniHurdleProfiles(profiles)
        if let data = try? JSONEncoder().encode(sortedProfiles) {
            defaults.set(data, forKey: key)
            if shouldSyncToCloud {
                sync.push(key: key, data: data)
            }
        }

        if let selectedID = loadSelectedMiniHurdleProfileID(),
           sortedProfiles.contains(where: { $0.id == selectedID }) == false {
            saveSelectedMiniHurdleProfileID(nil)
        }
    }

    func loadMiniHurdleProfiles() -> [MiniHurdleAthleteProfile] {
        if let data = loadData(for: Keys.miniHurdleProfiles),
           let profiles = try? JSONDecoder().decode([MiniHurdleAthleteProfile].self, from: data) {
            return sortMiniHurdleProfiles(profiles)
        }
        return []
    }

    @discardableResult
    func upsertMiniHurdleProfile(_ profile: MiniHurdleAthleteProfile) -> MiniHurdleAthleteProfile {
        var profiles = loadMiniHurdleProfiles()
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
        saveMiniHurdleProfiles(profiles)
        return profile
    }

    func deleteMiniHurdleProfile(_ profileID: UUID) {
        var profiles = loadMiniHurdleProfiles()
        profiles.removeAll { $0.id == profileID }
        saveMiniHurdleProfiles(profiles)

        if loadSelectedMiniHurdleProfileID() == profileID {
            saveSelectedMiniHurdleProfileID(nil)
        }
    }

    func saveSelectedMiniHurdleProfileID(_ profileID: UUID?) {
        let key = scopedKey(Keys.selectedMiniHurdleProfileID)
        guard let profileID else {
            defaults.removeObject(forKey: key)
            if shouldSyncToCloud {
                sync.remove(key: key)
            }
            return
        }

        if let data = try? JSONEncoder().encode(profileID) {
            defaults.set(data, forKey: key)
            if shouldSyncToCloud {
                sync.push(key: key, data: data)
            }
        }
    }

    func loadSelectedMiniHurdleProfileID() -> UUID? {
        guard let data = loadData(for: Keys.selectedMiniHurdleProfileID) else { return nil }
        return try? JSONDecoder().decode(UUID.self, from: data)
    }

    // MARK: - Athletes (roster)

    func saveAthletes(_ athletes: [Athlete]) {
        let key = scopedKey(Keys.athletes)
        if let data = try? JSONEncoder().encode(athletes) {
            defaults.set(data, forKey: key)
            if shouldSyncToCloud {
                sync.push(key: key, data: data)
            }
        }
    }

    func loadAthletes() -> [Athlete] {
        if let data = loadData(for: Keys.athletes),
           let athletes = try? JSONDecoder().decode([Athlete].self, from: data) {
            return sortAthletes(athletes)
        }
        return []
    }

    @discardableResult
    func upsertAthlete(_ athlete: Athlete) -> Athlete {
        var stored = athlete
        stored.name = Athlete.trimmed(athlete.name)
        stored.number = Athlete.trimmed(athlete.number)
        stored.updatedAt = Date()
        var athletes = loadAthletes()
        if let idx = athletes.firstIndex(where: { $0.id == stored.id }) {
            athletes[idx] = stored
        } else {
            athletes.append(stored)
        }
        saveAthletes(athletes)
        return stored
    }

    /// Removes the athlete together with every result they own, so no score is
    /// left pointing at a name that no longer exists. The caller confirms the
    /// count first.
    func deleteAthlete(_ athleteID: UUID) {
        let remaining = loadAthletes().filter { $0.id != athleteID }
        saveAthletes(remaining)
        let results = loadFieldTestResults()
        let kept = results.filter { $0.athleteID != athleteID }
        if kept.count != results.count {
            saveFieldTestResults(kept)
        }
    }

    func fieldTestResultCount(athleteID: UUID) -> Int {
        loadFieldTestResults().filter { $0.athleteID == athleteID }.count
    }

    // MARK: - Field test results

    func saveFieldTestResults(_ results: [FieldTestResult]) {
        let key = scopedKey(Keys.fieldTestResults)
        if let data = try? JSONEncoder().encode(results) {
            defaults.set(data, forKey: key)
            if shouldSyncToCloud {
                sync.push(key: key, data: data)
            }
        }
    }

    func loadFieldTestResults() -> [FieldTestResult] {
        if let data = loadData(for: Keys.fieldTestResults),
           let results = try? JSONDecoder().decode([FieldTestResult].self, from: data) {
            return results.sorted { lhs, rhs in
                if lhs.date == rhs.date { return lhs.createdAt > rhs.createdAt }
                return lhs.date > rhs.date
            }
        }
        return []
    }

    /// Keeps the results and marks the athletes with the speeds the sittings measured.
    func addFieldTestResults(_ results: [FieldTestResult]) {
        guard !results.isEmpty else { return }
        saveFieldTestResults(loadFieldTestResults() + results)
        saveAthletes(FieldTestMarker.applying(results, to: loadAthletes()))
    }

    func deleteFieldTestResults(_ ids: [UUID]) {
        let deleting = Set(ids)
        let results = loadFieldTestResults()
        let removed = results.filter { deleting.contains($0.id) }
        guard !removed.isEmpty else { return }
        let remaining = results.filter { !deleting.contains($0.id) }
        let athletes = loadAthletes()
        let restored = FieldTestMarker.removing(removed, keeping: remaining, from: athletes)
        saveFieldTestResults(remaining)
        if restored != athletes { saveAthletes(restored) }
    }

    // MARK: - Field test setup

    func saveFieldTestSettings(_ settings: FieldTestSettings) {
        let key = scopedKey(Keys.fieldTestSettings)
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
            if shouldSyncToCloud {
                sync.push(key: key, data: data)
            }
        }
    }

    func loadFieldTestSettings() -> FieldTestSettings {
        if let data = loadData(for: Keys.fieldTestSettings),
           let settings = try? JSONDecoder().decode(FieldTestSettings.self, from: data) {
            return settings
        }
        return FieldTestSettings()
    }

    // Device-local preferences, separate for each user and guest.
    var quickInterval: QuickInterval {
        get {
            guard let data = defaults.data(forKey: scopedKey(Keys.quickInterval)),
                  let plan = try? JSONDecoder().decode(QuickInterval.self, from: data),
                  plan.isValid else { return QuickInterval() }
            return plan
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: scopedKey(Keys.quickInterval)) }
    }

    var metronome: MetronomeSettings {
        get {
            guard let data = defaults.data(forKey: scopedKey(Keys.metronome)),
                  let settings = try? JSONDecoder().decode(MetronomeSettings.self, from: data),
                  settings.isValid else { return MetronomeSettings() }
            return settings
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: scopedKey(Keys.metronome)) }
    }

    // MARK: - Reset

    func resetForUITests() {
        let keysToClear = [
            Keys.userId,
            Keys.user,
            Keys.isLoggedIn,
            Keys.isGuest,
            "app_language"
        ]
        keysToClear.forEach { defaults.removeObject(forKey: $0) }

        let scopedPrefixes = [
            "\(Keys.watchDraft)::", "\(Keys.watchPending)::", "\(Keys.quickInterval)::", "\(Keys.metronome)::",
            "\(Keys.settings)::",
            "\(Keys.paceRunConfigs)::",
            "\(Keys.intervalTrainings)::",
            "\(Keys.trainingRecords)::",
            "\(Keys.paceRunTraining)::",
            "\(Keys.intervalTraining)::",
            "\(Keys.savedPlans)::",
            "\(Keys.miniHurdleProfiles)::",
            "\(Keys.selectedMiniHurdleProfileID)::",
            "\(Keys.soundCueMigration)::",
            "\(Keys.athletes)::",
            "\(Keys.fieldTestResults)::",
            "\(Keys.fieldTestSettings)::"
        ]
        for key in defaults.dictionaryRepresentation().keys {
            if scopedPrefixes.contains(where: { key.hasPrefix($0) }) {
                defaults.removeObject(forKey: key)
            }
        }

        defaults.removeObject(forKey: Keys.watchDraft)
        defaults.removeObject(forKey: Keys.watchPending)
        defaults.removeObject(forKey: Keys.quickInterval)
        defaults.removeObject(forKey: Keys.metronome)

        // Keep clearing legacy unscoped keys for backward compatibility in tests.
        defaults.removeObject(forKey: Keys.settings)
        defaults.removeObject(forKey: Keys.paceRunConfigs)
        defaults.removeObject(forKey: Keys.intervalTrainings)
        defaults.removeObject(forKey: Keys.trainingRecords)
        defaults.removeObject(forKey: Keys.paceRunTraining)
        defaults.removeObject(forKey: Keys.intervalTraining)
        defaults.removeObject(forKey: Keys.savedPlans)
        defaults.removeObject(forKey: Keys.miniHurdleProfiles)
        defaults.removeObject(forKey: Keys.selectedMiniHurdleProfileID)
        defaults.removeObject(forKey: Keys.soundCueMigration)
        defaults.removeObject(forKey: Keys.athletes)
        defaults.removeObject(forKey: Keys.fieldTestResults)
        defaults.removeObject(forKey: Keys.fieldTestSettings)

        currentUser = nil
        isLoggedIn = false
        isGuest = false
    }

    func seedMiniHurdleProfilesForUITestsIfNeeded() {
        guard AppRuntimeConfiguration.miniHurdleSeedScenario() == .athleteProfiles else { return }

        let athleteAID = UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID()
        let athleteBID = UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID()
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let profiles = [
            MiniHurdleAthleteProfile(
                id: athleteAID,
                name: "AthleteA",
                profile: .women,
                greaterTrochanterLength: 0.86,
                measurementUnit: .centimeters,
                strategyKind: .mannRecommended,
                customRatio: nil,
                updatedAt: baseDate,
                lastUsedAt: baseDate.addingTimeInterval(60)
            ),
            MiniHurdleAthleteProfile(
                id: athleteBID,
                name: "AthleteB",
                profile: .men,
                greaterTrochanterLength: 0.92,
                measurementUnit: .centimeters,
                strategyKind: .clarkRange,
                customRatio: nil,
                updatedAt: baseDate.addingTimeInterval(30),
                lastUsedAt: baseDate.addingTimeInterval(120)
            )
        ]

        saveMiniHurdleProfiles(profiles)
        saveSelectedMiniHurdleProfileID(athleteBID)
    }

    /// A squad and a couple of test days, for walking the field test screens
    /// in a UI test. The roster is only written when asked for or still empty.
    func seedFieldTestsForUITestsIfNeeded() {
        let seedsRoster = AppRuntimeConfiguration.shouldSeedRoster()
        let seedsResults = AppRuntimeConfiguration.shouldSeedFieldTestResults()
        guard seedsRoster || seedsResults else { return }

        if seedsRoster || loadAthletes().isEmpty {
            // Name, jersey, MAS, MSS, VIFT. One athlete has no VIFT, so the
            // generator's "not grouped yet" state can be walked too.
            let squad: [(String, String, Double?, Double?, Double?)] = [
                ("李明", "7", 4.44, 7.30, 5.62), ("王强", "12", 4.90, 8.10, 5.80), ("张伟", "23", 3.75, 7.60, 4.50),
                ("赵磊", "5", 4.64, 7.20, 5.57), ("陈浩", "11", 3.70, 7.65, 4.44), ("刘洋", "8", 3.83, 7.00, 4.60),
                ("杨帆", "9", 4.30, 7.10, 5.05), ("黄鑫", "4", 4.20, 7.40, 4.79), ("周杰", "15", 3.58, 6.90, nil),
                ("吴磊", "21", 4.35, 7.35, 5.20)
            ]
            // The speeds carry days of their own, so the roster and the generator
            // show figures of every age: today's, yesterday's, weeks old.
            let now = Date()
            saveAthletes(squad.enumerated().map { index, entry in
                func ago(_ days: Int) -> Date { Calendar.current.date(byAdding: .day, value: -days, to: now) ?? now }
                return Athlete(id: Self.seededID(index), name: entry.0, number: entry.1, mas: entry.2, mss: entry.3, vift: entry.4,
                               masTestedAt: entry.2 == nil ? nil : ago(12 + index % 4),
                               mssTestedAt: entry.3 == nil ? nil : ago(45),
                               viftTestedAt: entry.4 == nil ? nil : ago(index % 3))
            })
        }
        guard seedsResults else { return }

        let athletes = loadAthletes()
        guard !athletes.isEmpty else { return }
        let calendar = Calendar.current
        var results: [FieldTestResult] = []
        for (index, athlete) in athletes.prefix(10).enumerated() {
            let spread = index % 5
            let sittings: [(daysAgo: Int, kind: FieldTestKind, segments: Int)] = [
                (-40, .yoyoIR1, 56 + spread * 4), (-6, .yoyoIR1, 62 + spread * 4), (-3, .ift28m, 14 + spread)
            ]
            for sitting in sittings {
                guard let day = calendar.date(byAdding: .day, value: sitting.daysAgo, to: Date()),
                      let date = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day) else { continue }
                let test = FieldTestProtocol.of(sitting.kind)
                results.append(FieldTestResult(
                    id: Self.seededID(100 + results.count), kind: sitting.kind, athleteID: athlete.id, date: date,
                    score: test.score(completedSegments: sitting.segments)
                ))
            }
        }
        // Fixed IDs, so launching with the flag twice does not double the sittings.
        let existing = loadFieldTestResults()
        let existingIDs = Set(existing.map(\.id))
        saveFieldTestResults(existing + results.filter { !existingIDs.contains($0.id) })
    }

    private static func seededID(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "F1E1D000-0000-0000-0000-%012d", number)) ?? UUID()
    }

    // MARK: - Internal Helpers

    private var shouldSyncToCloud: Bool {
        isLoggedIn && currentUser != nil
    }

    private func scopedKey(_ baseKey: String, userId: String? = nil) -> String {
        let resolvedUserId = userId ?? currentUser?.id
        guard let resolvedUserId, !resolvedUserId.isEmpty else {
            return baseKey
        }
        return "\(baseKey)::\(resolvedUserId)"
    }

    private func loadData(for baseKey: String) -> Data? {
        if shouldUseScopedStorage {
            return defaults.data(forKey: scopedKey(baseKey))
        }
        return defaults.data(forKey: baseKey)
    }

    private var shouldUseScopedStorage: Bool {
        guard isLoggedIn, let user = currentUser else { return false }
        return !user.id.isEmpty
    }

    private func migrateLegacyDataIfNeeded(for userId: String) {
        let baseKeys = [
            Keys.settings,
            Keys.paceRunConfigs,
            Keys.intervalTrainings,
            Keys.trainingRecords,
            Keys.paceRunTraining,
            Keys.intervalTraining,
            Keys.savedPlans,
            Keys.miniHurdleProfiles,
            Keys.selectedMiniHurdleProfileID,
            Keys.athletes,
            Keys.fieldTestResults,
            Keys.fieldTestSettings
        ]

        for baseKey in baseKeys {
            let destinationKey = scopedKey(baseKey, userId: userId)
            if defaults.object(forKey: destinationKey) == nil,
               let legacyObject = defaults.object(forKey: baseKey) {
                defaults.set(legacyObject, forKey: destinationKey)
            }
        }
    }

    private func sortMiniHurdleProfiles(_ profiles: [MiniHurdleAthleteProfile]) -> [MiniHurdleAthleteProfile] {
        profiles.sorted { lhs, rhs in
            if lhs.lastUsedAt == rhs.lastUsedAt {
                if lhs.updatedAt == rhs.updatedAt {
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.lastUsedAt > rhs.lastUsedAt
        }
    }

    /// A roster is scanned for a name, so it keeps one fixed order instead of
    /// reshuffling after every test.
    private func sortAthletes(_ athletes: [Athlete]) -> [Athlete] {
        athletes.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
        }
    }
}
