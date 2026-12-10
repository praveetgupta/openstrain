import SwiftUI

@main
struct OpenStrainApp: App {
    @State private var strap = StrapModel(services: .shared)
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Task { await AppServices.shared.startBackgroundHealthSync() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .environment(strap)
                .task { await strap.refreshScores() }
                .onDataReset { strap.reset() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await strap.refreshScores() } }
                }
        }
    }
}
