import CoreModels
import DesignSystem
import Scoring
import SwiftUI

/// Today: Recovery, Strain and Sleep at a glance, read from the cached daily metrics.
struct TodayView: View {
    @Environment(\.appServices) private var services
    @State private var model: TodayModel?
    @State private var canConnectHealth = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            switch model?.state ?? .loading {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .empty:
                emptyState
            case .failed(let message):
                ContentUnavailableView("Something went wrong", systemImage: "exclamationmark.triangle", description: Text(message))
            case .loaded(let snapshot):
                loaded(snapshot)
            }
        }
        .background(Palette.background)
        .navigationTitle("Today")
        // A sync that finishes in the background, an import or a delete changes what Today shows.
        .onReceive(NotificationCenter.default.publisher(for: AppServices.dataDidChange)) { _ in
            Task { await model?.load() }
        }
        .task {
            if model == nil { model = TodayModel(services: services) }
            canConnectHealth = await model?.canConnectAppleHealth() ?? false
            await model?.load()
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No data yet", systemImage: "gauge.with.dots.needle.67percent")
        } description: {
            Text("Connect Apple Health to see your own scores, or look around with sample data. The first sync reads your last 90 days.")
        } actions: {
            if canConnectHealth {
                Button("Connect Apple Health") {
                    Task { await model?.connectAppleHealth() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model?.isWorking ?? false)
                .accessibilityIdentifier("today.connectHealth")
            }
            Button("Try with sample data") {
                Task { await model?.loadSampleData() }
            }
            .buttonStyle(.bordered)
            .disabled(model?.isWorking ?? false)
            .accessibilityIdentifier("today.trySampleData")
            if model?.isWorking ?? false {
                ProgressView("Working…")
            }
            Text(Copy.medicalDisclaimer)
                .font(.footnote)
                .foregroundStyle(Palette.textSecondary)
                .padding(.top)
        }
    }

    private func loaded(_ snapshot: TodaySnapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(snapshot)
                gauges(snapshot)
                Text(snapshot.coachLine)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityIdentifier("today.coach")
                if snapshot.mode == .lite {
                    Text(Copy.recoveryLite)
                        .font(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                if !snapshot.chips.isEmpty { chips(snapshot.chips) }
                // Lane B's muscle-freshness map. Renders nothing without recent strength training.
                TodayFreshnessCard()
                if !snapshot.workouts.isEmpty { workouts(snapshot.workouts) }
                Text(Copy.medicalDisclaimer)
                    .font(.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
            .padding()
        }
        .refreshable { await model?.refresh() }
    }

    private func header(_ snapshot: TodaySnapshot) -> some View {
        HStack {
            Text(Format.day(snapshot.day)).font(.headline)
            Spacer()
            if snapshot.isSampleData {
                Label("Sample data", systemImage: "testtube.2")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Palette.surface, in: Capsule())
                    .accessibilityIdentifier("today.sampleBadge")
            }
        }
    }

    private func gauges(_ snapshot: TodaySnapshot) -> some View {
        // Side by side normally; one under the other at accessibility text sizes.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            NavigationLink {
                RecoveryDetailView(day: snapshot.day)
            } label: {
                RingGauge(
                    fraction: snapshot.recovery.map { Double($0) / 100 },
                    title: snapshot.mode == .lite ? "Recovery (Lite)" : "Recovery",
                    valueText: snapshot.recovery.map { "\($0)%" } ?? "–",
                    caption: snapshot.band.map { snapshot.isCalibrating ? "\($0.label), calibrating" : $0.label } ?? "Calibrating",
                    color: snapshot.band.map(Palette.color(for:)) ?? Palette.textSecondary
                )
            }
            .accessibilityIdentifier("today.recovery")
            NavigationLink {
                StrainDetailView(day: snapshot.day)
            } label: {
                RingGauge(
                    fraction: snapshot.strain.map { $0 / 21 },
                    title: "Strain",
                    valueText: snapshot.strain.map(Format.strain) ?? "–",
                    caption: snapshot.strainTarget.map { "Target \(Format.range($0))" },
                    color: Palette.strain,
                    target: snapshot.strainTarget.map { ($0.lowerBound / 21)...($0.upperBound / 21) }
                )
            }
            .accessibilityIdentifier("today.strain")
            NavigationLink {
                SleepDetailView(day: snapshot.day)
            } label: {
                RingGauge(
                    fraction: snapshot.sleepPerformance,
                    title: "Sleep",
                    valueText: snapshot.sleepPerformance.map(Format.percent) ?? "–",
                    caption: snapshot.sleepSeconds.map(Format.duration),
                    color: Palette.sleep
                )
            }
            .accessibilityIdentifier("today.sleep")
        }
        .buttonStyle(.plain)
    }

    private func chips(_ chips: [MetricChip]) -> some View {
        // Two columns while the text is small enough to fit them; one column from extra-large text on.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize > .large ? 280 : 150), spacing: 10)], spacing: 10) {
            ForEach(chips) { chip in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chip.title).font(.caption).foregroundStyle(Palette.textSecondary)
                        Text(chip.valueText).font(.headline).monospacedDigit()
                    }
                    Spacer()
                    Image(systemName: chip.trend.symbol).foregroundStyle(Palette.textSecondary)
                }
                .padding(12)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(chip.title)
                .accessibilityValue("\(chip.valueText), \(chip.trend.text)")
            }
        }
    }

    private func workouts(_ workouts: [Workout]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Workouts").font(.headline)
            ForEach(workouts) { workout in
                HStack {
                    VStack(alignment: .leading) {
                        Text(workout.type.displayName)
                        Text(Format.duration(workout.durationSeconds)).font(.caption).foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                    if let strain = workout.strain {
                        Text("Strain \(Format.strain(strain))").monospacedDigit()
                    }
                }
                .padding(12)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

extension WorkoutType {
    var displayName: String {
        switch self {
        case .strength: "Strength"
        case .functionalStrength: "Functional strength"
        case .running: "Run"
        case .walking: "Walk"
        case .hiking: "Hike"
        case .cycling: "Ride"
        case .swimming: "Swim"
        case .rowing: "Row"
        case .elliptical: "Elliptical"
        case .hiit: "HIIT"
        case .yoga: "Yoga"
        case .pilates: "Pilates"
        case .dance: "Dance"
        case .stairClimbing: "Stairs"
        case .racketSport: "Racket sport"
        case .teamSport: "Team sport"
        case .other: "Workout"
        }
    }
}
