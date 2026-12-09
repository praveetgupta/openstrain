import CoreModels
import ExerciseLibrary
import Foundation
import Observation
import Scoring

/// The workout being logged: exercises, sets, rest timer, quick log, and finishing.
@MainActor
@Observable
final class ActiveWorkoutModel {
    static let defaultRestSeconds: TimeInterval = 90
    private(set) var entries: [ExerciseEntry] = []
    private(set) var quickLogIssues: [QuickLogIssue] = []
    private(set) var errorMessage: String?
    private(set) var isFinishing = false
    var notes = ""

    let startedAt: Date
    let routine: Routine?
    let restTimer: RestTimerModel

    private let environment: TrainEnvironment
    private let workoutID: UUID
    private var history: [String: [[WorkoutSet]]] = [:]
    private var saveTask: Task<Void, Never>?
    /// True once the workout is finished or discarded: nothing is saved as a draft after that.
    private var isClosed = false

    /// - Parameter draft: a workout in progress read back from the store; it continues with
    ///   its start time, sets and notes.
    init(
        environment: TrainEnvironment, routine: Routine? = nil, restTimer: RestTimerModel? = nil,
        restoring draft: ActiveWorkoutDraft? = nil
    ) {
        self.environment = environment
        self.restTimer = restTimer ?? RestTimerModel()
        if let draft {
            workoutID = draft.workoutID
            startedAt = draft.startedAt
            self.routine = draft.routineID.map { Routine(id: $0, name: draft.routineName ?? "Workout") }
            entries = draft.entries.map { $0.entry(in: environment.library) }
            notes = draft.notes
        } else {
            workoutID = UUID()
            startedAt = environment.now()
            self.routine = routine
        }
    }

    var title: String { routine?.name ?? "Workout" }

    var completedSetCount: Int {
        entries.filter { !$0.isSkipped }.reduce(0) { $0 + $1.completedSets.count }
    }

    var canFinish: Bool { completedSetCount > 0 && !isFinishing }

    private var trimmedNotes: String { notes.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: - Keeping the workout between launches

    var draft: ActiveWorkoutDraft {
        ActiveWorkoutDraft(
            workoutID: workoutID, startedAt: startedAt, routineID: routine?.id, routineName: routine?.name,
            entries: entries.map(ActiveWorkoutDraft.Entry.init), notes: notes
        )
    }

    /// Call after any change. Saves shortly afterwards, so typing a weight is one write, not five.
    func changed() {
        guard !isClosed else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.persistDraft()
        }
    }

    /// Writes the workout in progress to the store at once (the app is about to go to the
    /// background). A workout with no exercises leaves no draft.
    func saveDraftNow() async {
        saveTask?.cancel()
        await persistDraft()
    }

    private func persistDraft() async {
        guard !isClosed else { return }
        do {
            try await environment.store.setSetting(ActiveWorkoutDraft.settingKey, to: entries.isEmpty ? nil : try draft.encoded())
        } catch {
            AppIdentity.logger("train").error("Keeping the workout in progress failed: \(String(describing: error))")
        }
    }

    /// Stops saving. With `removingDraft`, also forgets the stored draft (finished or discarded).
    func close(removingDraft: Bool) async {
        isClosed = true
        saveTask?.cancel()
        restTimer.cancel()
        if removingDraft { try? await environment.store.setSetting(ActiveWorkoutDraft.settingKey, to: nil) }
    }

    // MARK: - Building the workout

    /// Fills the workout from its routine: one entry per item, with the planned number of sets
    /// prefilled from the last session.
    func loadRoutine() async {
        guard let routine, entries.isEmpty else { return }
        for item in routine.items.sorted(by: { $0.order < $1.order }) {
            let exercise = environment.library.exercise(id: item.exerciseID)
            var entry = ExerciseEntry(
                exerciseID: item.exerciseID, name: exercise?.name ?? item.exerciseID, exercise: exercise
            )
            entry.supersetGroup = item.supersetGroup
            entry.targetSets = item.targetSets
            entry.restSeconds = item.restSeconds
            if let low = item.targetRepsMin, let high = item.targetRepsMax, low <= high {
                entry.repRange = low...high
            }
            entry.previousSets = await previousSets(exerciseID: item.exerciseID)
            for index in 0..<max(1, item.targetSets) {
                entry.sets.append(prefilledSet(at: index, in: entry))
            }
            entries.append(entry)
        }
        changed()
    }

    func addExercise(_ exercise: LibraryExercise) async {
        var entry = ExerciseEntry(exerciseID: exercise.id, name: exercise.name, exercise: exercise)
        entry.previousSets = await previousSets(exerciseID: exercise.id)
        entry.sets = [prefilledSet(at: 0, in: entry)]
        entries.append(entry)
        changed()
    }

