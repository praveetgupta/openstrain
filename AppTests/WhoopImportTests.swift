import CoreModels
import Foundation
import Testing
@testable import OpenStrain

@Suite struct WhoopImportTests {
    // swiftlint:disable line_length
    private static let cycles = """
    Cycle start time,Cycle end time,Cycle timezone,Recovery score %,Resting heart rate (bpm),Heart rate variability (ms),Skin temp (celsius),Blood oxygen %,Day Strain,Energy burned (cal),Max HR (bpm),Average HR (bpm),Sleep onset,Wake onset,Sleep performance %,Respiratory rate (rpm),Asleep duration (min),In bed duration (min)
    2026-12-01 23:10:00,2026-12-02 22:55:00,UTC+05:30,64,52,71,33.4,96.5,11.2,2210,162,71,2026-12-01 23:10:00,2026-12-02 06:40:00,88,14.3,415,450
    2026-12-02 22:55:00,2026-12-03 23:20:00,UTC+05:30,31,58,48,33.9,95.8,15.6,2540,171,78,2026-12-02 22:55:00,2026-12-03 05:50:00,71,15.0,372,415
    """
    // swiftlint:enable line_length

    @Test func whoopScoresAreStoredApartAndNeverBecomeOurScores() async throws {
        let services = AppServices.inMemory()
        let summary = try await services.importWhoopExport(files: [Data(Self.cycles.utf8)], now: Date(timeIntervalSince1970: 1_796_644_800))

        #expect(summary.files == 1)
        #expect(summary.days == 2)
        #expect(summary.records > 0)
        let imported = try await services.daily.importedScores(
            from: LocalDay(year: 2026, month: 12, day: 1),
            to: LocalDay(year: 2026, month: 12, day: 5),
            source: .whoopExport
        )
        #expect(imported.map(\.recovery) == [64, 31])
        #expect(imported.map(\.dayStrain) == [11.2, 15.6])
        #expect(imported.first?.sleepPerformance == 0.88)

        let sources = try await services.sources.all()
        #expect(sources.map(\.kind) == [.whoopExport])
        // Two nights are not enough for a baseline, so we show no Recovery of our own, and WHOOP's is not copied in.
        let ours = try await services.daily.summaries(from: LocalDay(year: 2026, month: 11, day: 1), to: LocalDay(year: 2026, month: 12, day: 31))
        #expect(ours.allSatisfy { $0.metrics.recovery == nil })
    }

    @Test func aFileThatIsNotAWhoopExportIsRejected() async throws {
        let services = AppServices.inMemory()
        await #expect(throws: (any Error).self) {
            try await services.importWhoopExport(files: [Data("name,value\nx,1\n".utf8)])
        }
        #expect(try await services.sources.all().isEmpty)
    }
}
