import CoreModels
import Foundation
import Testing
@testable import OpenStrain

@MainActor
@Suite struct RestTimerModelTests {
    let clock = TestClock()

    /// A sleep the test ends by hand.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuations: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            await withCheckedContinuation { continuation in
                lock.lock()
                continuations.append(continuation)
                lock.unlock()
            }
        }

        func open() {
            lock.lock()
            let waiting = continuations
            continuations = []
            lock.unlock()
            waiting.forEach { $0.resume() }
        }
    }

    @Test func countsDownFromTheStartAndCanBeAdjustedAndCancelled() async {
        let clock = clock
        let feedback = RecordingFeedback()
        let timer = RestTimerModel(feedback: feedback, now: { clock.now }, sleep: { _ in
            try await Task.sleep(for: .seconds(3600))
        })
        #expect(!timer.isRunning)
        #expect(timer.remaining(at: clock.now) == 0)

        timer.start(seconds: 90)
        #expect(timer.isRunning)
        #expect(timer.totalSeconds == 90)
        clock.advance(by: 30)
        #expect(timer.remaining(at: clock.now) == 60)

        timer.adjust(by: 15)
        #expect(timer.remaining(at: clock.now) == 75)
        #expect(timer.totalSeconds == 105)
        timer.adjust(by: -60)
        #expect(timer.remaining(at: clock.now) == 15)
        timer.adjust(by: -30)
        #expect(!timer.isRunning, "taking off more than is left ends the timer")

        timer.start(seconds: 0)
        #expect(!timer.isRunning)
        timer.start(seconds: 45)
        timer.cancel()
        #expect(!timer.isRunning)
        #expect(timer.remaining(at: clock.now) == 0)
    }

    @Test func givesFeedbackOnceWhenTheTimeIsUp() async throws {
        let clock = clock
        let feedback = RecordingFeedback()
        let gate = Gate()
        let timer = RestTimerModel(feedback: feedback, now: { clock.now }, sleep: { _ in await gate.wait() })
        timer.start(seconds: 60)
        for _ in 0..<200 where await feedback.scheduled.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await feedback.scheduled == [60])
        #expect(await feedback.finished == 0)

        gate.open()
        for _ in 0..<200 where await feedback.finished == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await feedback.finished == 1)
        #expect(!timer.isRunning)
    }
}

@Suite struct TrainFormatTests {
    @Test func weightsAreShownInTheUsersUnit() {
        #expect(WeightUnit(.metric) == .kilograms)
        #expect(WeightUnit(.imperial) == .pounds)
        #expect(TrainFormat.weight(82.5, unit: .kilograms) == "82.5 kg")
        #expect(TrainFormat.weight(80, unit: .kilograms) == "80 kg")
        #expect(TrainFormat.weight(100, unit: .pounds) == "220.5 lb")
        #expect(WeightUnit.pounds.display(kilograms: 102.058_283_25) == 225)
        #expect(abs(WeightUnit.pounds.kilograms(display: 225) - 102.058_283_25) < 1e-9)
        #expect(WeightUnit.kilograms.kilograms(display: 80) == 80)
    }

    @Test func setsDurationsAndRecordsReadNaturally() {
        #expect(TrainFormat.set(reps: 8, weightKg: 80, durationSeconds: nil, unit: .kilograms) == "80 kg × 8")
        #expect(TrainFormat.set(reps: 10, weightKg: nil, durationSeconds: nil, unit: .kilograms) == "10 reps")
        #expect(TrainFormat.set(reps: 1, weightKg: 0, durationSeconds: nil, unit: .kilograms) == "1 rep")
        #expect(TrainFormat.set(reps: nil, weightKg: nil, durationSeconds: 60, unit: .kilograms) == "60 s")
        #expect(TrainFormat.set(reps: nil, weightKg: nil, durationSeconds: nil, unit: .kilograms) == "–")
        #expect(TrainFormat.duration(42 * 60 + 7) == "42:07")
        #expect(TrainFormat.duration(3909) == "1:05:09")
        #expect(TrainFormat.duration(-5) == "0:00")
        #expect(TrainFormat.number(2.0) == "2")
        #expect(TrainFormat.number(1.25) == "1.3")

        let date = Date(timeIntervalSince1970: 0)
        func record(_ kind: PersonalRecordKind, _ value: Double, at weight: Double? = nil) -> PersonalRecord {
            PersonalRecord(exerciseID: "x", kind: kind, value: value, atWeightKg: weight, achievedAt: date)
        }
        #expect(TrainFormat.record(record(.weight, 100), unit: .kilograms) == "Heaviest weight: 100 kg")
        #expect(TrainFormat.record(record(.e1rm, 116.67), unit: .kilograms) == "Estimated 1RM: 116.7 kg")
        #expect(TrainFormat.record(record(.repsAtWeight, 9, at: 80), unit: .kilograms) == "Most reps at 80 kg: 9")
        #expect(TrainFormat.record(record(.repsAtWeight, 12, at: 0), unit: .kilograms) == "Most reps: 12")
        #expect(TrainFormat.record(record(.volumeSession, 1840), unit: .kilograms) == "Session volume: 1840 kg")
    }