    func addSet(to entryID: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        entries[index].sets.append(prefilledSet(at: entries[index].sets.count, in: entries[index]))
        changed()
    }

    func update(setID: UUID, in entryID: UUID, _ change: (inout SetDraft) -> Void) {
        guard let entryIndex = entries.firstIndex(where: { $0.id == entryID }),
              let setIndex = entries[entryIndex].sets.firstIndex(where: { $0.id == setID }) else { return }
        change(&entries[entryIndex].sets[setIndex])
        changed()
    }

    /// Ticks a set off (and starts the rest timer) or un-ticks it.
    func toggleCompleted(setID: UUID, in entryID: UUID) {
        guard let entry = entries.first(where: { $0.id == entryID }),
              let set = entry.sets.first(where: { $0.id == setID }) else { return }
        if set.isCompleted {
            update(setID: setID, in: entryID) { $0.completedAt = nil }
        } else {
            let now = environment.now()
            update(setID: setID, in: entryID) { $0.completedAt = now }
            restTimer.start(seconds: entry.restSeconds ?? Self.defaultRestSeconds)
        }
    }

    func removeSet(setID: UUID, in entryID: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        entries[index].sets.removeAll { $0.id == setID }
        changed()
    }

    func removeEntry(_ entryID: UUID) {
        entries.removeAll { $0.id == entryID }
        dissolveSingleSupersets()
        changed()
    }

    func moveEntries(fromOffsets source: IndexSet, toOffset destination: Int) {
        entries.move(fromOffsets: source, toOffset: destination)
        changed()
    }

    /// Moves an exercise one place up (`-1`) or down (`+1`).
    func moveEntry(_ entryID: UUID, by offset: Int) {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        let target = index + offset
        guard entries.indices.contains(target) else { return }
        entries.swapAt(index, target)
        changed()
    }

    /// A skipped exercise stays in the list but none of its sets are saved.
    func toggleSkipped(_ entryID: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        entries[index].isSkipped.toggle()
        changed()
    }

    /// Links an exercise with the one after it as a superset, or takes it out of its superset.
    func toggleSuperset(_ entryID: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        if entries[index].supersetGroup != nil {
            entries[index].supersetGroup = nil
            dissolveSingleSupersets()
            changed()
            return
        }
        let next = index + 1
        guard entries.indices.contains(next) else { return }
        let group = entries[next].supersetGroup ?? (entries.compactMap(\.supersetGroup).max() ?? 0) + 1
        entries[index].supersetGroup = group
        entries[next].supersetGroup = group
        changed()
    }

    /// A superset needs two exercises: a group left with one member is dropped.
    private func dissolveSingleSupersets() {
        let counts = Dictionary(grouping: entries.compactMap(\.supersetGroup), by: { $0 }).mapValues(\.count)
        for index in entries.indices {
            if let group = entries[index].supersetGroup, counts[group, default: 0] < 2 {
                entries[index].supersetGroup = nil
            }
        }
    }

    // MARK: - Quick log

    /// Adds what a quick-log line describes as completed sets. Returns `false` when nothing in
    /// the text could be read; unreadable parts are kept in `quickLogIssues`. A name the library
    /// does not know is only added when sets come with it.
    @discardableResult
    func applyQuickLog(_ text: String, defaultUnit: QuickLogParser.WeightUnit = .kilograms) async -> Bool {
        let result = QuickLogParser(library: environment.library, defaultUnit: defaultUnit).parse(text)
        quickLogIssues = result.issues
        let now = environment.now()
        let understood = result.entries.filter { $0.exercise != nil || !$0.sets.isEmpty }
        for parsed in understood {
            let exerciseID = parsed.exercise?.id ?? "custom:" + ExerciseNameNormalizer.normalize(parsed.rawName)
            let sets = parsed.sets.map { set in
                SetDraft(
                    type: set.kind == .warmup ? .warmup : .working, reps: set.reps, weightKg: set.weightKg,
                    durationSeconds: set.durationSeconds, rpe: set.rpe ?? set.rir.map { 10 - Double($0) },
                    completedAt: now
                )
            }
            if let index = entries.lastIndex(where: { $0.exerciseID == exerciseID && !$0.isSkipped }) {
                entries[index].sets.removeAll { !$0.isCompleted && $0.reps == nil && $0.weightKg == nil }
                entries[index].sets += sets
            } else {
                var entry = ExerciseEntry(
                    exerciseID: exerciseID, name: parsed.exercise?.name ?? parsed.rawName, exercise: parsed.exercise
                )
                entry.previousSets = await previousSets(exerciseID: exerciseID)
                entry.sets = sets.isEmpty ? [prefilledSet(at: 0, in: entry)] : sets
                entries.append(entry)
            }
        }
        changed()
        return !understood.isEmpty
    }

