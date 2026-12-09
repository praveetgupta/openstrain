import CoreModels
import DesignSystem
import Scoring
import SwiftUI

/// A past workout: its heatmap and every logged set.
struct WorkoutDetailView: View {
    let workout: Workout
    let environment: TrainEnvironment
    let unit: WeightUnit

    @Environment(\.dismiss) private var dismiss
    @State private var sets: [WorkoutSet] = []
    @State private var failed = false

    private var effectiveSets: [Muscle: Double] {
        let exercises = Dictionary(
            Set(sets.map(\.exerciseID)).compactMap { id in
                environment.library.exercise(id: id).map { (id, $0.strengthExercise) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        return MuscleStimulusScoring.effectiveSets(sets: sets, exercises: exercises, config: environment.config)
    }

    /// Exercise ids in the order they were first done.
    private var exerciseIDs: [String] {
        var seen: Set<String> = []
        return sets.map(\.exerciseID).filter { seen.insert($0).inserted }
    }

    var body: some View {
        List {
            if failed {
                Text("This workout could not be loaded.").foregroundStyle(.red)
            }
            Section("Muscles worked") {
                MuscleHeatmapView(effectiveSets: effectiveSets)
                    .frame(maxWidth: 360)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                MuscleSetList(effectiveSets: effectiveSets)
            }
            Section("Session") {
                LabeledContent("Duration", value: TrainFormat.duration(workout.end.timeIntervalSince(workout.start)))
                if let strain = workout.strain {
                    LabeledContent("Strain", value: String(format: "%.1f", strain))
                }
                if let load = workout.muscularLoad {
                    LabeledContent("Muscular load", value: "×\(TrainFormat.number(load)) of your typical session")
                }
            }
            ForEach(exerciseIDs, id: \.self) { exerciseID in
                Section {
                    NavigationLink("Exercise details") {
                        ExerciseDetailView(exerciseID: exerciseID, environment: environment)
                    }
                    .font(.callout)
                    ForEach(sets.filter { $0.exerciseID == exerciseID }) { set in
                        HStack {
                            Text(TrainFormat.set(reps: set.reps, weightKg: set.weightKg, durationSeconds: set.durationSeconds, unit: unit))
                            Spacer()
                            if set.setType.isWarmup {
                                Text("Warm-up").foregroundStyle(Palette.textSecondary)
                            }
                            if let rpe = set.rpe {
                                Text("RPE \(TrainFormat.number(rpe))").foregroundStyle(Palette.textSecondary)
                            }
                        }
                        .font(.body.monospacedDigit())
                    }
                } header: {
                    Text(environment.library.exercise(id: exerciseID)?.name ?? exerciseID)
                }
            }
            if let notes = workout.notes {
                Section("Notes") { Text(notes) }
            }
        }
        .navigationTitle(Text(workout.start, format: .dateTime.day().month().year()))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                sets = try await environment.store.sets(workoutID: workout.id)
            } catch {
                failed = true
            }
        }
        // The workout no longer exists.
        .onDataReset { dismiss() }
    }
}
