import CoreModels
import DesignSystem
import ExerciseLibrary
import SwiftUI

/// Create or edit a routine: a name and an ordered list of exercises with their targets.
struct RoutineEditorView: View {
    let environment: TrainEnvironment
    let onSave: (Routine) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var routine: Routine
    @State private var showPicker = false

    init(routine: Routine, environment: TrainEnvironment, onSave: @escaping (Routine) -> Void) {
        self.environment = environment
        self.onSave = onSave
        _routine = State(initialValue: routine)
    }

    private var canSave: Bool {
        !routine.name.trimmingCharacters(in: .whitespaces).isEmpty && !routine.items.isEmpty
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Push day", text: $routine.name)
                    .accessibilityIdentifier("routine.name")
            }
            Section("Exercises") {
                ForEach($routine.items, id: \.order) { $item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(environment.library.exercise(id: item.exerciseID)?.name ?? item.exerciseID)
                            .font(.headline)
                        Stepper("Sets: \(item.targetSets)", value: $item.targetSets, in: 1...10)
                        Stepper("Reps from: \(item.targetRepsMin ?? 8)", value: repsBinding($item.targetRepsMin, fallback: 8), in: 1...30)
                        Stepper("Reps to: \(item.targetRepsMax ?? 12)", value: repsBinding($item.targetRepsMax, fallback: 12), in: 1...30)
                        Stepper("Rest: \(Int(item.restSeconds ?? 90)) s", value: restBinding($item.restSeconds), in: 15...600, step: 15)
                    }
                    .font(.callout)
                }
                .onDelete { routine.items.remove(atOffsets: $0) }
                .onMove { routine.items.move(fromOffsets: $0, toOffset: $1) }
                Button {
                    showPicker = true
                } label: {
                    Label("Add exercise", systemImage: "plus")
                }
                .accessibilityIdentifier("routine.addExercise")
            }
        }
        .navigationTitle(routine.name.isEmpty ? "New routine" : routine.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(normalised)
                    dismiss()
                }
                .disabled(!canSave)
                .accessibilityIdentifier("routine.save")
            }
        }
        .sheet(isPresented: $showPicker) {
            NavigationStack {
                ExercisePickerView(library: environment.library) { exercise in
                    let order = (routine.items.map(\.order).max() ?? -1) + 1
                    routine.items.append(RoutineItem(
                        order: order, exerciseID: exercise.id, targetSets: 3, targetRepsMin: 8, targetRepsMax: 12,
                        restSeconds: 90
                    ))
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    /// Items numbered in list order, with rep ranges the right way round.
    private var normalised: Routine {
        var result = routine
        result.name = routine.name.trimmingCharacters(in: .whitespaces)
        result.items = routine.items.enumerated().map { index, item in
            var item = item
            item.order = index
            if let low = item.targetRepsMin, let high = item.targetRepsMax, low > high {
                item.targetRepsMin = high
                item.targetRepsMax = low
            }
            return item
        }
        return result
    }

    private func repsBinding(_ value: Binding<Int?>, fallback: Int) -> Binding<Int> {
        Binding(get: { value.wrappedValue ?? fallback }, set: { value.wrappedValue = $0 })
    }

    private func restBinding(_ value: Binding<Double?>) -> Binding<Double> {
        Binding(get: { value.wrappedValue ?? 90 }, set: { value.wrappedValue = $0 })
    }
}
