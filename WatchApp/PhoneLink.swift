import CoreModels
import ExerciseLibrary
import Foundation
import WatchConnectivity

/// The watch end of the link to the iPhone app. A finished workout is queued with
/// `transferUserInfo`, which the system delivers when the iPhone is reachable, also later.
final class PhoneLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    enum Delivery: Equatable, Sendable {
        /// Handed to the system; it reaches the iPhone app the next time the two connect.
        case queued
        /// This watch cannot talk to an iPhone app, or the workout could not be encoded.
        case unavailable
    }

    private let lock = NSLock()
    /// Workouts finished before the session was ready; sent as soon as it is.
    private var pending: [[String: Any]] = []

    func activate() {
        guard WCSession.isSupported(), WCSession.default.delegate !== self else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ payload: WatchWorkoutPayload) -> Delivery {
        guard WCSession.isSupported(), let userInfo = try? payload.userInfo() else { return .unavailable }
        activate()
        lock.lock()
        pending.append(userInfo)
        lock.unlock()
        flush(WCSession.default)
        return .queued
    }

    /// Hands every waiting workout to the system once the session is active.
    private func flush(_ session: WCSession) {
        guard session.activationState == .activated else { return }
        lock.lock()
        let waiting = pending
        pending = []
        lock.unlock()
        waiting.forEach { session.transferUserInfo($0) }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        if let error {
            AppIdentity.logger("watch").error("The link to the iPhone did not activate: \(String(describing: error))")
        }
        flush(session)
    }
}
