import SwiftUI

/// Watch home screen — shows synced training plans.
struct WatchHomeView: View {
    @EnvironmentObject var connectivity: WatchConnectivityManager
    @AppStorage("app_language") private var language = "system"

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    WatchQuickStartView()
                } label: {
                    Label("quick_start".localized, systemImage: "timer")
                        .font(.headline)
                        .foregroundStyle(WDS.Colors.success)
                }
                .accessibilityIdentifier("watch_quick_start")

                ForEach(sortedPlans) { plan in
                    NavigationLink {
                        WatchTrainingLaunchView(plan: plan)
                    } label: {
                        PlanRowView(plan: plan)
                    }
                }

                if connectivity.pendingCount > 0 {
                    Label("watch_pending".localized(with: connectivity.pendingCount), systemImage: "clock")
                        .font(.caption2)
                        .foregroundStyle(WDS.Colors.warning)
                        .listRowBackground(Color.clear)
                } else if sortedPlans.isEmpty {
                    Text("watch_sync_offline".localized)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                Button {
                    connectivity.syncNow()
                } label: {
                    Label("watch_sync".localized, systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(!connectivity.isReachable)
            }
            .navigationTitle("PaceCoach")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: language) { _, _ in WatchLocalizationManager.shared.refresh() }
        }
        .onAppear { connectivity.requestPlansSync() }
    }

    private var sortedPlans: [SavedPlan] {
        connectivity.receivedPlans.sorted { $0.lastUsedAt > $1.lastUsedAt }
    }
}

// MARK: - Plan Row

struct PlanRowView: View {
    let plan: SavedPlan

    var body: some View {
        HStack(spacing: WDS.Space.md) {
            Image(systemName: plan.trainingType == .paceRun ? "figure.run" : "repeat")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(plan.name.isEmpty ? defaultName : plan.name)
                    .font(WDS.Typo.cardTitle)
                    .foregroundColor(WDS.Colors.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)

                if !plan.name.isEmpty && plan.name != typeLabel {
                    Text(typeLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var accentColor: Color {
        plan.trainingType == .paceRun ? WDS.Colors.paceRun : WDS.Colors.interval
    }

    private var typeLabel: String {
        plan.trainingType == .paceRun ? "pace_run".localized : "interval_training".localized
    }

    private var defaultName: String {
        plan.trainingType == .paceRun ? "pace_run".localized : "interval_training".localized
    }
}
