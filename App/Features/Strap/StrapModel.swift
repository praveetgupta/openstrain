import CoreModels
import Foundation
import Observation
import WhoopBLE
import WhoopProtocol

@Observable
@MainActor
final class StrapModel {
    let manager: WhoopBLEManager
    let health = StrapHealthExport()
    var pulses: HapticPulses = .single
    var alarmTime = Date.now
    private(set) var importMessage: String?
    private(set) var isImporting = false
    private(set) var scoreMessage: String?
    let services: AppServices

    @ObservationIgnored private var scoreTask: Task<Void, Never>?
    @ObservationIgnored private var lastScoreCheck = Date.distantPast
    @ObservationIgnored private var sessionWroteHistory = false

    init(services: AppServices) {
        self.services = services
        manager = WhoopBLEManager(samples: services.samples, sources: services.sources)
        manager.didStore = { [weak self] samples, family, isCaughtUp in
            self?.didStore(samples, family: family, isCaughtUp: isCaughtUp)
        }
        manager.restoreIfNeeded()
    }

    func refreshScores() async {
        guard scoreTask == nil else { return }
        // A terminated app may return with samples that were received on a previous launch.
        if !manager.hasStoredSamples {
            guard let sources = try? await services.sources.all(),
                  sources.contains(where: { $0.kind == .bluetoothHeartRate }), scoreTask == nil else { return }
        }
        scheduleScore()
        await scoreTask?.value
    }

    private func didStore(_ samples: [HeartRateSample], family: WhoopDeviceFamily, isCaughtUp: Bool) {
        health.enqueue(samples, family: family)
        let now = Date()
        let dayHour = Calendar.current.component(.hour, from: now)
        if samples.contains(where: { now.timeIntervalSince($0.timestamp) > 120 }) { sessionWroteHistory = true }
        let morningCheck = (4..<13).contains(dayHour) && now.timeIntervalSince(lastScoreCheck) >= 1_800
        if isCaughtUp, scoreTask == nil, sessionWroteHistory || morningCheck {
            sessionWroteHistory = false
            scheduleScore()
        }
    }

    private func scheduleScore() {
        lastScoreCheck = Date()
        scoreTask = Task { [weak self] in
            guard let self else { return }
            defer { scoreTask = nil }
            do {
                _ = try await services.rescore()
                scoreMessage = nil
            } catch {
                scoreMessage = "Could not update your daily scores."
            }
        }
    }

    func reset() {
        manager.stopAndForgetData()
        health.disable()
        scoreTask?.cancel()
    }

    func setAlarm(enabled: Bool, now: Date = Date(), calendar: Calendar = .current) {
        guard enabled else {
            manager.setAlarm(nil)
            return
        }
        let components = calendar.dateComponents([.hour, .minute], from: alarmTime)
        if let next = calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime) {
            manager.setAlarm(next)
        }
    }

    func importExport(_ result: Result<[URL], any Error>) async {
        guard !isImporting else { return }
        isImporting = true
        defer { isImporting = false }
        do {
            let urls = try result.get()
            let files = try await Task.detached(priority: .userInitiated) { try WhoopExportFiles.read(urls) }.value
            let summary = try await services.importWhoopExport(files: files)
            importMessage = "Imported \(summary.records) records and scores for \(summary.days) days from \(summary.files) files."
        } catch let error as WhoopExportFiles.ReadError {
            importMessage = error.errorDescription
        } catch {
            importMessage = "Could not read the WHOOP export."
        }
    }
}
