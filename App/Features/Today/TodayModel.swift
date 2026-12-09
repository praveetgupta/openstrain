import CoreModels
import Foundation
import Observation
import Scoring

@MainActor
@Observable
final class TodayModel {
    enum State: Equatable {
        case loading
        /// Nothing is scored yet: no data source connected and no sample data.
        case empty
        case loaded(TodaySnapshot)
        case failed(String)
    }

    private(set) var state: State = .loading
    private(set) var isWorking = false

    private let services: AppServices

    init(services: AppServices) {
        self.services = services
    }

    /// Reads the cached scores. Fast: one row plus the recent history.
    func load() async {
        do {
            let config = try ScoringConfig.bundled()
            state = try await TodaySnapshot.load(from: services, config: config).map(State.loaded) ?? .empty
        } catch {
            state = .failed(String(describing: error))
        }
    }

    /// Pull to refresh: pull what is new from Apple Health when connected (that rescores), else
    /// recompute the scores from what is stored. Then reload.
    func refresh() async {
        await work {
            if try await self.services.syncHealth() == nil {
                try await self.services.rescore()
            }
        }
    }

    /// "Connect Apple Health" on the empty state: permission sheet, then the first sync.
    func connectAppleHealth() async {
        await work { try await self.services.connectAppleHealth() }
    }

    /// False when this build or device cannot use Apple Health, so the button is not offered.
    func canConnectAppleHealth() async -> Bool {
        await services.isHealthAvailable()
    }

    /// "Try with sample data" on the empty state.
    func loadSampleData() async {
        await work { try await self.services.loadSampleData() }
    }

    private func work(_ operation: @escaping () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await operation()
            await load()
        } catch {
            state = .failed(String(describing: error))
        }
    }
}
