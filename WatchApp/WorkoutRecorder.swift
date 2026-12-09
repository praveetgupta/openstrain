import CoreModels
import ExerciseLibrary
import Foundation
import HealthKit
import Observation
import WatchKit

/// Records one strength workout on the watch: a HealthKit workout session for live heart rate
/// and energy, the sets logged from the wrist, and the rest timer.
///
/// Without Apple Health (no entitlement in this build, or permission declined) it still records
/// the time and the sets; heart rate and energy are then simply missing.
@MainActor
@Observable
final class WorkoutRecorder: NSObject {
    enum Phase: Equatable {
        case idle
        case starting
        case running
        case ending
        case finished(Result)
    }

    struct Result: Equatable {
        var setCount: Int
        var duration: TimeInterval
        var averageHeartRate: Double?
        var kilocalories: Double?
        var savedToHealth: Bool
        var delivery: PhoneLink.Delivery
    }

    static let defaultRestSeconds: TimeInterval = 90

    private(set) var phase = Phase.idle
    private(set) var startedAt: Date?
    private(set) var heartRate: Double?
    private(set) var kilocalories: Double?
    /// False when the session runs without Apple Health.
    private(set) var usesHealth = false
    private(set) var sets: [WorkoutSet] = []
    private(set) var restEndsAt: Date?

    private let healthStore = HKHealthStore()
    private let phone = PhoneLink()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var workoutID = UUID()
    private var restTask: Task<Void, Never>?
    /// Set by the session delegate once HealthKit reports the session as ended.
    private var sessionHasEnded = false

    private static let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())

    // MARK: - Start and end

    func start() async {
        guard phase == .idle else { return }
        phase = .starting
        phone.activate()
        workoutID = UUID()
        sets = []
        heartRate = nil
        kilocalories = nil
        let start = Date()
        usesHealth = await startHealthSession(at: start)
        startedAt = start
        phase = .running
    }

    func end() async {
        guard phase == .running, let startedAt else { return }
        phase = .ending
        cancelRest()
        let end = Date()
        var average: Double?
        var peak: Double?
        var energy = kilocalories
        var healthKitUUID: String?
        if let session, let builder {
            session.end()
            await waitForSessionToEnd()
            do {
                try await builder.endCollection(at: end)
                let heart = builder.statistics(for: HKQuantityType(.heartRate))
                average = heart?.averageQuantity()?.doubleValue(for: Self.beatsPerMinute)
                peak = heart?.maximumQuantity()?.doubleValue(for: Self.beatsPerMinute)
                energy = builder.statistics(for: HKQuantityType(.activeEnergyBurned))?
                    .sumQuantity()?.doubleValue(for: .kilocalorie()) ?? energy
                healthKitUUID = try await builder.finishWorkout()?.uuid.uuidString
            } catch {
                AppIdentity.logger("watch").error("Finishing the Health workout failed: \(String(describing: error))")
            }
        }
        session = nil
        builder = nil

        let workout = Workout(
            id: workoutID, start: startedAt, end: max(end, startedAt.addingTimeInterval(1)),
            timeZoneID: TimeZone.current.identifier, type: .strength, averageHeartRate: average, maxHeartRate: peak,
            kilocalories: energy
        )
        let payload = WatchWorkoutPayload(workout: workout, sets: sets, healthKitUUID: healthKitUUID)
        phase = .finished(Result(
            setCount: sets.count, duration: workout.end.timeIntervalSince(workout.start), averageHeartRate: average,
            kilocalories: energy, savedToHealth: healthKitUUID != nil, delivery: phone.send(payload)
        ))
    }

    func reset() {
        phase = .idle
        startedAt = nil
        sets = []
        heartRate = nil
        kilocalories = nil
    }

    /// HealthKit wants the session ended before its data collection is closed. Waits for the
    /// delegate to report that, but never longer than a few seconds, so End cannot hang.
    private func waitForSessionToEnd() async {
        for _ in 0..<50 where !sessionHasEnded {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func sessionEnded() {
        sessionHasEnded = true
    }

    /// Asks for permission and starts the Health workout session. Returns false when Apple
    /// Health cannot be used; the workout then runs on the clock alone.
    private func startHealthSession(at start: Date) async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        do {
            try await healthStore.requestAuthorization(
                toShare: [HKQuantityType.workoutType()],
                read: [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
            )
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            sessionHasEnded = false
            session.startActivity(with: start)
            try await builder.beginCollection(at: start)
            self.session = session
            self.builder = builder
            return true
        } catch {
            AppIdentity.logger("watch").error("The Health workout session did not start: \(String(describing: error))")
            return false
        }
    }

    // MARK: - Sets and rest

    /// The values to offer for the next set of an exercise: the last set of it in this workout.
    func lastSet(of exerciseID: String) -> WorkoutSet? {
        sets.last { $0.exerciseID == exerciseID }
    }

    func logSet(exerciseID: String, weightKg: Double, reps: Int) {
        guard phase == .running, reps > 0 else { return }
        sets.append(WorkoutSet(
            workoutID: workoutID, exerciseID: exerciseID, order: sets.count, reps: reps,
            weightKg: weightKg > 0 ? weightKg : nil, completedAt: Date()
        ))
        WKInterfaceDevice.current().play(.click)
        startRest(seconds: Self.defaultRestSeconds)
    }

    func removeLastSet() {
        guard phase == .running, !sets.isEmpty else { return }
        sets.removeLast()
    }

    func startRest(seconds: TimeInterval) {
        restTask?.cancel()
        let end = Date().addingTimeInterval(seconds)
        restEndsAt = end
        restTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.restFinished(endingAt: end)
        }
    }

    func cancelRest() {
        restTask?.cancel()
        restTask = nil
        restEndsAt = nil
    }

    private func restFinished(endingAt end: Date) {
        guard restEndsAt == end else { return }
        restEndsAt = nil
        WKInterfaceDevice.current().play(.notification)
    }

    private func update(heartRate: Double?, kilocalories: Double?) {
        if let heartRate { self.heartRate = heartRate }
        if let kilocalories { self.kilocalories = kilocalories }
    }
}

extension WorkoutRecorder: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState, date: Date
    ) {
        guard toState == .ended else { return }
        Task { @MainActor in
            self.sessionEnded()
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        AppIdentity.logger("watch").error("The Health workout session failed: \(String(describing: error))")
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let heart = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?
            .mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        let energy = workoutBuilder.statistics(for: HKQuantityType(.activeEnergyBurned))?
            .sumQuantity()?.doubleValue(for: .kilocalorie())
        Task { @MainActor in
            self.update(heartRate: heart, kilocalories: energy)
        }
    }
}
