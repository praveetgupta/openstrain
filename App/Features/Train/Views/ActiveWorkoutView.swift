import CoreModels
import DesignSystem
import ExerciseLibrary
import SwiftUI

/// The workout in progress: exercise cards, quick log, rest timer, finish.
struct ActiveWorkoutView: View {
    let environment: TrainEnvironment
    let unit: WeightUnit

    @Environment(\.dismiss) private var dismiss
    @State private var model: ActiveWorkoutModel
    @State private var quickLog = ""
    @State private var showPicker = false
    @State private var confirmDiscard = false
    @State private var summary: WorkoutSummary?
    @State private var showSummary = false

    init(environment: TrainEnvironment, routine: Routine?, unit: WeightUnit, draft: ActiveWorkoutDraft? = nil) {
        self.environment = environment
        self.unit = unit
        _model = State(initialValue: ActiveWorkoutModel(environment: environment, routine: routine, restoring: draft))
    }

    var body: some View {
        ScrollViewReader { proxy in
            workoutList
                .onChange(of: model.entries.count) { old, new in
                    guard new > old, let last = model.entries.last else { return }
                    withAnimation { proxy.scrollTo(ExerciseSection.addSetRowID(last.id), anchor: .bottom) }
                }
        }
    }

    private var workoutList: some View {
        List {
            Section {
                clock
                if model.restTimer.isRunning { RestTimerRow(timer: model.restTimer) }
            }
            quickLogSection
            ForEach(model.entries) { entry in
                ExerciseSection(entry: entry, model: model, unit: unit)
            }
            Section("Notes") {
                TextField("How did it go?", text: $model.notes, axis: .vertical)
                    .lineLimit(1...4)
                    .accessibilityIdentifier("workout.notes")
            }
            if let message = model.errorMessage {
                Section { Text(message).foregroundStyle(.red) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                showPicker = true
            } label: {
                Label("Add exercise", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
            .accessibilityIdentifier("workout.addExercise")
        }
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task { await model.loadRoutine() }
        .onDataReset {
            await model.close(removingDraft: false)
            dismiss()
        }
        .onChange(of: model.notes) { model.changed() }
        // iOS may close the app while it is in the background: keep the workout before that.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            Task { await model.saveDraftNow() }
        }
        .sheet(isPresented: $showPicker) {
            NavigationStack {
                ExercisePickerView(library: environment.library) { exercise in
                    Task { await model.addExercise(exercise) }
                }
            }
            .preferredColorScheme(.dark)
        }
        .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard workout", role: .destructive) {
                Task {
                    await model.close(removingDraft: true)
                    dismiss()
                }
            }
        } message: {
            Text("The sets you logged will not be saved.")
        }
        .navigationDestination(isPresented: $showSummary) {
            if let summary {
                WorkoutSummaryView(
                    summary: summary, unit: unit, saveToHealth: { await model.saveToHealth(summary.workout) },
                    onDone: { dismiss() }
                )
                    .navigationBarBackButtonHidden()
            }
        }
    }

    private var clock: some View {
        TimelineView(.periodic(from: model.startedAt, by: 1)) { context in
            HStack {
                Label("Elapsed", systemImage: "stopwatch")
                Spacer()
                Text(TrainFormat.duration(context.date.timeIntervalSince(model.startedAt)))
                    .font(.title3.monospacedDigit())
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var quickLogSection: some View {
        Section {
            TextField("Quick log: bench 80x8x3, rdl 100x10x3", text: $quickLog)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(submitQuickLog)
                .accessibilityIdentifier("workout.quickLog")
            ForEach(Array(model.quickLogIssues.enumerated()), id: \.offset) { _, issue in
                Text("Could not read “\(issue.text)”: \(Self.explain(issue.reason))")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        } footer: {
            Text("Type sets as weight × reps × sets. Separate exercises with commas.")
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
                if model.entries.isEmpty {
                    Task {
                        await model.close(removingDraft: true)
                        dismiss()
                    }
                } else {
                    confirmDiscard = true
                }
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Finish") {
                Task {
                    if let finished = await model.finish() {
                        summary = finished
                        showSummary = true
                        summary?.scoredStrain = await model.workoutSaved(finished.workout)
                    }
                }
            }
            .disabled(!model.canFinish)
            .accessibilityIdentifier("workout.finish")
        }
    }

    private func submitQuickLog() {
        let text = quickLog
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task {
            let defaultUnit: QuickLogParser.WeightUnit = unit == .pounds ? .pounds : .kilograms
            if await model.applyQuickLog(text, defaultUnit: defaultUnit), model.quickLogIssues.isEmpty {
                quickLog = ""
            }
        }
    }

    private static func explain(_ reason: QuickLogIssue.Reason) -> String {
        switch reason {
        case .missingExercise: "start with an exercise name."
        case .unreadableSets: "write sets like 80x8x3 or 3x8 @ 80."
        case .outOfRange: "a number is out of range."
        }
    }
}

/// Countdown with −15 s, +15 s and skip.
private struct RestTimerRow: View {
    let timer: RestTimerModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let remaining = timer.remaining(at: context.date)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Rest", systemImage: "timer")
                    Spacer()
                    Text(TrainFormat.duration(remaining.rounded(.up)))
                        .font(.title3.monospacedDigit())
                        .accessibilityIdentifier("workout.restRemaining")
                }
                ProgressView(value: timer.totalSeconds > 0 ? 1 - remaining / timer.totalSeconds : 0)
                    .tint(Palette.strain)
                HStack {
                    Button("−15 s") { timer.adjust(by: -15) }
                    Spacer()
                    Button("Skip") { timer.cancel() }
                    Spacer()
                    Button("+15 s") { timer.adjust(by: 15) }
                }
                .buttonStyle(.borderless)
                .font(.callout)
            }
        }
    }
}
