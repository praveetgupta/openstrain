import SwiftUI

/// Navigation shell (lane A). Each tab's root view lives in its feature folder, so a lane can
/// build its screens without editing this file. Lane B: Train, Journal, Reports (docs/LANES.md).
struct RootView: View {
    @Environment(\.appServices) private var services
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsOnboarding = false

    var body: some View {
        TabView {
            NavigationStack { TodayView() }
                .tabItem { Label("Today", systemImage: "gauge.with.dots.needle.67percent") }
            NavigationStack { TrainRootView() }
                .tabItem { Label("Train", systemImage: "dumbbell") }
            NavigationStack { TrendsView() }
                .tabItem { Label("Trends", systemImage: "chart.xyaxis.line") }
            NavigationStack { JournalRootView() }
                .tabItem { Label("Journal", systemImage: "book") }
            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .task {
            showsOnboarding = await services.needsOnboarding()
            await services.runLaunchTasks()
        }
        .fullScreenCover(isPresented: $showsOnboarding) {
            OnboardingView { showsOnboarding = false }
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await services.syncOnForeground() }
            }
        }
    }
}

#Preview {
    RootView()
        .preferredColorScheme(.dark)
}
