import CoreModels
import Foundation
import Scoring
import Testing
@testable import OpenStrain

@Suite struct TodaySnapshotTests {
    private let now = Date(timeIntervalSince1970: 1_796_644_800)

    private func sampleServices(days: Int) async throws -> AppServices {
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: days, now: now, timeZone: TimeZone(identifier: "Asia/Kolkata") ?? .gmt)
        try await services.rescore(now: now)
        return services
    }

    @Test func emptyDatabaseHasNoSnapshot() async throws {
        let snapshot = try await TodaySnapshot.load(from: AppServices.inMemory(), config: try ScoringConfig.bundled())
        #expect(snapshot == nil)
    }

    @Test func snapshotOfTheNewestDayComesFromTheStoredMetrics() async throws {
        let services = try await sampleServices(days: 60)
        let config = try ScoringConfig.bundled()
        let snapshot = try #require(try await TodaySnapshot.load(from: services, config: config))
        let stored = try #require(try await services.daily.latestSummary())

        #expect(snapshot.day == stored.cycle.wakeDay)
        #expect(snapshot.recovery == stored.metrics.recovery)
        #expect(snapshot.strain == stored.metrics.dayStrain)
        #expect(snapshot.sleepPerformance == stored.metrics.sleepPerformance)
        #expect(snapshot.band == stored.metrics.recovery.map { Recovery.band(for: $0, config: config) })
        #expect(snapshot.mode == .full)
        #expect(!snapshot.isCalibrating)
        #expect(snapshot.isSampleData)
        #expect(snapshot.strainTarget != nil)
        #expect(snapshot.chips.map(\.id) == ["hrv", "rhr", "resp", "temp", "spo2"])
        #expect(snapshot.chips.allSatisfy { $0.trend != .unknown })
        #expect(snapshot.coachLine.contains("Recovery \(snapshot.recovery ?? -1)%"))
    }

    @Test func aShortHistoryIsMarkedAsCalibrating() async throws {
        let services = try await sampleServices(days: 8)
        let snapshot = try #require(try await TodaySnapshot.load(from: services, config: try ScoringConfig.bundled()))
        #expect(snapshot.isCalibrating)
        #expect(snapshot.recovery != nil)
        #expect(snapshot.coachLine.hasSuffix("Still calibrating to you."))
    }

    @Test func beforeFourNightsThereIsNoRecoveryAndTheCoachSaysHowLong() async throws {
        let services = try await sampleServices(days: 3)
        let snapshot = try #require(try await TodaySnapshot.load(from: services, config: try ScoringConfig.bundled()))
        #expect(snapshot.recovery == nil)
        #expect(snapshot.band == nil)
        #expect(snapshot.strainTarget == nil)
        #expect(snapshot.strain != nil)
        #expect(snapshot.coachLine == "Recovery appears after 2 more nights of data.")
    }

    @Test func modelLoadsEmptyThenSampleData() async throws {
        let model = await TodayModel(services: AppServices.inMemory())
        await model.load()
        #expect(await model.state == .empty)
        await model.loadSampleData()
        guard case .loaded(let snapshot) = await model.state else {
            Issue.record("expected a loaded snapshot")
            return
        }
        #expect(snapshot.isSampleData)
        #expect(snapshot.recovery != nil)
    }

    @Test func dayDetailCarriesTheIntermediateResults() async throws {
        let services = try await sampleServices(days: 40)
        let latest = try #require(try await services.daily.latestSummary())
        let detail = try #require(try await DayDetail.load(day: latest.cycle.wakeDay, services: services))
        #expect(detail.score.metrics.recovery == latest.metrics.recovery)
        #expect(detail.score.recovery?.contributions.isEmpty == false)
        // Today reads the target from the stored rows; Strain Detail from the scoring pass.
        let snapshot = try #require(try await TodaySnapshot.load(from: services, config: try ScoringConfig.bundled()))
        #expect(snapshot.strainTarget == detail.score.strainTarget)
        #expect(detail.history.count == 30)
        #expect(detail.history.last?.cycle.wakeDay == latest.cycle.wakeDay)
        #expect(!detail.heartRate.isEmpty && detail.heartRate.count <= 480)
        #expect(try await DayDetail.load(day: LocalDay(year: 2000, month: 1, day: 1), services: services) == nil)
    }
}

@Suite struct CoachLineTests {
    private func line(_ recovery: Int?, _ band: RecoveryBand?, calibrating: Bool = false) -> String {
        CoachLine.make(
            recovery: recovery,
            band: band,
            target: band.map { $0 == .green ? 14...18 : ($0 == .yellow ? 10...14 : 0...10) },
            sleepSeconds: 5 * 3600 + 600,
            bedtime: "22:40",
            nightsUntilScores: 1,
            isCalibrating: calibrating
        )
    }

    @Test func eachBandGetsItsOwnSuggestion() {
        #expect(line(78, .green) == "Recovery 78%: you are well recovered. Strain 14–18 fits today.")
        #expect(line(52, .yellow) == "Recovery 52%: a steady day. Aim for strain 10–14.")
        #expect(line(28, .red) == "Recovery 28% after 5 h 10 min of sleep: your body may be under extra strain. "
            + "Keep strain under 10 and consider being in bed by 22:40.")
        #expect(line(nil, nil) == "Recovery appears after 1 more night of data.")
        #expect(line(52, .yellow, calibrating: true).hasSuffix(" Still calibrating to you."))
    }

    @Test func wordingStaysWithinWellnessLanguage() {
        let banned = ["diagnos", "disease", "illness", "sick", "afib", "hypertension", "infection", "medical"]
        for text in [line(78, .green), line(52, .yellow), line(28, .red), line(nil, nil), Copy.recoveryLite] {
            #expect(banned.allSatisfy { !text.lowercased().contains($0) }, "\(text)")
        }
    }
}

