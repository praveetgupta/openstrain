import Foundation
import Observation
import UIKit
import UserNotifications

/// What happens around a rest timer: a haptic when it ends in the foreground, and a local
/// notification so it is still noticed with the phone locked.
protocol RestTimerFeedback: Sendable {
    func scheduleNotification(after seconds: TimeInterval) async
    func cancelNotification() async
    func timerFinished() async
}

/// Counts down the rest between sets.
@MainActor
@Observable
final class RestTimerModel {
    private(set) var endsAt: Date?
    private(set) var totalSeconds: TimeInterval = 0

    private let feedback: any RestTimerFeedback
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var countdown: Task<Void, Never>?

    init(
        feedback: any RestTimerFeedback = SystemRestTimerFeedback(),
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.feedback = feedback
        self.now = now
        self.sleep = sleep
    }

    var isRunning: Bool { endsAt != nil }

    /// Seconds left at an instant, never negative.
    func remaining(at date: Date) -> TimeInterval {
        max(0, endsAt?.timeIntervalSince(date) ?? 0)
    }

    func start(seconds: TimeInterval) {
        guard seconds > 0 else { return }
        totalSeconds = seconds
        run(until: now().addingTimeInterval(seconds))
    }

    /// Adds (or, with a negative value, removes) time on a running timer.
    func adjust(by seconds: TimeInterval) {
        guard let endsAt else { return }
        let newEnd = endsAt.addingTimeInterval(seconds)
        guard newEnd > now() else {
            cancel()
            return
        }
        totalSeconds = max(1, totalSeconds + seconds)
        run(until: newEnd)
    }

    func cancel() {
        countdown?.cancel()
        countdown = nil
        endsAt = nil
        let feedback = feedback
        Task { await feedback.cancelNotification() }
    }

    private func run(until end: Date) {
        countdown?.cancel()
        endsAt = end
        let seconds = end.timeIntervalSince(now())
        let feedback = feedback
        let sleep = sleep
        countdown = Task { [weak self] in
            await feedback.scheduleNotification(after: seconds)
            do {
                try await sleep(seconds)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.finish()
            await feedback.timerFinished()
        }
    }

    private func finish() {
        countdown = nil
        endsAt = nil
    }
}

/// Haptic plus a local notification. Local notifications need no capability, so this works on a
/// free Personal Team. If the user declines notifications the timer still works in the app.
struct SystemRestTimerFeedback: RestTimerFeedback {
    private static let identifier = "openstrain.rest-timer"

    func scheduleNotification(after seconds: TimeInterval) async {
        let center = UNUserNotificationCenter.current()
        guard seconds >= 1, (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest is over"
        content.body = "Time for your next set."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        try? await center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger))
    }

    func cancelNotification() async {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.identifier])
    }

    func timerFinished() async {
        await MainActor.run {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}
