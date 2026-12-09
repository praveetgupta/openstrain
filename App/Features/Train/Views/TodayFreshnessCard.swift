import CoreModels
import DesignSystem
import Scoring
import SwiftUI

/// Today's muscle freshness card: a small body map and one line on what is still tired. Shows
/// nothing when there was no strength training in the last two weeks. Taps through to
/// Train → Muscles → Freshness. Lane A places it on the Today screen.
struct TodayFreshnessCard: View {
    @Environment(\.appServices) private var services
    @Environment(ProAccess.self) private var pro

    var body: some View {
        // Muscle freshness is part of OpenStrain Pro. Without it Today shows no card; the locked
        // card with the way to the paywall is on Train → Muscles.
        if let feed = FreshnessFeed.current(for: services), feed.model.hasWorkouts, pro.isUnlocked(.muscleFreshness) {
            NavigationLink {
                MusclesView(environment: feed.environment, startOnFreshness: true)
            } label: {
                FreshnessCardBody(rows: feed.model.rows)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.freshness")
        }
    }
}

/// Keeps the card's data loaded while the card itself shows nothing.
///
/// A view that renders nothing cannot load its own data: `.task` and `.onReceive` only run on
/// views that exist, and an empty placeholder would still take a gap in Today's stack. So the
/// data lives here, loads once when the card is first asked for, and reloads whenever stored
/// data changes (a re-score after a workout or a sync, sample data, delete all).
@MainActor
final class FreshnessFeed {
    let environment: TrainEnvironment
    let model: MusclesModel

    private var observers: [any NSObjectProtocol] = []
    private static var current: (services: ObjectIdentifier, feed: FreshnessFeed)?

    /// The feed of the app's services, created and started on first use.
    static func current(for services: AppServices) -> FreshnessFeed? {
        let id = ObjectIdentifier(services)
        if let current, current.services == id { return current.feed }
        guard let environment = TrainEnvironment.live(services) else { return nil }
        current?.feed.stop()
        let feed = FreshnessFeed(environment: environment)
        feed.start()
        current = (id, feed)
        return feed
    }

    init(environment: TrainEnvironment) {
        self.environment = environment
        model = MusclesModel(environment: environment)
    }

    func start() {
        guard observers.isEmpty else { return }
        for name in [AppServices.dataDidChange, AppServices.dataDidReset] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    await self?.model.reload()
                }
            })
        }
        Task { await model.reload() }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }
}

/// What the card says about a set of muscles.
struct FreshnessSummary: Equatable {
    var headline: String
    var detail: String?

    init(rows: [MusclesModel.Row]) {
        let fatigued = rows.filter { $0.freshness == .fatigued }.sorted { $0.fatigue > $1.fatigue }
        let recovering = rows.filter { $0.freshness == .recovering }.sorted { $0.fatigue > $1.fatigue }
        var parts: [String] = []
        if !fatigued.isEmpty { parts.append("\(fatigued.count) fatigued") }
        if !recovering.isEmpty { parts.append("\(recovering.count) recovering") }
        headline = parts.isEmpty ? "All muscles fresh" : parts.joined(separator: ", ")
        let tired = fatigued.isEmpty ? recovering : fatigued
        detail = tired.isEmpty ? nil : Self.names(tired.map(\.muscle.displayName), limit: 3)
    }

    /// "Chest, Triceps and 2 more".
    static func names(_ names: [String], limit: Int) -> String {
        guard names.count > limit else { return names.joined(separator: ", ") }
        return names.prefix(limit).joined(separator: ", ") + " and \(names.count - limit) more"
    }
}

/// The card itself, from loaded rows.
struct FreshnessCardBody: View {
    let rows: [MusclesModel.Row]

    var body: some View {
        let summary = FreshnessSummary(rows: rows)
        let colors = Dictionary(uniqueKeysWithValues: rows.map { ($0.muscle, MusclesView.color($0.freshness)) })
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                ForEach(BodyMapSide.allCases, id: \.self) { side in
                    BodyMapView(side: side, colors: colors)
                }
            }
            .frame(width: 96, height: 108)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Muscle freshness").font(.headline)
                Text(summary.headline).font(.subheadline)
                if let detail = summary.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Muscle freshness")
        .accessibilityValue([summary.headline, summary.detail].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint("Opens the freshness map")
    }
}
