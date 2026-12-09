import SwiftUI
import SyncEngine

/// Settings → Apple Health: connect, sync now, and what the last sync did.
struct HealthConnectionSection: View {
    @Environment(\.appServices) private var services

    @State private var isAvailable = false
    @State private var isConnected = false
    @State private var lastSync: Date?
    @State private var isWorking = false
    @State private var progressText: String?
    @State private var message: String?

    var body: some View {
        Section {
            if !isAvailable {
                Label("Apple Health is not available in this build or on this device.", systemImage: "heart.slash")
                    .foregroundStyle(.secondary)
            } else if isConnected {
                LabeledContent("Status", value: "Connected")
                LabeledContent("Last sync") {
                    if let lastSync {
                        Text(lastSync, format: .relative(presentation: .named))
                    } else {
                        Text("Never")
                    }
                }
                Button("Sync now") { run { try await services.syncHealth(progress: report) } }
                    .disabled(isWorking)
                    .accessibilityIdentifier("settings.syncNow")
            } else {
                Button("Connect Apple Health") { run { try await services.connectAppleHealth(progress: report) } }
                    .disabled(isWorking)
                    .accessibilityIdentifier("settings.connectHealth")
            }
            if isWorking {
                ProgressView(progressText ?? "Working…")
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Apple Health")
        } footer: {
            Text(
                "OpenStrain reads heart rate, HRV, sleep, workouts and related data that your Apple Watch, WHOOP or other apps "
                    + "save to Apple Health. In Apple's sheet choose \"All Recorded Data\" so the first sync can read 90 days. "
                    + "Everything stays on this iPhone."
            )
        }
        .task { await reload() }
    }

    private func reload() async {
        isAvailable = await services.isHealthAvailable()
        isConnected = await services.isHealthConnected()
        lastSync = await services.lastSync()
    }

    private var report: @Sendable (SyncEngine.Progress) -> Void {
        { progress in
            Task { @MainActor in
                progressText = "Reading \(progress.completed + 1) of \(progress.total)…"
            }
        }
    }

    private func run(_ operation: @escaping () async throws -> SyncEngine.Report?) {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        Task {
            do {
                if let result = try await operation() {
                    message = Self.summary(of: result)
                }
            } catch {
                message = "Could not sync: \(HealthKitProbeModel.describe(error))"
            }
            isWorking = false
            progressText = nil
            await reload()
        }
    }

    /// "1,240 new samples, 3 nights, 2 workouts. 90 days scored."
    static func summary(of report: SyncEngine.Report) -> String {
        var parts = ["\(report.samplesWritten) new samples"]
        if report.sleepSessions > 0 { parts.append("\(report.sleepSessions) sleep sessions") }
        if report.workouts > 0 { parts.append("\(report.workouts) workouts") }
        var text = parts.joined(separator: ", ") + ". \(report.daysScored) days scored."
        if !report.failures.isEmpty {
            let names = report.failures.keys.map(\.rawValue).sorted().joined(separator: ", ")
            text += " Could not read: \(names). It will be tried again next time."
        }
        return text
    }
}