    // MARK: - Finishing

    /// Scores and saves the workout. Returns `nil` and sets `errorMessage` when saving fails.
    func finish() async -> WorkoutSummary? {
        guard canFinish else { return nil }
        isFinishing = true
        defer { isFinishing = false }
        restTimer.cancel()
        let end = environment.now()
        let workout = Workout(
            id: workoutID, start: startedAt, end: end, timeZoneID: TimeZone.current.identifier, type: .strength,
            notes: trimmedNotes.isEmpty ? nil : trimmedNotes, routineID: routine?.id
        )
        do {
            let scored = WorkoutScorer.score(
                workout: workout, entries: entries, history: try await loadHistory(until: end), config: environment.config
            )
            try await environment.store.save(scored.finished)
            await close(removingDraft: true)
            errorMessage = nil
            var summary = scored.summary
            summary.strainFromSets = Strain.score(load: summary.trimpEquivalent, config: environment.scoring)
            return summary
        } catch {
            AppIdentity.logger("train").error("Saving a workout failed: \(String(describing: error))")
            errorMessage = "The workout could not be saved. Nothing was lost; try Finish again."
            return nil
        }
    }

    /// Tells the app a workout was saved, so the day's scores are brought up to date. Returns the
    /// Strain the scorer then stored for the workout, or `nil` when its day could not be scored.
    @discardableResult
    func workoutSaved(_ workout: Workout) async -> Double? {
        await environment.workoutsChanged()
        let stored = try? await environment.store.strengthWorkouts(
            from: workout.start.addingTimeInterval(-1), to: workout.start.addingTimeInterval(1)
        )
        return stored?.first { $0.id == workout.id }?.strain
    }

    enum HealthSaveOutcome: Equatable, Sendable {
        case saved
        /// Apple Health is not available in this build or on this device, or write access was declined.
        case unavailable
        case failed
    }

    /// Saves the finished workout to Apple Health as a strength workout. Only workouts logged
    /// here are ever written.
    func saveToHealth(_ workout: Workout) async -> HealthSaveOutcome {
        do {
            guard let externalID = try await environment.healthExporter.saveStrengthWorkout(
                start: workout.start, end: workout.end, kilocalories: workout.kilocalories
            ) else { return .unavailable }
            try await environment.store.markSavedToHealth(workout, externalID: externalID)
            return .saved
        } catch {
            AppIdentity.logger("train").error("Saving to Apple Health failed: \(String(describing: error))")
            return .failed
        }
    }

    private func loadHistory(until end: Date) async throws -> WorkoutScorer.History {
        let exerciseIDs = Set(entries.filter { !$0.isSkipped && !$0.completedSets.isEmpty }.map(\.exerciseID))
        return try await WorkoutScorer.history(
            exerciseIDs: exerciseIDs, workoutID: workoutID, start: startedAt, end: end, environment: environment,
            knownSessions: history
        )
    }

    // MARK: - Last session

    /// The working sets of the newest earlier session with this exercise. Also remembers the
    /// earlier sessions for the progression rules.
    private func previousSets(exerciseID: String) async -> [WorkoutSet] {
        if history[exerciseID] == nil {
            let sets = (try? await environment.store.completedSets(
                exerciseID: exerciseID, before: startedAt, limit: WorkoutScorer.historySetLimit
            )) ?? []
            history[exerciseID] = WorkoutScorer.sessions(fromNewestFirst: sets)
        }
        return (history[exerciseID]?.first ?? []).filter { !$0.setType.isWarmup }
    }

    /// A new set starts from the matching set of the last session, else from the set above it.
    private func prefilledSet(at index: Int, in entry: ExerciseEntry) -> SetDraft {
        if entry.previousSets.indices.contains(index) {
            let previous = entry.previousSets[index]
            return SetDraft(reps: previous.reps, weightKg: previous.weightKg, durationSeconds: previous.durationSeconds)
        }
        if let last = entry.sets.last {
            return SetDraft(type: last.type == .warmup ? .working : last.type, reps: last.reps, weightKg: last.weightKg,
                            durationSeconds: last.durationSeconds)
        }
        if let previous = entry.previousSets.last {
            return SetDraft(reps: previous.reps, weightKg: previous.weightKg, durationSeconds: previous.durationSeconds)
        }
        return SetDraft()
    }
}
