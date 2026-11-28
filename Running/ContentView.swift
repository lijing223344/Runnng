import SwiftUI

struct ContentView: View {
    var body: some View {
        switch AppRuntimeConfiguration.launchDestination() {
        case .home:
            HomeView()
        case .miniHurdle:
            NavigationStack {
                MiniHurdleSpacingView()
            }
        case .fieldTests:
            NavigationStack {
                FieldTestSetupView()
            }
        case .hitGenerator:
            NavigationStack {
                HITGeneratorView()
            }
        case .roster:
            NavigationStack {
                AthleteRosterView()
            }
        }
    }
}

#Preview { ContentView() }
