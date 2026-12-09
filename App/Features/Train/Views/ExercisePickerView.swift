import DesignSystem
import ExerciseLibrary
import SwiftUI

/// Search the exercise library and pick one exercise.
struct ExercisePickerView: View {
    let library: ExerciseLibrary
    let onPick: (LibraryExercise) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    /// Without a query: the common lifts (the ones with short names) first, then everything else.
    private var results: [LibraryExercise] {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            return library.search(query, limit: 60)
        }
        let training = library.exercises.filter { $0.category != .stretching }
        return training.filter { !$0.aliases.isEmpty } + training.filter(\.aliases.isEmpty)
    }

    var body: some View {
        List(results) { exercise in
            Button {
                onPick(exercise)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name).foregroundStyle(.primary)
                    Text(exercise.primaryMuscles.map(\.displayName).joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .accessibilityIdentifier("picker.\(exercise.id)")
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
        .autocorrectionDisabled()
        .navigationTitle("Add exercise")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }
}
