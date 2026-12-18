import SwiftUI

/// Watch home screen — shows synced training plans.
struct WatchHomeView: View {
    @State private var showOfflineHelp = false
    @EnvironmentObject var connectivity: WatchConnectivityManager
    @AppStorage("app_language") private var language = "system"

    var body: some View {
        NavigationStack {
            List {
                Button {
                    connectivity.syncNow()
                    showOfflineHelp = !connectivity.isSyncing && !connectivity.isReachable && !connectivity.receivedPlans.isEmpty
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                syncLabel
                                Spacer(minLength: 4)
                                connectionLabel
                            }.fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading) {
                                syncLabel
                                connectionLabel
                            }
                        }
                        if connectivity.pendingCount > 0 {
                            Text("watch_pending".localized(with: connectivity.pendingCount))
                                .font(.caption2)
                                .foregroundStyle(WDS.Colors.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
                .accessibilityHint(connectivity.isReachable ? "" : "watch_sync_offline".localized)
                .alert("sync_offline".localized, isPresented: $showOfflineHelp) {
                    Button("watch_done".localized, role: .cancel) {}
                } message: {
                    Text("watch_sync_offline".localized)
                }
                .accessibilityIdentifier("watch_sync")

                if let latest { planButton(latest, latest: true) }
                NavigationLink {
                    WatchQuickStartView()
                } label: {
                    Label("watch_new".localized, systemImage: "plus.circle")
                        .font(.headline)
                        .foregroundStyle(WDS.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44)
                }
                .accessibilityHint("watch_new_hint".localized)
                .accessibilityIdentifier("watch_quick_start")

                if connectivity.receivedPlans.isEmpty {
                    Text((connectivity.isReachable ? "watch_no_plans" : "watch_sync_offline").localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(history) { plan in planButton(plan) }
                }
            }
            // The stack owns the snapshot even if a phone refresh removes its row.
            .navigationDestination(for: SavedPlan.self) { plan in
                WatchTrainingLaunchView(plan: plan)
            }
            .navigationTitle("PaceCoach")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: connectivity.isReachable) { _, reachable in
                if reachable { showOfflineHelp = false }
            }
            .onChange(of: language) { _, _ in WatchLocalizationManager.shared.refresh() }
        }
        .onAppear { connectivity.requestPlansSync() }
    }

    private var syncLabel: some View {
        Label("watch_sync".localized, systemImage: "arrow.triangle.2.circlepath")
            .font(.headline)
    }

    private var connectionLabel: some View {
        let label = connectivity.isReachable ? "watch_connected" : "sync_offline"
        let color = connectivity.isReachable ? WDS.Colors.success : WDS.Colors.warning
        return Text((connectivity.isSyncing ? "sync_syncing" : label).localized)
            .font(.caption2)
            .foregroundStyle(connectivity.isSyncing ? WDS.Colors.textPrimary : color)
    }

    private var latest: SavedPlan? {
        connectivity.receivedPlans.first { $0.id.uuidString == connectivity.preparedID }
            ?? connectivity.receivedPlans.first
    }

    private var history: [SavedPlan] {
        let pinned = latest?.id
        return connectivity.receivedPlans.filter { $0.id != pinned }.sorted { $0.lastUsedAt > $1.lastUsedAt }
    }

    private func planButton(_ plan: SavedPlan, latest: Bool = false) -> some View {
        NavigationLink(value: plan) {
            PlanRowView(plan: plan, latest: latest)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("watch_plan_\(plan.id)")
    }
}

// MARK: - Plan Row

struct PlanRowView: View {
    let plan: SavedPlan
    var latest = false

    var body: some View {
        HStack(spacing: WDS.Space.md) {
            Image(systemName: plan.trainingType == .paceRun ? "figure.run" : "repeat")
                .font(.body.weight(.semibold))
                .foregroundStyle(accentColor)
                .frame(width: 20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                if latest {
                    Text("watch_latest".localized)
                        .font(.caption2.bold())
                        .foregroundStyle(accentColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(plan.name.isEmpty ? typeLabel : plan.name)
                    .font(.headline)
                    .foregroundColor(WDS.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if !latest && !plan.name.isEmpty && plan.name != typeLabel {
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
}
