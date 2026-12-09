import CoreModels
import ExerciseLibrary
import Foundation
import WatchConnectivity

/// The iPhone end of the watch companion: receives workouts recorded on the watch and stores them.
///
/// Safe on an iPhone with no watch or no watch app: the session then simply never delivers
/// anything. Transfers the watch queued while the iPhone app was closed arrive after `activate`.
final class WatchLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchLink()

    private let lock = NSLock()
    private var environment: TrainEnvironment?

    /// Starts listening. Call once at launch; calling it again only replaces the environment.
    func activate(environment: TrainEnvironment) {
        lock.lock()
        let isFirst = self.environment == nil
        self.environment = environment
        lock.unlock()
        guard isFirst, WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        if let error {
            AppIdentity.logger("watch").error("Watch link did not activate: \(String(describing: error))")
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The user switched to another watch: listen to the new one.
    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let payload = WatchWorkoutPayload.decode(userInfo: userInfo) else {
            AppIdentity.logger("watch").error("Ignored a watch transfer that is not a workout this build understands")
            return
        }
        lock.lock()
        let environment = environment
        lock.unlock()
        guard let environment else { return }
        Task {
            do {
                let outcome = try await WatchWorkoutImporter.store(payload, environment: environment)
                AppIdentity.logger("watch").info(
                    "Watch workout with \(payload.sets.count, privacy: .public) sets: \(String(describing: outcome), privacy: .public)"
                )
            } catch {
                AppIdentity.logger("watch").error("Storing a watch workout failed: \(String(describing: error))")
            }
        }
    }
}
