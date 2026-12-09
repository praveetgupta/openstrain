import CoreModels
import Foundation
import Observation
import Storage

/// Averages of one week of daily scores.
struct WeekAverages: Equatable, Sendable {
    var daysWithScores = 0
    var recovery: Double?
    var dayStrain: Double?
    /// 0…1.
    var sleepPerformance: Double?
    var sleepHours: Double?

    init(_ metrics: [DailyMetrics]) {
        daysWithScores = metrics.count
        recovery = Self.mean(metrics.compactMap { $0.recovery.map(Double.init) })
        dayStrain = Self.mean(metrics.compactMap(\.dayStrain))
        sleepPerformance = Self.mean(metrics.compactMap(\.sleepPerformance))
        sleepHours = Self.mean(metrics.compactMap { $0.sleepActualSeconds.map { $0 / 3600 } })
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

/// The weekly report: this week's averages against last week's, training per muscle and records.
@MainActor
@Observable
final class WeeklyReportModel {
    struct MuscleVolume: Equatable, Identifiable {
        var muscle: Muscle
        var effectiveSets: Double

        var id: Muscle { muscle }
    }

    private(set) var weekStart: LocalDay?
    private(set) var weekEnd: LocalDay?
    private(set) var thisWeek = WeekAverages([])
    private(set) var lastWeek = WeekAverages([])
    private(set) var workoutCount = 0
    private(set) var trainingSeconds: TimeInterval = 0
    private(set) var muscles: [MuscleVolume] = []
    private(set) var records: [PersonalRecord] = []
    private(set) var errorMessage: String?

    private let daily: DailyRepository
    private let workouts: WorkoutRepository
    private let now: @Sendable () -> Date
    private let timeZone: TimeZone

    init(database: AppDatabase, now: @escaping @Sendable () -> Date = { Date() }, timeZone: TimeZone = .current) {
        daily = DailyRepository(database)
        workouts = WorkoutRepository(database)
        self.now = now
        self.timeZone = timeZone
    }

    /// The report covers the last seven days, today included, against the seven before.
    func reload() async {
        let today = LocalDay(date: now(), timeZone: timeZone)
        let start = today.adding(days: -6)
        do {
            thisWeek = WeekAverages(try await daily.summaries(from: start, to: today).map(\.metrics))
            lastWeek = WeekAverages(try await daily.summaries(from: start.adding(days: -7), to: start.adding(days: -1)).map(\.metrics))

            let from = start.start(in: timeZone) ?? now().addingTimeInterval(-7 * 86_400)
            let strength = try await workouts.workouts(startingFrom: from, to: now()).map(\.value).filter(\.type.isStrength)
            workoutCount = strength.count
            trainingSeconds = strength.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
            var perMuscle: [Muscle: Double] = [:]
            for item in try await workouts.stimulus(forWorkoutsStartingFrom: from, to: now()) {
                perMuscle[item.muscle, default: 0] += item.stimulus
            }
            muscles = Muscle.allCases
                .compactMap { muscle in perMuscle[muscle].map { MuscleVolume(muscle: muscle, effectiveSets: $0) } }
                .sorted { $0.effectiveSets > $1.effectiveSets }
            records = try await workouts.recentPersonalRecords(limit: 50).filter { $0.achievedAt >= from }
            weekStart = start
            weekEnd = today
            errorMessage = nil
        } catch {
            AppIdentity.logger("reports").error("Loading the weekly report failed: \(String(describing: error))")
            errorMessage = "The weekly report could not be loaded."
        }
    }

    /// "+4" or "−3" against last week, or nil when either week has no value.
    static func change(_ current: Double?, _ previous: Double?, digits: Int = 0) -> String? {
        guard let current, let previous else { return nil }
        let scale = pow(10, Double(digits))
        let difference = ((current - previous) * scale).rounded() / scale
        if difference == 0 { return "no change" }
        let text = digits == 0 ? String(Int(abs(difference))) : String(abs(difference))
        return (difference > 0 ? "+" : "−") + text
    }
}
