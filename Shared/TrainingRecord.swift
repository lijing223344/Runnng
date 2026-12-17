import Foundation

/// Shared wire and disk format. Keep wall-clock dates for the history row.
/// New sessions also report time on the training clock, including prescribed
/// rests but excluding preparation and pauses. Old sessions have dates only.
struct TrainingRecord: Codable, Identifiable {
    var id: UUID
    var userId: String
    var trainingType: TrainingType
    var configId: UUID
    var configSnapshot: String
    var startTime: Date
    var endTime: Date
    var completed: Bool
    var createdAt: Date
    var trainingSeconds: TimeInterval?

    var duration: TimeInterval {
        max(0, trainingSeconds ?? endTime.timeIntervalSince(startTime))
    }

    init(id: UUID = UUID(), userId: String = "", trainingType: TrainingType = .paceRun,
         configId: UUID = UUID(), configSnapshot: String = "", startTime: Date = Date(),
         endTime: Date = Date(), completed: Bool = false, createdAt: Date = Date(),
         trainingSeconds: TimeInterval? = nil) {
        self.id = id
        self.userId = userId
        self.trainingType = trainingType
        self.configId = configId
        self.configSnapshot = configSnapshot
        self.startTime = startTime
        self.endTime = endTime
        self.completed = completed
        self.createdAt = createdAt
        self.trainingSeconds = trainingSeconds
    }
}

/// Keep the secondary channel small. The durable queue and normal transports
/// still carry larger snapshots, which must not crowd out a plan receipt.
enum WatchRecordHandoff {
    static func next(in records: [TrainingRecord]) -> Data? {
        for record in records {
            if let data = try? JSONEncoder().encode(record), data.count <= 32 * 1024 {
                return data
            }
        }
        return nil
    }
}
