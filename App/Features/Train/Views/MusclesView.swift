import CoreModels
import DesignSystem
import Scoring
import SwiftUI

/// Weekly effective sets per muscle against the target band, and the muscle freshness map.
struct MusclesView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case week = "This week"
        case freshness = "Freshness"

        var id: String { rawValue }
    }

    @Environment(ProAccess.self) private var pro
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model: MusclesModel
    @State private var mode: Mode

    /// Both views are part of OpenStrain Pro; the numbers behind them are stored either way.
    private var feature: ProFeature { mode == .week ? .weeklyMuscleMap : .muscleFreshness }

    init(environment: TrainEnvironment, startOnFreshness: Bool = false) {
        _model = State(initialValue: MusclesModel(environment: environment))
        _mode = State(initialValue: startOnFreshness ? .freshness : .week)
    }

    var body: some View {
        List {
            Section {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("muscles.mode")
                if pro.isUnlocked(feature) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(BodyMapSide.allCases, id: \.self) { side in
                            BodyMapView(side: side, colors: colors, accessibilityValues: spokenValues)
                        }
                    }
                    .frame(maxWidth: 360)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    legend
                }
            }
            if pro.isUnlocked(feature) {
                unlockedSections
            } else {
                Section { ProLockedCard(feature: feature).proCardRow() }
            }
        }
        .navigationTitle("Muscles")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.reload() }
        .onDataReset { await model.reload() }
        .onDataChange { await model.reload() }
    }

    @ViewBuilder private var unlockedSections: some View {
        if let message = model.errorMessage {
            Section { Text(message).foregroundStyle(.red) }
        }
        if !model.hasWorkouts {
            Section { Text("Log a workout to see your muscles here.").foregroundStyle(Palette.textSecondary) }
        }
        switch mode {
        case .week: weekSections
        case .freshness: freshnessSection
        }
    }

    // MARK: - This week

    @ViewBuilder private var weekSections: some View {
        Section {
            ForEach(model.rows.sorted { $0.weeklySets > $1.weeklySets }) { row in
                HStack {
                    Circle().fill(Self.color(row.status)).frame(width: 10, height: 10)
                    Text(row.muscle.displayName)
                    Spacer()
                    Text("\(TrainFormat.number(row.weeklySets)) sets · \(row.status.label)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Effective sets, last 7 days")
        } footer: {
            Text("A working set counts 1 for its main muscles and 0.5 for the helpers, scaled by effort.")
        }
        Section("Weekly target per muscle") {
            Stepper("From \(model.target.lowerBound) sets", value: targetBinding(\.lowerBound), in: MusclesModel.targetBounds)
            Stepper("To \(model.target.upperBound) sets", value: targetBinding(\.upperBound), in: MusclesModel.targetBounds)
        }
    }

    private func targetBinding(_ bound: KeyPath<ClosedRange<Int>, Int>) -> Binding<Int> {
        Binding(
            get: { model.target[keyPath: bound] },
            set: { value in
                let low = bound == \.lowerBound ? value : min(model.target.lowerBound, value)
                let high = bound == \.upperBound ? value : max(model.target.upperBound, value)
                Task { await model.setTarget(low...max(low, high)) }
            }
        )
    }

    // MARK: - Freshness

    private var freshnessSection: some View {
        Section {
            ForEach(model.rows.sorted { $0.fatigue > $1.fatigue }) { row in
                HStack {
                    Circle().fill(Self.color(row.freshness)).frame(width: 10, height: 10)
                    Text(row.muscle.displayName)
                    Spacer()
                    Text(Self.label(row.freshness))
                        .font(.callout)
                        .foregroundStyle(Palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("How ready each muscle looks")
        } footer: {
            Text("An estimate from your logged sets and how long ago they were. It is not a measurement.")
        }
    }

    // MARK: - Colours and labels

    private var colors: [Muscle: Color] {
        Dictionary(uniqueKeysWithValues: model.rows.map { row in
            switch mode {
            case .week: (row.muscle, row.weeklySets > 0 ? Self.color(row.status) : BodyMapStyle.muscle)
            case .freshness: (row.muscle, Self.color(row.freshness))
            }
        })
    }

    private var spokenValues: [Muscle: String] {
        Dictionary(uniqueKeysWithValues: model.rows.map { row in
            switch mode {
            case .week: (row.muscle, "\(TrainFormat.number(row.weeklySets)) sets this week, \(row.status.label)")
            case .freshness: (row.muscle, Self.label(row.freshness))
            }
        })
    }

    private var legend: some View {
        let items: [(Color, String)] = mode == .week
            ? [(Self.color(WeeklyVolumeStatus.under), "Under"), (Self.color(WeeklyVolumeStatus.onTarget), "On target"),
               (Self.color(WeeklyVolumeStatus.over), "Over")]
            : MuscleFreshnessState.allCases.map { (Self.color($0), Self.label($0)) }
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            ForEach(items, id: \.1) { color, text in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 14, height: 14)
                    Text(text).font(.caption).foregroundStyle(Palette.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Colour scale: " + items.map(\.1).joined(separator: ", "))
    }

    static func color(_ status: WeeklyVolumeStatus) -> Color {
        switch status {
        case .under: BodyMapIntensity.light.color
        case .onTarget: Palette.color(for: .green)
        case .over: BodyMapIntensity.high.color
        }
    }

    static func color(_ state: MuscleFreshnessState) -> Color {
        switch state {
        case .fresh: Palette.color(for: .green)
        case .recovering: Palette.color(for: .yellow)
        case .fatigued: Palette.color(for: .red)
        }
    }

    static func label(_ state: MuscleFreshnessState) -> String {
        switch state {
        case .fresh: "Fresh"
        case .recovering: "Recovering"
        case .fatigued: "Fatigued"
        }
    }
}
