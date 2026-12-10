import Adapters
import CoreModels
import Foundation
import Scoring
import Storage
import SwiftUI
import SyncEngine

/// The app's shared services: one database and the repositories on top of it.
///
/// Views read it from the environment: `@Environment(\.appServices) private var services`.
/// The environment defaults to `AppServices.shared`; previews and tests inject
/// `AppServices.inMemory()`.
final class AppServices: Sendable {
    enum StorageMode: Equatable, Sendable {
        case onDisk
        /// Asked for with the `-openstrain-in-memory` launch argument (UI tests) or in previews.
        case inMemory
        /// The database file could not be opened. The app runs, but nothing is kept after it quits.
        case inMemoryAfterFailure(String)
    }

    /// Launch argument that gives the app a fresh, empty, in-memory database.
    static let inMemoryArgument = "-openstrain-in-memory"
    /// Launch argument that loads 120 days of sample data at start (Simulator, screenshots, UI tests).
    static let sampleDataArgument = "-openstrain-sample-data"

    let database: AppDatabase
    let storageMode: StorageMode
    let healthExporter: any StrengthWorkoutExporting
    /// Apple Health, when this build has the HealthKit entitlement and the device has Health data.
    let healthAdapter: (any DeviceAdapter)?
    private let healthKit: HealthKitAdapter?
    /// One engine for every Health sync, so two triggers at the same moment (foreground and a
    /// background delivery) cannot run side by side: the second returns without doing anything.
    private let healthEngine: SyncEngine?

    let sources: SourceRepository
    let samples: SampleRepository
    let sleep: SleepRepository
    let workouts: WorkoutRepository
    let daily: DailyRepository
    let profile: ProfileRepository
    let journal: JournalRepository
    /// The scored days of the last rescore, kept in memory for the detail screens.
    private let dayScoreCache = DayScoreCache()

    init(database: AppDatabase, storageMode: StorageMode, healthAdapter: HealthKitAdapter? = nil) {
        self.database = database
        self.storageMode = storageMode
        self.healthAdapter = healthAdapter
        healthKit = healthAdapter
        if let healthAdapter, let config = try? ScoringConfig.bundled() {
            healthEngine = SyncEngine(database, adapter: healthAdapter, config: config)
        } else {
            healthEngine = nil
        }
        healthExporter = healthAdapter ?? NoHealthExport()
        sources = SourceRepository(database)
        samples = SampleRepository(database)
        sleep = SleepRepository(database)
        workouts = WorkoutRepository(database)
        daily = DailyRepository(database)
        profile = ProfileRepository(database)
        journal = JournalRepository(database)
    }

    /// The instance the running app uses.
    static let shared = make(arguments: ProcessInfo.processInfo.arguments, databaseURL: defaultDatabaseURL)

