import CoreModels
import ExerciseLibrary
import SwiftUI

struct StartView: View {
    let recorder: WorkoutRecorder

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "dumbbell.fill")
                .font(.title)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Button {
                Task { await recorder.start() }
            } label: {
                Text(recorder.phase == .starting ? "Starting…" : "Start strength workout")
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .disabled(recorder.phase == .starting)
            Text("Not a medical device.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }
}

/// Pages while a workout runs: live numbers, logging a set, the sets so far.
struct ActiveWorkoutView: View {
    let recorder: WorkoutRecorder

    var body: some View {
        TabView {
            MetricsPage(recorder: recorder)
            LogSetPage(recorder: recorder)
            SetsPage(recorder: recorder)
        }
        .tabViewStyle(.verticalPage)
    }
}

private struct MetricsPage: View {
    let recorder: WorkoutRecorder

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TimelineView(.periodic(from: recorder.startedAt ?? .now, by: 1)) { context in
                Text(WatchFormat.duration(context.date.timeIntervalSince(recorder.startedAt ?? context.date)))
                    .font(.title2.monospacedDigit())
                    .foregroundStyle(.yellow)
                    .accessibilityLabel("Elapsed time")
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(recorder.heartRate.map { String(Int($0.rounded())) } ?? "–")
                    .font(.title.monospacedDigit())
                Text("BPM").font(.footnote).foregroundStyle(.secondary)
                Image(systemName: "heart.fill").foregroundStyle(.red).accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            Text(detailLine)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(recorder.phase == .ending ? "Saving…" : "End workout", role: .destructive) {
                Task { await recorder.end() }
            }
            .disabled(recorder.phase == .ending)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private var detailLine: String {
        var parts = [recorder.sets.count == 1 ? "1 set" : "\(recorder.sets.count) sets"]
        if let energy = recorder.kilocalories { parts.append("\(Int(energy.rounded())) kcal") }
        if !recorder.usesHealth { parts.append("no heart rate") }
        return parts.joined(separator: " · ")
    }
}

private struct LogSetPage: View {
    let recorder: WorkoutRecorder

    @State private var exercise: LibraryExercise?
    @State private var weight = 20.0
    @State private var reps = 8
    @State private var showPicker = false

    private let unit = WatchUnit.current

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Button {
                    showPicker = true
                } label: {
                    Text(exercise?.name ?? "Choose exercise")
                        .lineLimit(2)
                        .frame(maxWidth: .infinity)
                }
                Stepper(value: $weight, in: 0...unit.maximum, step: unit.step) {
                    Text("\(WatchFormat.number(weight)) \(unit.symbol)").monospacedDigit()
                }
                .accessibilityLabel("Weight")
                Stepper(value: $reps, in: 1...50) {
                    Text(reps == 1 ? "1 rep" : "\(reps) reps").monospacedDigit()
                }
                .accessibilityLabel("Reps")
                Button("Log set") {
                    guard let exercise else { return }
                    recorder.logSet(exerciseID: exercise.id, weightKg: unit.kilograms(weight), reps: reps)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(exercise == nil)
                RestCountdown(recorder: recorder)
            }
        }
        .sheet(isPresented: $showPicker) {
            ExercisePicker { picked in
                exercise = picked
                if let last = recorder.lastSet(of: picked.id) {
                    weight = unit.display(kilograms: last.weightKg ?? 0)
                    reps = last.reps ?? reps
                }
            }
        }
    }
}

private struct RestCountdown: View {
    let recorder: WorkoutRecorder

    var body: some View {
        if let end = recorder.restEndsAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack {
                    Text("Rest \(WatchFormat.duration(max(0, end.timeIntervalSince(context.date))))")
                        .font(.footnote.monospacedDigit())
                    Spacer()
                    Button("Skip") { recorder.cancelRest() }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                }
            }
        }
    }
}

private struct SetsPage: View {
    let recorder: WorkoutRecorder

    private let library = try? ExerciseLibrary.bundled()
    private let unit = WatchUnit.current

    var body: some View {
        List {
            if recorder.sets.isEmpty {
                Text("No sets yet. Swipe up to log one.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(recorder.sets.reversed()) { set in
                VStack(alignment: .leading) {
                    Text(library?.exercise(id: set.exerciseID)?.name ?? set.exerciseID)
                        .font(.footnote)
                        .lineLimit(1)
                    Text(WatchFormat.set(set, unit: unit)).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            if !recorder.sets.isEmpty {
                Button("Remove last set", role: .destructive) { recorder.removeLastSet() }
            }
        }
    }
}

/// The common lifts (the ones with short names) first; dictation or scribble searches all 880.
private struct ExercisePicker: View {
    let onPick: (LibraryExercise) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private let library = try? ExerciseLibrary.bundled()

    private var results: [LibraryExercise] {
        guard let library else { return [] }
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { return library.search(query, limit: 25) }
        return library.exercises.filter { !$0.aliases.isEmpty && $0.category != .stretching }
    }

    var body: some View {
        NavigationStack {
            List(results) { exercise in
                Button(exercise.name) {
                    onPick(exercise)
                    dismiss()
                }
            }
            .searchable(text: $query, prompt: "Search")
            .navigationTitle("Exercise")
        }
    }
}

struct FinishedView: View {
    let result: WorkoutRecorder.Result
    let onDone: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Workout saved").font(.headline)
                Text("\(WatchFormat.duration(result.duration)) · \(result.setCount == 1 ? "1 set" : "\(result.setCount) sets")")
                    .monospacedDigit()
                if let heart = result.averageHeartRate {
                    Text("Average \(Int(heart.rounded())) BPM").font(.footnote)
                }
                Text(result.delivery == .queued
                    ? "It appears in OpenStrain on your iPhone the next time the two connect."
                    : "This watch could not reach the iPhone app, so the sets stay on the watch only until you close this screen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if !result.savedToHealth {
                    Text("Not saved to Apple Health.").font(.footnote).foregroundStyle(.secondary)
                }
                Button("Done", action: onDone)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Kilograms, or pounds where the watch's region uses them. Sets always travel in kilograms.
struct WatchUnit: Equatable {
    static let kilogramsPerPound = 0.45359237
    static var current: WatchUnit { WatchUnit(usesPounds: Locale.current.measurementSystem == .us) }

    var usesPounds: Bool

    var symbol: String { usesPounds ? "lb" : "kg" }
    var step: Double { usesPounds ? 5 : 2.5 }
    var maximum: Double { usesPounds ? 1000 : 500 }

    func kilograms(_ display: Double) -> Double {
        usesPounds ? display * Self.kilogramsPerPound : display
    }

    /// A stored weight in this unit, on the stepper's grid.
    func display(kilograms: Double) -> Double {
        let value = usesPounds ? kilograms / Self.kilogramsPerPound : kilograms
        return (value / step).rounded() * step
    }
}

enum WatchFormat {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }

    static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    static func set(_ set: WorkoutSet, unit: WatchUnit) -> String {
        let reps = set.reps ?? 0
        guard let kilograms = set.weightKg, kilograms > 0 else { return reps == 1 ? "1 rep" : "\(reps) reps" }
        return "\(number(unit.display(kilograms: kilograms))) \(unit.symbol) × \(reps)"
    }
}
