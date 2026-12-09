import CoreModels
import DesignSystem
import ExerciseLibrary
import Storage
import SwiftUI

/// Root of Reports. The Trends tab creates it without arguments.
struct ReportsRootView: View {
    @Environment(\.appServices) private var services

    var body: some View {
        WeeklyReportView(database: services.database)
    }
}

/// The weekly report: averages against last week, training per muscle, records.
struct WeeklyReportView: View {
    @Environment(ProAccess.self) private var pro
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model: WeeklyReportModel
    private let library = try? ExerciseLibrary.bundled()

    init(database: AppDatabase) {
        _model = State(initialValue: WeeklyReportModel(database: database))
    }

    var body: some View {
        List {
            if let message = model.errorMessage {
                Section { Text(message).foregroundStyle(.red) }
            }
            Section {
                if model.thisWeek.daysWithScores == 0 {
                    Text("No scores this week yet. They appear once a device has synced or sample data is loaded.")
                        .font(.callout)
                        .foregroundStyle(Palette.textSecondary)
                }
                row("Recovery", model.thisWeek.recovery.map { "\(Int($0.rounded())) %" },
                    WeeklyReportModel.change(model.thisWeek.recovery, model.lastWeek.recovery))
                row("Day Strain", model.thisWeek.dayStrain.map { String(format: "%.1f", $0) },
                    WeeklyReportModel.change(model.thisWeek.dayStrain, model.lastWeek.dayStrain, digits: 1))
                row("Sleep performance", model.thisWeek.sleepPerformance.map { "\(Int(($0 * 100).rounded())) %" },
                    WeeklyReportModel.change(model.thisWeek.sleepPerformance.map { $0 * 100 }, model.lastWeek.sleepPerformance.map { $0 * 100 }))
                row("Sleep", model.thisWeek.sleepHours.map { String(format: "%.1f h", $0) },
                    WeeklyReportModel.change(model.thisWeek.sleepHours, model.lastWeek.sleepHours, digits: 1))
            } header: {
                Text(title)
            } footer: {
                Text("Averages of the last 7 days. The change is against the 7 days before.")
            }
            Section("Strength training") {
                LabeledContent("Workouts", value: String(model.workoutCount))
                LabeledContent("Time", value: Self.duration(model.trainingSeconds))
                if !model.muscles.isEmpty, !pro.isUnlocked(.weeklyMuscleMap) {
                    // Sets per muscle for the week are the weekly muscle map in list form.
                    ProLockedCard(feature: .weeklyMuscleMap).proCardRow()
                } else {
                    ForEach(model.muscles) { item in
                        LabeledContent(item.muscle.displayName, value: String(format: "%.1f sets", item.effectiveSets))
                    }
                }
                if model.muscles.isEmpty {
                    Text("No strength workouts this week.").font(.callout).foregroundStyle(Palette.textSecondary)
                }
            }
            if !model.records.isEmpty {
                Section("Records this week") {
                    ForEach(Array(model.records.enumerated()), id: \.offset) { _, record in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(library?.exercise(id: record.exerciseID)?.name ?? record.exerciseID)
                            Text(TrainFormat.record(record, unit: .kilograms))
                                .font(.caption)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Weekly report")
        .task { await model.reload() }
        .onDataReset { await model.reload() }
        .onDataChange { await model.reload() }
    }

    private var title: String {
        guard let start = model.weekStart, let end = model.weekEnd else { return "This week" }
        return "\(start.description) to \(end.description)"
    }

    /// Name on the left and value on the right; stacked at accessibility text sizes, where the
    /// two do not fit side by side.
    private func row(_ name: String, _ value: String?, _ change: String?) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout())
        return layout {
            Text(name)
            if !stacked { Spacer() }
            VStack(alignment: stacked ? .leading : .trailing, spacing: 2) {
                Text(value ?? "–").font(.body.monospacedDigit())
                if let change {
                    Text(change).font(.caption).foregroundStyle(Palette.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }
}
