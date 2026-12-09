import CoreModels
import DesignSystem
import SwiftUI

struct TrainHomeView: View {
    private struct Session: Identifiable {
        let id = UUID()
        var routine: Routine?
        var draft: ActiveWorkoutDraft?
    }

    private struct RoutineDraft: Identifiable {
        let id = UUID()
        let routine: Routine
    }

    @State private var model: TrainHomeModel
    @State private var session: Session?
    @State private var routineDraft: RoutineDraft?
    @State private var confirmDiscard = false

    init(environment: TrainEnvironment) {
        _model = State(initialValue: TrainHomeModel(environment: environment))
    }

    var body: some View {
        List {
            if let draft = model.workoutInProgress {
                Section {
                    Button {
                        session = Session(draft: draft)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            IconRow(title: "Resume workout", systemImage: "play.fill").font(.headline)
                            Text("Started \(draft.startedAt.formatted(date: .abbreviated, time: .shortened)) · "
                                + (draft.completedSetCount == 1 ? "1 set done" : "\(draft.completedSetCount) sets done"))
                                .font(.caption)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .accessibilityIdentifier("train.resume")
                    Button("Discard this workout", role: .destructive) { confirmDiscard = true }
                        .accessibilityIdentifier("train.discardDraft")
                } footer: {
                    Text("This workout was in progress when the app was closed. Resume or discard it before starting another.")
                }
            } else {
                Section {
                    Button {
                        session = Session(routine: nil)
                    } label: {
                        IconRow(title: "Start empty workout", systemImage: "play.fill")
                            .font(.headline)
                    }
                    .accessibilityIdentifier("train.startEmpty")
                }
            }
            if let message = model.errorMessage {
                Section { Text(message).foregroundStyle(.red) }
            }
            Section {
                NavigationLink {
                    MusclesView(environment: model.environment)
                } label: {
                    IconRow(title: "Muscles: this week and freshness", systemImage: "figure.strengthtraining.traditional")
                }
                .accessibilityIdentifier("train.muscles")
                NavigationLink {
                    WorkoutHistoryView(environment: model.environment, unit: model.unit)
                } label: {
                    IconRow(title: "History calendar", systemImage: "calendar")
                }
                .accessibilityIdentifier("train.history")
            }
            routinesSection
            workoutsSection
            recordsSection
        }
        .navigationTitle("Train")
        .task { await model.reload() }
        .confirmationDialog("Discard the workout in progress?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard workout", role: .destructive) { Task { await model.discardWorkoutInProgress() } }
        } message: {
            Text("The sets you logged in it will not be saved.")
        }
        .onDataReset {
            // A workout or routine in progress belongs to data that no longer exists.
            session = nil
            routineDraft = nil
            await model.reload()
        }
        // A re-score writes each workout's Strain; show it when it arrives.
        .onDataChange { await model.reload() }
        .fullScreenCover(item: $session, onDismiss: { Task { await model.reload() } }, content: { session in
            NavigationStack {
                ActiveWorkoutView(environment: model.environment, routine: session.routine, unit: model.unit, draft: session.draft)
            }
            .preferredColorScheme(.dark)
        })
        .sheet(item: $routineDraft) { draft in
            NavigationStack {
                RoutineEditorView(routine: draft.routine, environment: model.environment) { routine in
                    Task { await model.save(routine) }
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    private var routinesSection: some View {
        Section("Routines") {
            ForEach(model.routines) { routine in
                Button {
                    session = Session(routine: routine)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(routine.name).foregroundStyle(.primary)
                        Text(routine.items.map { model.exerciseName($0.exerciseID) }.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(Palette.textSecondary)
                            .lineLimit(2)
                    }
                }
                .disabled(model.workoutInProgress != nil)
                .swipeActions {
                    Button("Delete", role: .destructive) { Task { await model.deleteRoutine(routine) } }
                    Button("Edit") { routineDraft = RoutineDraft(routine: routine) }
                }
            }
            Button {
                routineDraft = RoutineDraft(routine: Routine(name: ""))
            } label: {
                IconRow(title: "New routine", systemImage: "plus")
            }
            .accessibilityIdentifier("train.newRoutine")
        }
    }

    @ViewBuilder private var workoutsSection: some View {
        if !model.recentWorkouts.isEmpty {
            Section("Recent workouts") {
                ForEach(model.recentWorkouts) { workout in
                    NavigationLink {
                        WorkoutDetailView(workout: workout, environment: model.environment, unit: model.unit)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(workout.start, format: .dateTime.weekday(.wide).day().month())
                                Text(TrainFormat.duration(workout.end.timeIntervalSince(workout.start)))
                                    .font(.caption)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                            Spacer()
                            if let label = TrainFormat.effort(of: workout) {
                                Text(label)
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(Palette.textSecondary)
                            }
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { Task { await model.deleteWorkout(workout) } }
                    }
                }
            }
        }
    }

    @ViewBuilder private var recordsSection: some View {
        if !model.recentRecords.isEmpty {
            Section("Records") {
                ForEach(Array(model.recentRecords.enumerated()), id: \.offset) { _, record in
                    NavigationLink {
                        ExerciseDetailView(exerciseID: record.exerciseID, environment: model.environment)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.exerciseName(record.exerciseID))
                            Text(TrainFormat.record(record, unit: model.unit))
                                .font(.caption)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
            }
        }
    }
}
