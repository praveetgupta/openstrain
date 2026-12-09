import CoreModels
import DesignSystem
import SwiftUI

/// One exercise of the active workout: last session's values, its sets, and the exercise menu.
struct ExerciseSection: View {
    let entry: ExerciseEntry
    let model: ActiveWorkoutModel
    let unit: WeightUnit

    @State private var showPlates = false

    /// Plates only make sense on a bar.
    private var usesBar: Bool {
        entry.exercise?.equipment == .barbell || entry.exercise?.equipment == .ezBar
    }

    var body: some View {
        Section {
            if entry.isSkipped {
                Text("Skipped. Its sets will not be saved.")
                    .font(.callout)
                    .foregroundStyle(Palette.textSecondary)
            } else {
                if !entry.previousSets.isEmpty {
                    Text("Last time: " + entry.previousSets.map {
                        TrainFormat.set(reps: $0.reps, weightKg: $0.weightKg, durationSeconds: $0.durationSeconds, unit: unit)
                    }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                }
                ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, set in
                    SetRow(set: set, number: workingNumber(at: index), entryID: entry.id, model: model, unit: unit)
                }
                Button {
                    model.addSet(to: entry.id)
                } label: {
                    Label("Add set", systemImage: "plus.circle")
                }
                .accessibilityIdentifier("workout.addSet")
                .id(Self.addSetRowID(entry.id))
            }
        } header: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if let group = entry.supersetGroup {
                        Text("Superset \(group)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Palette.strain)
                    }
                }
                Spacer()
                menu
            }
            .textCase(nil)
            .sheet(isPresented: $showPlates) {
                NavigationStack {
                    PlateCalculatorView(
                        unit: unit, weightKg: (entry.sets.first { !$0.isCompleted } ?? entry.sets.last)?.weightKg
                    )
                }
                .presentationDetents([.medium])
                .preferredColorScheme(.dark)
            }
        }
    }

    /// Row the workout scrolls to when this exercise is added.
    static func addSetRowID(_ entryID: UUID) -> String {
        "add-set-\(entryID.uuidString)"
    }

    /// Working sets are numbered 1, 2, 3; warm-ups are not counted.
    private func workingNumber(at index: Int) -> Int {
        entry.sets.prefix(index + 1).filter { $0.type != .warmup }.count
    }

    private var menu: some View {
        Menu {
            if usesBar {
                Button("Plate calculator", systemImage: "circle.circle") { showPlates = true }
            }
            Button(entry.isSkipped ? "Do this exercise" : "Skip exercise", systemImage: "forward.end") {
                model.toggleSkipped(entry.id)
            }
            Button(entry.supersetGroup == nil ? "Superset with next" : "Leave superset", systemImage: "link") {
                model.toggleSuperset(entry.id)
            }
            Button("Move up", systemImage: "arrow.up") { model.moveEntry(entry.id, by: -1) }
            Button("Move down", systemImage: "arrow.down") { model.moveEntry(entry.id, by: 1) }
            Button("Remove exercise", systemImage: "trash", role: .destructive) { model.removeEntry(entry.id) }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Options for \(entry.name)")
    }
}

/// One set: type, weight, reps, RPE and the tick. Swipe right to tick it off, left to delete.
private struct SetRow: View {
    let set: SetDraft
    let number: Int
    let entryID: UUID
    let model: ActiveWorkoutModel
    let unit: WeightUnit

    private static let rpeChoices: [Double] = [6, 6.5, 7, 7.5, 8, 8.5, 9, 9.5, 10]

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // One line does not hold all five controls at accessibility text sizes: two lines there.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            HStack(spacing: 4) { values }
            HStack(spacing: 4) {
                rpeMenu
                Spacer(minLength: 0)
                tick
            }
        }
        .buttonStyle(.borderless)
        .font(.body.monospacedDigit())
        .opacity(set.isCompleted ? 0.75 : 1)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(set.isCompleted ? "Undo" : "Done") { model.toggleCompleted(setID: set.id, in: entryID) }
                .tint(Palette.color(for: .green))
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", role: .destructive) { model.removeSet(setID: set.id, in: entryID) }
        }
    }

    /// Set type, weight and reps.
    @ViewBuilder private var values: some View {
        typeMenu
        TextField(unit.symbol, value: weight, format: .number)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(minWidth: 56)
            .accessibilityLabel("Weight in \(unit.symbol)")
        Text("×").foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
        TextField("reps", value: reps, format: .number)
            .keyboardType(.numberPad)
            .frame(minWidth: 40)
            .accessibilityLabel("Reps")
    }

    private var tick: some View {
        Button {
            model.toggleCompleted(setID: set.id, in: entryID)
        } label: {
            Image(systemName: set.isCompleted ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(set.isCompleted ? Palette.color(for: .green) : Palette.textSecondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(set.isCompleted ? "Set done" : "Mark set done")
        .accessibilityIdentifier("set.complete")
    }

    private var weight: Binding<Double?> {
        Binding(
            get: { set.weightKg.map { unit.display(kilograms: $0) } },
            set: { value in
                model.update(setID: set.id, in: entryID) { $0.weightKg = value.map { unit.kilograms(display: max(0, $0)) } }
            }
        )
    }

    private var reps: Binding<Int?> {
        Binding(
            get: { set.reps },
            set: { value in model.update(setID: set.id, in: entryID) { $0.reps = value.map { max(0, $0) } } }
        )
    }

    private var typeMenu: some View {
        Menu {
            ForEach(SetType.allCases, id: \.self) { type in
                Button(Self.name(of: type)) { model.update(setID: set.id, in: entryID) { $0.type = type } }
            }
        } label: {
            Text(set.type == .warmup ? "W" : Self.badge(of: set.type) ?? String(number))
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.primary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(Self.name(of: set.type)) set")
    }

    private var rpeMenu: some View {
        Menu {
            Button("No RPE") { model.update(setID: set.id, in: entryID) { $0.rpe = nil } }
            ForEach(Self.rpeChoices, id: \.self) { value in
                Button(TrainFormat.number(value)) { model.update(setID: set.id, in: entryID) { $0.rpe = value } }
            }
        } label: {
            Text(set.rpe.map { "RPE \(TrainFormat.number($0))" } ?? "RPE")
                .font(.caption)
                .foregroundStyle(set.rpe == nil ? Palette.textSecondary : .primary)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    private static func name(of type: SetType) -> String {
        switch type {
        case .warmup: "Warm-up"
        case .working: "Working"
        case .drop: "Drop"
        case .failure: "To failure"
        case .amrap: "AMRAP"
        }
    }

    private static func badge(of type: SetType) -> String? {
        switch type {
        case .drop: "D"
        case .failure: "F"
        case .amrap: "A"
        case .warmup, .working: nil
        }
    }
}
