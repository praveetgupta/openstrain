import SwiftUI

/// Root of the Train tab. The navigation shell creates it without arguments.
struct TrainRootView: View {
    @Environment(\.appServices) private var services

    var body: some View {
        if let environment = TrainEnvironment.live(services) {
            TrainHomeView(environment: environment)
                // Also started at launch through `TrainLaunch.start`; this covers a build without that call.
                .task { WatchLink.shared.activate(environment: environment) }
        } else {
            ContentUnavailableView {
                Label("Train is unavailable", systemImage: "exclamationmark.triangle")
            } description: {
                Text("The exercise library could not be opened. Restart the app.")
            }
            .navigationTitle("Train")
        }
    }
}
