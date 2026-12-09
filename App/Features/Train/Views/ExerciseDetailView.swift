import Charts
import CoreModels
import DesignSystem
import ExerciseLibrary
import SwiftUI

/// One exercise: muscles on the body map, estimated one-rep-max trend, records, past sessions.
struct ExerciseDetailView: View {
    let exerciseID: String
    let environment: TrainEnvironment

    @State private var model: ExerciseDetailModel

    init(exerciseID: String, environment: TrainEnvironment) {
        self.exerciseID = exerciseID
        self.environment = environment
        _model = State(initialValue: ExerciseDetailModel(exerciseID: exerciseID, environment: environment))
    }

    private var exercise: LibraryExercise? { environment.library.exercise(id: exerciseID) }

    var body: some View {
        List {
            if model.failed {
                Text("This exercise could not be loaded.").foregroundStyle(.red)
            }
            if let exercise { musclesSection(exercise) }
            trendSection
            if !model.records.isEmpty {
                Section("Records") {
                    ForEach(Array(model.records.enumerated()), id: \.offset) { _, record in
                        LabeledContent {
                            Text(record.achievedAt, format: .dateTime.day().month().year())
                        } label: {
                            Text(TrainFormat.record(record, unit: model.unit))
                        }
                    }
                }
            }
            historySection
            if let steps = exercise?.instructions, !steps.isEmpty {
                Section {
                    DisclosureGroup("How to do it") {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                            Text("\(index + 1). \(step)").font(.callout)
                        }
                    }
                }
            }
        }
        .navigationTitle(exercise?.name ?? exerciseID)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.reload() }
        .onDataReset { await model.reload() }
    }

    private func musclesSection(_ exercise: LibraryExercise) -> some View {
        let primary = BodyMapIntensity.high.color
        let secondary = BodyMapIntensity.light.color
        var colors: [Muscle: Color] = [:]
        var spoken: [Muscle: String] = [:]
        for muscle in exercise.secondaryMuscles {
            colors[muscle] = secondary
            spoken[muscle] = "helper muscle"
        }
        for muscle in exercise.primaryMuscles {
            colors[muscle] = primary
            spoken[muscle] = "main muscle"
        }
        return Section("Muscles") {
            HStack(alignment: .top, spacing: 16) {
                ForEach(BodyMapSide.allCases, id: \.self) { side in
                    BodyMapView(side: side, colors: colors, accessibilityValues: spoken)
                }
            }
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            LabeledContent("Main", value: exercise.primaryMuscles.map(\.displayName).joined(separator: ", "))
            if !exercise.secondaryMuscles.isEmpty {
                LabeledContent("Helpers", value: exercise.secondaryMuscles.map(\.displayName).joined(separator: ", "))
            }
        }
    }

    @ViewBuilder private var trendSection: some View {
        let trend = model.trend
        if trend.count >= 2 {
            Section {
                Chart(trend) { session in
                    LineMark(
                        x: .value("Date", session.date),
                        y: .value("Estimated 1RM", model.unit.display(kilograms: session.bestE1RM ?? 0))
                    )
                    PointMark(
                        x: .value("Date", session.date),
                        y: .value("Estimated 1RM", model.unit.display(kilograms: session.bestE1RM ?? 0))
                    )
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .foregroundStyle(Palette.strain)
                .frame(height: 180)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Estimated one-rep max over \(trend.count) sessions")
                .accessibilityValue(Self.trendSummary(trend, unit: model.unit))
            } header: {
                Text("Estimated 1RM (\(model.unit.symbol))")
            } footer: {
                Text("Estimated from your best set of each session. It is an estimate, not a tested maximum.")
            }
        }
    }

    /// "From 105 kg to 116.7 kg, best 116.7 kg."
    static func trendSummary(_ trend: [ExerciseSession], unit: WeightUnit) -> String {
        let values = trend.compactMap(\.bestE1RM)
        guard let first = values.first, let last = values.last, let best = values.max() else { return "" }
        return "From \(TrainFormat.weight(first, unit: unit)) to \(TrainFormat.weight(last, unit: unit)), "
            + "best \(TrainFormat.weight(best, unit: unit))."
    }

    private var historySection: some View {
        Section("History") {
            if model.sessions.isEmpty {
                Text("No sets logged for this exercise yet.").foregroundStyle(Palette.textSecondary)
            }
            ForEach(model.sessions) { session in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(session.date, format: .dateTime.weekday().day().month().year())
                        Spacer()
                        if let estimate = session.bestE1RM {
                            Text("e1RM \(TrainFormat.weight(estimate, unit: model.unit))")
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .font(.callout)
                    Text(session.sets.map {
                        TrainFormat.set(reps: $0.reps, weightKg: $0.weightKg, durationSeconds: $0.durationSeconds, unit: model.unit)
                    }.joined(separator: " · "))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
