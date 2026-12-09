import Adapters
import CoreModels
import ExerciseLibrary
import Foundation
import Scoring
import Storage

/// What the Train screens need: the store, the exercise library, the scoring constants, the
/// Apple Health exporter and a clock.
struct TrainEnvironment: Sendable {
    var store: any TrainStore
    var library: ExerciseLibrary
    /// Every scoring constant; the Train screens use its `strength` block and the Strain scale.
    var scoring: ScoringConfig
    var healthExporter: any StrengthWorkoutExporting = NoHealthExport()
    /// Runs after a workout is saved or deleted. The app re-scores the day here, so Day Strain
    /// includes (or drops) the session's muscular load.
    var workoutsChanged: @Sendable () async -> Void = {}
    var now: @Sendable () -> Date = { Date() }

    var config: StrengthConfig { scoring.strength }

    /// The bundled exercise library and scoring constants, read once. `nil` if either cannot
    /// be read; the Train tab then says so.
    private static let bundled: (library: ExerciseLibrary, scoring: ScoringConfig)? = {
        do {
            return (try ExerciseLibrary.bundled(), try ScoringConfig.bundled())
        } catch {
            AppIdentity.logger("train").error("Train resources failed to load: \(String(describing: error))")
            return nil
        }
    }()

    /// The environment of the running app, on the app-wide database.
    static func live(_ services: AppServices) -> TrainEnvironment? {
        bundled.map {
            TrainEnvironment(
                store: LiveTrainStore(database: services.database), library: $0.library, scoring: $0.scoring,
                healthExporter: services.healthExporter,
                workoutsChanged: {
                    do {
                        _ = try await services.rescore()
                    } catch {
                        AppIdentity.logger("train").error("Re-scoring after a workout failed: \(String(describing: error))")
                    }
                }
            )
        }
    }

    /// An environment on an empty in-memory database, for tests and previews.
    static func inMemory(now: @escaping @Sendable () -> Date = { Date() }) throws -> TrainEnvironment {
        TrainEnvironment(
            store: LiveTrainStore(database: try AppDatabase.inMemory()),
            library: try ExerciseLibrary.bundled(),
            scoring: try ScoringConfig.bundled(),
            now: now
        )
    }
}
