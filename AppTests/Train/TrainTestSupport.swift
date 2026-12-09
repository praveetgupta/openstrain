import Adapters
import CoreModels
import ExerciseLibrary
import Foundation
@testable import OpenStrain

/// A clock tests can move.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        current = start
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

/// Records what the rest timer asked for instead of touching haptics or notifications.
actor RecordingFeedback: RestTimerFeedback {
    private(set) var scheduled: [TimeInterval] = []
    private(set) var cancelled = 0
    private(set) var finished = 0

    func scheduleNotification(after seconds: TimeInterval) {
        scheduled.append(seconds)
    }

    func cancelNotification() {
        cancelled += 1
    }

    func timerFinished() {
        finished += 1
    }
}

/// Counts calls from any task.
final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func record() {
        lock.lock()
        calls += 1
        lock.unlock()
    }
}

struct FakeHealthExporter: StrengthWorkoutExporting {
    struct Failure: Error {}

    var result: Result<String?, Failure>

    func saveStrengthWorkout(start: Date, end: Date, kilocalories: Double?) async throws -> String? {
        try result.get()
    }
}

enum TrainFixture {
    static let bench = "Barbell_Bench_Press_-_Medium_Grip"
    static let squat = "Barbell_Squat"
    static let pullups = "Pullups"

    /// A rest timer that never fires on its own and touches no system service.
    @MainActor
    static func quietTimer(clock: TestClock) -> RestTimerModel {
        RestTimerModel(
            feedback: RecordingFeedback(),
            now: { clock.now },
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }
        )
    }

    @MainActor
    static func model(
        _ environment: TrainEnvironment, clock: TestClock, routine: Routine? = nil
    ) -> ActiveWorkoutModel {
        ActiveWorkoutModel(environment: environment, routine: routine, restTimer: quietTimer(clock: clock))
    }
}
