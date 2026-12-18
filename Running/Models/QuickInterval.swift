import Foundation

/// A time-only session. One repeat ends with work, so a set break replaces
/// the last recovery. The same interval snapshot is usable by training history.
struct QuickInterval: Codable, Equatable {
    var work = 30
    var rest = 30
    var rounds = 8
    var sets = 1
    var setRest = 90
    var prepare = 5
    var pack = "sound_group_rim"

    static let examples = [
        Self(work: 20, rest: 10, rounds: 8),
        Self(),
        Self(work: 60, rest: 60, rounds: 6),
        Self(work: 180, rest: 120, rounds: 4)
    ]

    var isValid: Bool {
        (1...3599).contains(work) && (0...3599).contains(rest) && (1...99).contains(rounds)
            && (1...20).contains(sets) && (0...3599).contains(setRest) && (0...60).contains(prepare)
            && SoundType.sets.contains { $0.title == pack }
    }

    var sounds: [SoundType] {
        SoundType.sets.first { $0.title == pack }?.sounds ?? SoundType.rimCases
    }

    var group: IntervalGroup {
        let cues = sounds
        return IntervalGroup(name: "quick_timer".localized, colorHex: "#F0761A", runDistance: 0,
                             runTime: work, restTime: rest, repetitions: rounds, countdownSeconds: 3,
                             setCount: sets, setRestTime: Double(setRest), startSound: cues[0],
                             restSound: cues[2], endSound: cues[3])
    }

    var training: IntervalTraining {
        var snapshot = IntervalTraining(name: "quick_timer".localized, groups: [group], countdownSeconds: prepare)
        snapshot.isQuickTimer = true
        return snapshot
    }

    /// Restore the settings only. Repeating a session gets a fresh training ID.
    static func restored(from record: TrainingRecord) -> Self? {
        guard record.trainingType == .intervalTraining,
              record.configSnapshot.contains("\"isQuickTimer\""),
              let snapshot = try? JSONDecoder().decode(IntervalTraining.self, from: Data(record.configSnapshot.utf8)),
              snapshot.isQuickTimer == true, snapshot.groups.count == 1,
              let group = snapshot.groups.first, !group.isCustomRepeatsMode, group.runDistance == 0,
              let setRest = Int(exactly: group.effectiveSetRest),
              let pack = SoundType.sets.first(where: { $0.sounds.first == group.startSound }) else { return nil }
        let plan = Self(work: group.runTime, rest: group.restTime, rounds: group.repetitions,
                        sets: group.effectiveSetCount, setRest: setRest, prepare: snapshot.countdownSeconds,
                        pack: pack.title)
        return plan.isValid ? plan : nil
    }

    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let hour = s >= 3600 ? "\(s / 3600):" : ""
        return hour + String(format: "%02d:%02d", s / 60 % 60, s % 60)
    }
}

/// Only the preparation phase has negative times. Phase changes, visual
/// countdown and scheduled audio all refer to the same timeline.
struct QuickIntervalSchedule {
    struct Signal: Equatable {
        let time: Double
        let sound: SoundType
    }

    let training: IntervalTraining
    let timeline: WatchTrainingTimeline
    let signals: [Signal]

    init?(_ plan: QuickInterval) {
        guard plan.isValid else { return nil }
        let training = plan.training
        guard let group = training.groups.first,
              let timeline = WatchTrainingTimeline(interval: group, countdown: plan.prepare) else { return nil }
        self.training = training
        self.timeline = timeline
        var events: [Signal] = []
        let tick = plan.sounds[1]
        func countdown(until end: Double, length: Int) {
            for s in (0..<length).reversed() {
                events.append(Signal(time: end - Double(s + 1), sound: tick))
            }
        }
        countdown(until: 0, length: plan.prepare)
        var time = 0.0
        while time < timeline.duration {
            let step = timeline.reading(at: time)
            let work = step.phase == .run
            events.append(Signal(time: time, sound: work ? group.startSound : group.restSound))
            time += step.remaining
            if !work {
                // Never stack a countdown beep on the recovery cue.
                countdown(until: time, length: min(group.restCountdownLeadSeconds, step.seconds - 1))
            }
        }
        events.append(Signal(time: timeline.duration, sound: group.endSound))
        signals = events
    }

    var start: Double { -Double(training.countdownSeconds) }

    func record(at time: Double, userID: String, started: Date, end: Date) throws -> TrainingRecord? {
        guard time > 0 else { return nil }
        return try TrainingRecordFactory.makeRecord(for: training, userId: userID, sessionStartedAt: started,
                                                     endAt: end, completed: time >= timeline.duration,
                                                     trainingSeconds: min(time, timeline.duration))
    }
}