    /// `Application Support/OpenStrain/openstrain.sqlite` in the app sandbox.
    static var defaultDatabaseURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("OpenStrain", isDirectory: true)
            .appendingPathComponent("openstrain.sqlite")
    }

    static func make(arguments: [String], databaseURL: URL?) -> AppServices {
        if arguments.contains(inMemoryArgument) {
            return inMemory()
        }
        do {
            guard let databaseURL else { throw CocoaError(.fileNoSuchFile) }
            return AppServices(database: try AppDatabase.onDisk(at: databaseURL), storageMode: .onDisk, healthAdapter: liveHealthAdapter())
        } catch {
            AppIdentity.logger("storage").error("database could not be opened: \(String(describing: error), privacy: .public)")
            return inMemory(mode: .inMemoryAfterFailure(String(describing: error)))
        }
    }

    /// The Apple Health adapter for this build. Nil when the build has no HealthKit entitlement
    /// (`OPENSTRAIN_HEALTHKIT = NO`), so nothing ever calls HealthKit without it.
    static func liveHealthAdapter() -> HealthKitAdapter? {
        #if HEALTHKIT_ENABLED
        HealthKitAdapter(store: LiveHealthStore(), backgroundDelivery: AppBuild.paidDevAccount, ownBundleIdentifier: Bundle.main.bundleIdentifier)
        #else
        nil
        #endif
    }

    /// A fresh empty database that lives only in memory.
    static func inMemory(mode: StorageMode = .inMemory) -> AppServices {
        do {
            return AppServices(database: try AppDatabase.inMemory(), storageMode: mode)
        } catch {
            // Creating the schema in memory can only fail if a migration is broken, which the
            // Storage tests catch. There is nothing to fall back to.
            fatalError("in-memory database could not be created: \(error)")
        }
    }

    /// Loads generated sample data. Loading it again adds nothing.
    @discardableResult
    func seedSampleData(days: Int = SampleDataAdapter.defaultDays, now: Date = Date(), timeZone: TimeZone = .current) async throws
        -> SampleDataSeeder.Summary {
        let data = SampleDataAdapter(days: days, endingAt: now, timeZone: timeZone).dataSet
        return try await SampleDataSeeder(database).seed(data, now: now)
    }

    // MARK: Apple Health

    /// Settings key set to "1" once the user has been through the Health permission sheet.
    static let healthConnectedKey = "healthkit_connected"

    enum HealthError: Error, Equatable {
        /// This build has no HealthKit entitlement, or the device has no Health data.
        case unavailable
    }

    /// True when Apple Health can be used at all on this build and device.
    func isHealthAvailable() async -> Bool {
        guard let healthAdapter else { return false }
        return await healthAdapter.isAvailable()
    }

    func isHealthConnected() async -> Bool {
        (try? await profile.setting(Self.healthConnectedKey)) == "1"
    }

    /// Shows Apple's permission sheet, then runs the first sync (a 90-day backfill).
    @discardableResult
    func connectAppleHealth(now: Date = Date(), progress: (@Sendable (SyncEngine.Progress) -> Void)? = nil) async throws -> SyncEngine.Report? {
        guard let healthAdapter, await healthAdapter.isAvailable() else { throw HealthError.unavailable }
        try await healthAdapter.requestAuthorization(for: healthAdapter.capabilities.supported)
        try await profile.setSetting(Self.healthConnectedKey, to: "1")
        let report = try await syncHealth(now: now, progress: progress)
        await startBackgroundHealthSync()
        return report
    }

    /// Pulls what is new from Apple Health and rescores. Does nothing until Health is connected.
    @discardableResult
    func syncHealth(now: Date = Date(), progress: (@Sendable (SyncEngine.Progress) -> Void)? = nil) async throws -> SyncEngine.Report? {
        guard let healthEngine, await isHealthConnected() else { return nil }
        let report = try await healthEngine.sync(now: now, progress: progress)
        await dayScoreCache.set(nil)
        if report != nil { NotificationCenter.default.post(name: Self.dataDidChange, object: nil) }
        return report
    }

    /// Paid builds only: asks Apple Health to wake the app when new data arrives and syncs then.
    /// Called at process start (the app may be launched in the background for a delivery) and
    /// after connecting. Does nothing in a free-team build or before Health is connected.
    @discardableResult
    func startBackgroundHealthSync() async -> Bool {
        guard let healthKit, await isHealthConnected() else { return false }
        do {
            return try await healthKit.startBackgroundDelivery { [weak self] in
                do {
                    try await self?.syncHealth()
                } catch {
                    AppIdentity.logger("sync").error("background sync failed: \(String(describing: error), privacy: .public)")
                }
            }
        } catch {
            AppIdentity.logger("sync").error("background delivery could not start: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// When the last sync finished. Nil before the first one.
    func lastSync() async -> Date? {
        guard let text = try? await profile.setting(SyncEngine.lastSyncSettingKey), let seconds = Double(text) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    // MARK: Profile and onboarding

    /// Settings key set to "1" once onboarding is finished or skipped.
    static let onboardingDoneKey = "onboarding_done"
    /// Launch argument that shows onboarding even with a temporary database (its own UI test).
    static let onboardingArgument = "-openstrain-onboarding"

    /// Stores the profile and recalculates the scores, which depend on it (age, sex, overrides).
    func saveProfile(_ newProfile: UserProfile, now: Date = Date()) async throws {
        try await profile.save(newProfile)
        try await rescore(now: now)
    }

    /// True on a first launch: onboarding was not finished and nothing is stored yet. UI tests
    /// run with a temporary database and skip it unless they ask for it.
    func needsOnboarding(arguments: [String] = ProcessInfo.processInfo.arguments) async -> Bool {
        if arguments.contains(Self.onboardingArgument) { return true }
        if arguments.contains(Self.inMemoryArgument) || arguments.contains(Self.sampleDataArgument) { return false }
        if (try? await profile.setting(Self.onboardingDoneKey)) == "1" { return false }
        let hasSources = ((try? await sources.all()) ?? []).isEmpty == false
        return !hasSources
    }

    func finishOnboarding() async {
        try? await profile.setSetting(Self.onboardingDoneKey, to: "1")
    }

    // MARK: The device the user wears

    /// The devices offered in onboarding and on the Data sources screen, by profile id.
    static let wearableChoices: [(profileID: String, name: String, note: String)] = [
        (
            "whoop_ble", "WHOOP (Bluetooth)",
            "Open Settings → Bluetooth strap to record live heart rate and beat intervals directly from your strap."
        ),
        (
            "whoop_hk", "WHOOP",
            "In the WHOOP app turn on the Apple Health integration with every data type. WHOOP shares sleep, heart rate during sleep "
                + "and activities, resting heart rate, breathing rate and blood oxygen, but not HRV or sleep stages, so you get Recovery (Lite)."
        ),
        ("apple_watch", "Apple Watch", "Apple Watch shares HRV and sleep stages with Apple Health, so you get full Recovery.")
    ]

    /// Profile id of the device the user says they wear. Nil means "choose automatically".
    func wornDevice() async -> String? {
        (try? await profile.setting(DailyScorer.wornDeviceSettingKey)).flatMap { $0 }
    }

    /// Stores the device the user wears and recalculates. Recovery then comes from that device and
    /// heart rate for strain from that device alone. An earlier manual choice of Recovery source
    /// is dropped, so the two settings cannot contradict each other.
    func setWornDevice(_ profileID: String?, now: Date = Date()) async throws {
        try await profile.setSetting(DailyScorer.wornDeviceSettingKey, to: profileID)
        if profileID != nil {
            try await profile.setSetting(DailyScorer.primarySourceSettingKey, to: nil)
        }
        try await rescore(now: now)
    }

    // MARK: Delete all data

    /// Posted whenever stored scores may have changed: after a rescore, a sync, an import or a
    /// delete. Screens that show scores reload when they receive it.
    static let dataDidChange = Notification.Name("OpenStrain.dataDidChange")

    /// Posted after `deleteAllData()`. Anything that holds identifiers or values read from the
    /// database (a cached source id, an open workout) must drop them and load again.
    static let dataDidReset = Notification.Name("OpenStrain.dataDidReset")

    /// Removes everything the app has stored: samples, sleep, workouts and sets, routines, scores,
    /// baselines, journal, profile, settings, sync positions and any export left in the temporary
    /// folder. The database file is rebuilt, so the rows are gone from disk. Data in Apple Health
    /// is not touched; it belongs to Health and to the apps that wrote it.
    func deleteAllData() async throws {
        try await database.eraseAll()
        await dayScoreCache.set(nil)
        DataExporter.removeOldExports()
        AppIdentity.logger("storage").notice("all data deleted")
        NotificationCenter.default.post(name: Self.dataDidReset, object: nil)
        NotificationCenter.default.post(name: Self.dataDidChange, object: nil)
    }

    // MARK: WHOOP export import

    struct WhoopImportSummary: Equatable, Sendable {
        var files = 0
        var records = 0
        var days = 0
        var skippedRows = 0
    }

    /// Imports CSV files from the user's own WHOOP export. Raw physiology is stored under the
    /// source "WHOOP (imported)"; WHOOP's own scores go to `imported_score` and are only ever
    /// plotted next to ours, labelled as imported.
    func importWhoopExport(files: [Data], now: Date = Date()) async throws -> WhoopImportSummary {
        var summary = WhoopImportSummary()
        var records: [NormalizedRecord] = []
        var scores: [ImportedDayScore] = []
        for file in files {
            let result = try WhoopCSVImporter.importFile(file)
            summary.files += 1
            summary.skippedRows += result.skippedRows
            records.append(contentsOf: result.records)
            scores.append(contentsOf: result.whoopDays.map {
                ImportedDayScore(
                    day: $0.day,
                    source: .whoopExport,
                    recovery: $0.recoveryPercent,
                    dayStrain: $0.dayStrain,
                    sleepPerformance: $0.sleepPerformancePercent.map { $0 / 100 }
                )
            })
        }
        summary.records = records.count
        summary.days = Set(scores.map(\.day)).count
        try await daily.save(scores)
        let engine = SyncEngine(database, adapter: SampleDataAdapter(days: 0, endingAt: now, timeZone: .gmt), config: try ScoringConfig.bundled())
        _ = try await engine.ingest(records, now: now)
        await dayScoreCache.set(nil)
        NotificationCenter.default.post(name: Self.dataDidChange, object: nil)
        return summary
    }

    /// Recomputes every day's scores from the stored samples and saves them.
    @discardableResult
    func rescore(now: Date = Date()) async throws -> DailyScorer.Summary {
        let result = try await DailyScorer(database, config: try ScoringConfig.bundled()).rescoreKeepingDays(now: now)
        await dayScoreCache.set(result.days)
        NotificationCenter.default.post(name: Self.dataDidChange, object: nil)
        return result.summary
    }

    /// Every scored day with its intermediate results, for the detail screens. Kept from the
    /// last rescore; computed from the stored samples (nothing is saved) when there is none yet
    /// or a sync has changed the data since.
    func dayScores(now: Date = Date()) async throws -> [DayScore] {
        if let cached = await dayScoreCache.days { return cached }
        let days = try await DailyScorer(database, config: try ScoringConfig.bundled()).scoreHistory(now: now).days
        await dayScoreCache.set(days)
        return days
    }

    /// The demo mode behind "Try with sample data" and the sample-data launch argument: the
    /// generated history, logged sets for its strength workouts (lane B), and the scores.
    @discardableResult
    func loadSampleData(days: Int = SampleDataAdapter.defaultDays, now: Date = Date(), timeZone: TimeZone = .current) async throws
        -> DailyScorer.Summary {
        let seeded = try await seedSampleData(days: days, now: now, timeZone: timeZone)
        try await TrainSampleSets.seed(database: database)
        AppIdentity.logger("storage").info("sample data loaded: \(seeded.samplesWritten, privacy: .public) new samples")
        return try await rescore(now: now)
    }

    /// True when the database holds sample data rather than the user's own.
    func hasSampleData() async -> Bool {
        (try? await profile.setting(SampleDataSeeder.settingKey)) == "1"
    }

    /// Work to do once at launch: load sample data when the launch argument asks for it.
    func runLaunchTasks(arguments: [String] = ProcessInfo.processInfo.arguments) async {
        DataExporter.removeOldExports()
        // Lane B: start listening for workouts from the watch companion, whichever tab is open.
        await TrainLaunch.start(services: self)
        guard arguments.contains(Self.sampleDataArgument) else {
            await syncOnForeground()
            return
        }
        do {
            let scored = try await loadSampleData()
            AppIdentity.logger("scoring").info("scored \(scored.daysScored, privacy: .public) days in \(scored.seconds, privacy: .public) s")
        } catch {
            AppIdentity.logger("storage").error("sample data failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Sync when the app comes to the front, at most once every five minutes.
    func syncOnForeground(now: Date = Date()) async {
        if let last = await lastSync(), now.timeIntervalSince(last) < 300 { return }
        do {
            try await syncHealth(now: now)
        } catch {
            AppIdentity.logger("sync").error("foreground sync failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// The source that owns everything logged by hand in this app (workouts, manual sleep).
    func manualSourceID(now: Date = Date()) async throws -> UUID {
        try await sources.resolve(origin: RecordOrigin(kind: .manual), profileID: nil, priority: 0, now: now).id
    }
}

private struct AppServicesKey: EnvironmentKey {
    static var defaultValue: AppServices { .shared }
}

extension EnvironmentValues {
    var appServices: AppServices {
        get { self[AppServicesKey.self] }
        set { self[AppServicesKey.self] = newValue }
    }
}

/// Holds the scored days of the last rescore.
private actor DayScoreCache {
    private(set) var days: [DayScore]?

    func set(_ days: [DayScore]?) {
        self.days = days
    }
}
