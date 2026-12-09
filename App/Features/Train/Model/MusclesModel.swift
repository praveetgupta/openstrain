import CoreModels
import Foundation
import Observation
import Scoring

/// How a muscle's week compares with the target band of effective sets.
enum WeeklyVolumeStatus: String, Equatable, Sendable {
    case under, onTarget, over

    init(sets: Double, target: ClosedRange<Int>) {
        if sets < Double(target.lowerBound) {
            self = .under
        } else {
            self = sets > Double(target.upperBound) ? .over : .onTarget
        }
    }

    var label: String {
        switch self {
        case .under: "under"
        case .onTarget: "on target"
        case .over: "over"
        }
    }
}

/// The weekly "sets per muscle" view and the muscle freshness map (spec §7.12).
@MainActor
@Observable
final class MusclesModel {
    struct Row: Equatable, Identifiable {
        var muscle: Muscle
        /// Effective sets in the last seven days.
        var weeklySets: Double
        var status: WeeklyVolumeStatus
        /// 0 (fresh) to 1 (fatigued).
        var fatigue: Double
        var freshness: MuscleFreshnessState

        var id: Muscle { muscle }
    }

    /// Default weekly target of effective sets per muscle (spec §7.12). The user can change it.
    static let defaultTarget = 10...20
    static let targetBounds = 1...40
    private static let targetSettingKey = "train.weeklySetTarget"
    /// Workouts older than this no longer matter for freshness (more than five time constants).
    private static let freshnessWindowDays = 14.0

    private(set) var rows: [Row] = []
    private(set) var target = MusclesModel.defaultTarget
    private(set) var hasWorkouts = false
    private(set) var errorMessage: String?

    private let environment: TrainEnvironment

    init(environment: TrainEnvironment) {
        self.environment = environment
    }

    func reload() async {
        let store = environment.store
        let now = environment.now()
        do {
            target = try await store.setting(Self.targetSettingKey).flatMap(Self.parseTarget) ?? Self.defaultTarget
            let windowStart = now.addingTimeInterval(-Self.freshnessWindowDays * 86_400)
            let workouts = try await store.strengthWorkouts(from: windowStart, to: now)
            let stimulus = try await store.stimulus(from: windowStart, to: now)
            let endByWorkout = Dictionary(workouts.map { ($0.id, $0.end) }, uniquingKeysWith: { first, _ in first })
            let weekStart = now.addingTimeInterval(-7 * 86_400)

            var weekly: [Muscle: Double] = [:]
            var doses: [UUID: MuscleFreshness.Dose] = [:]
            for item in stimulus {
                guard let end = endByWorkout[item.workoutID] else { continue }
                if end >= weekStart { weekly[item.muscle, default: 0] += item.stimulus }
                doses[item.workoutID, default: MuscleFreshness.Dose(at: end, effectiveSets: [:])]
                    .effectiveSets[item.muscle, default: 0] += item.stimulus
            }
            let fatigue = MuscleFreshness.fatigue(
                doses: Array(doses.values), now: now, recoveryPercent: try await store.recoveryPercent(),
                config: environment.config
            )
            rows = Muscle.allCases.map { muscle in
                let sets = weekly[muscle] ?? 0
                let level = fatigue[muscle] ?? 0
                return Row(
                    muscle: muscle, weeklySets: sets, status: WeeklyVolumeStatus(sets: sets, target: target),
                    fatigue: level, freshness: MuscleFreshness.state(fatigue: level, config: environment.config)
                )
            }
            hasWorkouts = !workouts.isEmpty
            errorMessage = nil
        } catch {
            AppIdentity.logger("train").error("Loading muscles failed: \(String(describing: error))")
            errorMessage = "Your training data could not be loaded."
        }
    }

    /// Changes the weekly target band and remembers it.
    func setTarget(_ newTarget: ClosedRange<Int>) async {
        let low = min(max(newTarget.lowerBound, Self.targetBounds.lowerBound), Self.targetBounds.upperBound)
        let high = min(max(newTarget.upperBound, low), Self.targetBounds.upperBound)
        target = low...high
        rows = rows.map { row in
            var row = row
            row.status = WeeklyVolumeStatus(sets: row.weeklySets, target: target)
            return row
        }
        try? await environment.store.setSetting(Self.targetSettingKey, to: "\(low)-\(high)")
    }

    static func parseTarget(_ text: String) -> ClosedRange<Int>? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, parts[0] <= parts[1], targetBounds.contains(parts[0]), targetBounds.contains(parts[1]) else {
            return nil
        }
        return parts[0]...parts[1]
    }
}
