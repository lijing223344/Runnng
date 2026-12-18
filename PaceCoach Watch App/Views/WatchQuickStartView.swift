import SwiftUI

/// A short workout can be set up at the track without a synced plan. Keep
/// the last choices on this watch, separately from the iPhone plan library.
struct WatchQuickStartView: View {
    @AppStorage("quick.interval") private var interval = true
    @AppStorage("quick.seconds") private var seconds = 30
    @AppStorage("quick.rest") private var rest = 30
    @AppStorage("quick.reps") private var reps = 6
    @AppStorage("quick.countdown") private var countdown = 3
    @AppStorage("quick.metres") private var metres = 100

    var body: some View {
        let plan = makePlan()
        VStack(spacing: 4) {
            List {
                Picker("watch_type".localized, selection: $interval) {
                    Text("interval_training".localized).tag(true)
                    Text("pace_run".localized).tag(false)
                }
                .pickerStyle(.navigationLink)
                choice(interval ? "run_time" : "segment_time", $seconds, 1...300, unit: "seconds")
                if interval {
                    choice("rest_time", $rest, 0...300, unit: "seconds")
                } else {
                    Picker("segment_distance".localized, selection: $metres) {
                        ForEach([10, 20, 25, 40, 50, 60, 80, 100, 150, 200, 250, 300, 400, 500, 800, 1000], id: \.self) {
                            Text("\($0) \("unit_meter_short".localized)").tag($0)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }
                choice(interval ? "watch_repeat_count" : "watch_segment_count", $reps, 1...100)
                choice("countdown", $countdown, 1...60, unit: "seconds")
                if let plan {
                    NavigationLink {
                        WatchTrainingLaunchView(plan: plan, isLocal: true)
                    } label: {
                        Label("preview".localized, systemImage: "eye")
                    }
                }
            }
            .listStyle(.plain)
            if let plan, let selection = WatchTrainingTimeline.choices(for: plan).first {
                WatchStartButton(plan: plan, selection: selection, isLocal: true)
                    .padding(.horizontal, 10)
            }
        }
        .padding(.bottom, 12)
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle("quick_start".localized)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, unit: String? = nil) -> some View {
        Picker(title.localized, selection: value) {
            ForEach(range, id: \.self) { number in
                Text(String(number) + (unit.map { " " + $0.localized } ?? "")).tag(number)
            }
        }
        .pickerStyle(.navigationLink)
    }

    private func makePlan() -> SavedPlan? {
        let encoder = JSONEncoder()
        let unit = "seconds".localized
        if interval {
            let title = "\(reps) × \(seconds)/\(rest) \(unit)"
            let group = IntervalGroup(name: title, runDistance: 0, runTime: seconds, restTime: rest, repetitions: reps)
            guard let data = try? encoder.encode(IntervalTraining(name: title, groups: [group], countdownSeconds: countdown)) else { return nil }
            return SavedPlan(name: title, trainingType: .intervalTraining, configData: data)
        }
        let title = "\(metres) \("unit_meter_short".localized) · \(seconds) \(unit)"
        let group = PaceRunGroup(name: title, totalDistance: metres * reps,
                                 segmentDistance: metres, totalTime: Double(seconds * reps))
        guard let data = try? encoder.encode(PaceRunTraining(name: title, groups: [group], countdownSeconds: countdown)) else { return nil }
        return SavedPlan(name: title, trainingType: .paceRun, configData: data)
    }
}
