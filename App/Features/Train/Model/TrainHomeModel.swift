import CoreModels
import Foundation
import Observation

/// The Train tab's first screen: routines, recent workouts and recent records.
@MainActor
@Observable
final class TrainHomeModel {
    private(set) var routines: [Routine] = []
    private(set) var recentWorkouts: [Workout] = []
    private(set) var recentRecords: [PersonalRecord] = []
    private(set) var unit = WeightUnit.kilograms
    /// A workout that was in progress when the app was last closed.
    private(set) var workoutInProgress: ActiveWorkoutDraft?
    private(set) var errorMessage: String?

    let environment: TrainEnvironment

    init(environment: TrainEnvironment) {
        self.environment = environment
    }

    func reload() async {
        let store = environment.store
        let now = environment.now()
        do {
            routines = try await store.routines().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            recentWorkouts = try await store.strengthWorkouts(from: now.addingTimeInterval(-60 * 86_400), to: now).reversed()
            recentRecords = try await store.recentPersonalRecords(limit: 10)
            unit = WeightUnit(try await store.profile()?.units ?? .metric)
            workoutInProgress = ActiveWorkoutDraft.decode(try await store.setting(ActiveWorkoutDraft.settingKey))
            errorMessage = nil
        } catch {
            AppIdentity.logger("train").error("Loading the Train tab failed: \(String(describing: error))")
            errorMessage = "Your training data could not be loaded."
        }
    }

    func discardWorkoutInProgress() async {
        await perform { try await $0.setSetting(ActiveWorkoutDraft.settingKey, to: nil) }
    }

    func save(_ routine: Routine) async {
        await perform { try await $0.save(routine) }
    }

    func deleteRoutine(_ routine: Routine) async {
        await perform { try await $0.deleteRoutine(id: routine.id) }
    }

    func deleteWorkout(_ workout: Workout) async {
        await perform { try await $0.deleteWorkout(id: workout.id) }
        await environment.workoutsChanged()
    }

    func exerciseName(_ exerciseID: String) -> String {
        environment.library.exercise(id: exerciseID)?.name ?? exerciseID
    }

    private func perform(_ action: (any TrainStore) async throws -> Void) async {
        do {
            try await action(environment.store)
        } catch {
            AppIdentity.logger("train").error("A Train change failed: \(String(describing: error))")
            errorMessage = "That change could not be saved."
        }
        await reload()
    }
}