@Suite struct FormatTests {
    @Test func durationsPercentagesAndRanges() {
        #expect(Format.duration(7 * 3600 + 24 * 60) == "7 h 24 min")
        #expect(Format.duration(45 * 60) == "45 min")
        #expect(Format.duration(-5) == "0 min")
        #expect(Format.percent(0.874) == "87%")
        #expect(Format.strain(10.26) == "10.3")
        #expect(Format.range(14...18) == "14–18")
    }

    @Test func chipsCompareTodayWithTheMedianOfEarlierDays() {
        func metrics(hrv: Double, rhr: Double) -> DailyMetrics {
            var value = DailyMetrics(cycleID: UUID(), computedAt: Date(timeIntervalSince1970: 0), algoVersion: "1.0.0")
            value.hrvMs = hrv
            value.restingHeartRate = rhr
            return value
        }
        let history = (0..<10).map { _ in metrics(hrv: 50, rhr: 54) }
        let chips = TodaySnapshot.chips(for: metrics(hrv: 60, rhr: 51), history: history)
        #expect(chips.map(\.trend) == [.above, .below])
        #expect(chips.map(\.valueText) == ["60 ms", "51 bpm"])
        #expect(TodaySnapshot.chips(for: metrics(hrv: 51, rhr: 54.5), history: history).map(\.trend) == [.near, .near])
        #expect(TodaySnapshot.chips(for: metrics(hrv: 60, rhr: 51), history: []).map(\.trend) == [.unknown, .unknown])
    }
}

@Suite(.serialized) struct DataChangeNotificationTests {
    /// Counts `dataDidChange` posts while `work` runs.
    private func changes(during work: () async throws -> Void) async rethrows -> Int {
        let counter = Counter()
        let token = NotificationCenter.default.addObserver(forName: AppServices.dataDidChange, object: nil, queue: nil) { _ in counter.add() }
        defer { NotificationCenter.default.removeObserver(token) }
        try await work()
        return counter.value
    }

    @Test func rescoringImportingAndDeletingAnnounceThatScoresChanged() async throws {
        let now = Date(timeIntervalSince1970: 1_796_644_800)
        let services = AppServices.inMemory()
        try await services.seedSampleData(days: 6, now: now, timeZone: .gmt)
        #expect(try await changes { try await services.rescore(now: now) } >= 1)
        #expect(try await changes { try await services.deleteAllData() } >= 1)
        #expect(try await changes { _ = try await services.daily.latestSummary() } == 0)
    }

    @Test func todayShowsDataThatArrivesAfterItFirstLoaded() async throws {
        // The launch order in the app: Today loads (empty), then data is seeded and scored.
        let now = Date(timeIntervalSince1970: 1_796_644_800)
        let services = AppServices.inMemory()
        let model = await TodayModel(services: services)
        await model.load()
        #expect(await model.state == .empty)
        try await services.seedSampleData(days: 6, now: now, timeZone: .gmt)
        try await services.rescore(now: now)
        await model.load()
        guard case .loaded = await model.state else {
            Issue.record("Today is still empty after data arrived")
            return
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }

    func add() {
        lock.withLock { count += 1 }
    }
}

@Suite struct ManualOnlyTodayTests {
    @Test func todayShowsStrainForSomeoneWhoOnlyLogsWorkouts() async throws {
        let now = Date(timeIntervalSince1970: 1_796_644_800)
        let services = AppServices.inMemory()
        let source = try await services.manualSourceID(now: now)
        let start = now.addingTimeInterval(-7200)
        let workout = Workout(start: start, end: start.addingTimeInterval(3000), timeZoneID: "UTC", type: .strength, muscularLoad: 1)
        try await services.workouts.save(workout, sourceID: source)
        try await services.rescore(now: now)

        let snapshot = try #require(try await TodaySnapshot.load(from: services, config: try ScoringConfig.bundled()))
        #expect(snapshot.day == LocalDay(date: now, timeZone: .gmt))
        #expect((snapshot.strain ?? 0) > 5)
        #expect(snapshot.recovery == nil)
        #expect(snapshot.sleepPerformance == nil)
        #expect(snapshot.chips.isEmpty)
        #expect(snapshot.workouts.map(\.id) == [workout.id])
        #expect(snapshot.workouts.first?.strain == snapshot.strain)
        #expect(snapshot.coachLine.hasPrefix("Recovery appears after"))
        // There is no night to open: the detail screens say so instead of failing.
        #expect(try await DayDetail.load(day: snapshot.day, services: services) == nil)
    }

    @Test func sampleDataComesWithLoggedSetsForItsStrengthWorkouts() async throws {
        let now = Date(timeIntervalSince1970: 1_796_644_800)
        let services = AppServices.inMemory()
        try await services.loadSampleData(days: 30, now: now, timeZone: .gmt)
        #expect(try await services.database.rowCount(in: "workout_set") > 20)
        let strength = try await services.workouts.workouts(startingFrom: .distantPast, to: now).map(\.value).filter { $0.type == .strength }
        #expect(!strength.isEmpty)
        #expect(strength.allSatisfy { $0.muscularLoad != nil && ($0.strain ?? 0) > 0 })
    }
}
