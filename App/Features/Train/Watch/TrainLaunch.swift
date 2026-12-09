import Foundation

/// What the Train feature needs done once when the app starts. The app shell calls it from its
/// launch tasks, so workouts recorded on the watch arrive without the Train tab being opened.
enum TrainLaunch {
    @MainActor
    static func start(services: AppServices) {
        guard let environment = TrainEnvironment.live(services) else { return }
        WatchLink.shared.activate(environment: environment)
    }
}