    @Test func platesAreChosenLargestFirstForEachSide() throws {
        let kilograms = PlateCalculator.standardPlates(.kilograms)
        let hundred = try #require(PlateCalculator.plates(target: 100, bar: 20, available: kilograms))
        #expect(hundred.perSide == [25, 15])
        #expect(hundred.loadedWeight == 100 && hundred.shortfall == 0)
        let odd = try #require(PlateCalculator.plates(target: 87.5, bar: 20, available: kilograms))
        #expect(odd.perSide == [25, 5, 2.5, 1.25])
        #expect(odd.loadedWeight == 87.5)
        let empty = try #require(PlateCalculator.plates(target: 20, bar: 20, available: kilograms))
        #expect(empty.perSide.isEmpty && empty.loadedWeight == 20)
        let pounds = try #require(PlateCalculator.plates(target: 225, bar: 45, available: PlateCalculator.standardPlates(.pounds)))
        #expect(pounds.perSide == [45, 45])
        #expect(PlateCalculator.plates(target: 15, bar: 20, available: kilograms) == nil)
        #expect(PlateCalculator.plates(target: .nan, bar: 20, available: kilograms) == nil)
    }

    @Test func aWeightThePlatesCannotMakeReportsTheShortfall() throws {
        let result = try #require(PlateCalculator.plates(target: 101, bar: 20, available: PlateCalculator.standardPlates(.kilograms)))
        #expect(result.perSide == [25, 15])
        #expect(result.loadedWeight == 100)
        #expect(result.shortfall == 1)
        let fewPlates = try #require(PlateCalculator.plates(target: 100, bar: 20, available: [20, 0, -5]))
        #expect(fewPlates.perSide == [20, 20] && fewPlates.shortfall == 0)
    }

    @Test func platesAreDescribedPerSide() {
        #expect(PlateCalculator.describe([20, 20, 5, 2.5, 1.25]) == "2 × 20, 1 × 5, 1 × 2.5, 1 × 1.25")
        #expect(PlateCalculator.describe([]).isEmpty)
        #expect(TrainFormat.plate(20) == "20" && TrainFormat.plate(2.5) == "2.5" && TrainFormat.plate(1.25) == "1.25")
        #expect(PlateCalculator.barChoices(.kilograms).first == 20 && PlateCalculator.barChoices(.pounds).first == 45)
    }

    @Test func aWorkoutShowsItsStrainOnceScoredAndItsLoadBefore() {
        let start = Date(timeIntervalSince1970: 0)
        var workout = Workout(start: start, end: start.addingTimeInterval(3600), timeZoneID: "UTC", type: .strength)
        #expect(TrainFormat.effort(of: workout) == nil)
        workout.muscularLoad = 1.25
        #expect(TrainFormat.effort(of: workout) == "Load ×1.3")
        workout.strain = 9.44
        #expect(TrainFormat.effort(of: workout) == "Strain 9.4")
    }

    @Test func setsAreGroupedIntoSessionsNewestFirst() {
        let first = UUID()
        let second = UUID()
        let date = Date(timeIntervalSince1970: 0)
        func set(_ workout: UUID, _ order: Int) -> WorkoutSet {
            WorkoutSet(workoutID: workout, exerciseID: "x", order: order, reps: order, completedAt: date)
        }
        let sessions = WorkoutScorer.sessions(fromNewestFirst: [set(second, 1), set(second, 0), set(first, 2), set(first, 0)])
        #expect(sessions.map { $0.map(\.order) } == [[0, 1], [0, 2]])
        #expect(sessions.first?.first?.workoutID == second)
        #expect(WorkoutScorer.sessions(fromNewestFirst: []).isEmpty)
    }
}
