import CoreModels
import DesignSystem
import Scoring
import SwiftUI

/// Shown after Finish: what the workout hit, how big it was, records and what to do next time.
struct WorkoutSummaryView: View {
    let summary: WorkoutSummary
    let unit: WeightUnit
    let saveToHealth: () async -> ActiveWorkoutModel.HealthSaveOutcome
    let onDone: () -> Void

    @Environment(ProAccess.self) private var pro
    @State private var healthOutcome: ActiveWorkoutModel.HealthSaveOutcome?
    @State private var isSavingToHealth = false

    var body: some View {
        List {
            Section("Muscles worked") {
                MuscleHeatmapView(effectiveSets: summary.effectiveSets)
                    .frame(maxWidth: 360)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                MuscleSetList(effectiveSets: summary.effectiveSets)
            }
            Section("Session") {
                LabeledContent("Duration", value: TrainFormat.duration(summary.workout.end.timeIntervalSince(summary.workout.start)))
                LabeledContent("Sets", value: String(summary.completedSets))
                LabeledContent("Volume", value: TrainFormat.weight(summary.volumeKg, unit: unit))
                LabeledContent("Muscular load", value: "×\(TrainFormat.number(summary.normalisedLoad)) of your typical session")
                if let strain = summary.scoredStrain {
                    LabeledContent("Strain", value: String(format: "%.1f", strain))
                        .accessibilityIdentifier("summary.strain")
                } else {
                    LabeledContent("Strain from your sets", value: String(format: "%.1f", summary.strainFromSets))
                        .accessibilityIdentifier("summary.strain")
                    Text("An estimate from the sets alone. Heart rate during the session adds to it once your wearable has synced.")
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                }
                if summary.usedDefaultBodyweight {
                    Text("Bodyweight exercises were scored with 70 kg. Add your weight to your profile for your own numbers.")
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            if !summary.celebratedRecords.isEmpty {
                Section("New records") {
                    ForEach(Array(summary.celebratedRecords.enumerated()), id: \.offset) { _, detection in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(summary.exerciseNames[detection.record.exerciseID] ?? detection.record.exerciseID,
                                  systemImage: "trophy.fill")
                            Text(TrainFormat.record(detection.record, unit: unit))
                                .font(.caption)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
            }
            if !summary.suggestions.isEmpty, !pro.isUnlocked(.progressionSuggestions) {
                Section("Next time") { ProLockedCard(feature: .progressionSuggestions).proCardRow() }
            } else if !summary.suggestions.isEmpty {
                Section {
                    ForEach(summary.suggestions) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            Text(Self.describe(item.suggestion, unit: unit))
                                .font(.caption)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                } header: {
                    Text("Next time")
                } footer: {
                    Text("Muscular load and these suggestions are estimates from your logged sets.")
                }
            }
            healthSection
        }
        .navigationTitle("Workout saved")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: onDone)
                    .accessibilityIdentifier("summary.done")
            }
        }
    }

    private var healthSection: some View {
        Section {
            switch healthOutcome {
            case .saved:
                Label("Saved to Apple Health", systemImage: "checkmark.circle.fill")
            case .unavailable:
                Text("Apple Health is not available, or OpenStrain may not write workouts. The workout is saved in OpenStrain.")
                    .font(.callout)
                    .foregroundStyle(Palette.textSecondary)
            case .failed, nil:
                Button {
                    isSavingToHealth = true
                    Task {
                        healthOutcome = await saveToHealth()
                        isSavingToHealth = false
                    }
                } label: {
                    Label("Save to Apple Health", systemImage: "heart.text.square")
                }
                .disabled(isSavingToHealth)
                .accessibilityIdentifier("summary.saveToHealth")
                if healthOutcome == .failed {
                    Text("Saving to Apple Health failed. Try again.").font(.caption).foregroundStyle(.red)
                }
            }
        } footer: {
            Text("Saves this session as a strength workout with its start and end time. Nothing from other devices is written.")
        }
    }

    static func describe(_ suggestion: StrengthProgression.Suggestion, unit: WeightUnit) -> String {
        let weight = TrainFormat.weight(suggestion.weightKg, unit: unit)
        let reps = "\(suggestion.repRange.lowerBound)–\(suggestion.repRange.upperBound) reps"
        let sets = suggestion.sets == 1 ? "1 set" : "\(suggestion.sets) sets"
        switch suggestion.action {
        case .increase: return "Add weight: \(weight), \(sets) of \(reps)."
        case .repeat: return "Repeat \(weight) and aim for more reps (\(sets) of \(reps))."
        case .deload: return "Take weight off: \(weight), \(sets) of \(reps)."
        case .hold: return "Recovery is low today: hold \(weight), \(sets) of \(reps)."
        }
    }
}

/// Effective sets per muscle as numbers, largest first, so the heatmap never relies on colour.
struct MuscleSetList: View {
    let effectiveSets: [Muscle: Double]

    var body: some View {
        let rows = Muscle.allCases
            .compactMap { muscle in effectiveSets[muscle].map { (muscle, $0) } }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
        ForEach(rows, id: \.0) { muscle, sets in
            LabeledContent(muscle.displayName, value: "\(TrainFormat.number(sets)) sets")
        }
    }
}
