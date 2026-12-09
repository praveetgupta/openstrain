import SwiftUI

@main
struct OpenStrainApp: App {
    @State private var pro = ProAccess.make()

    init() {
        // Health can launch the app in the background to deliver new data (paid builds). No
        // screen appears then, so the observers are registered here and not in a view.
        Task { await AppServices.shared.startBackgroundHealthSync() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .environment(pro)
                .task { await pro.load() }
        }
    }
}
