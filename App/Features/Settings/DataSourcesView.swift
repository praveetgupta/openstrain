import Adapters
import CoreModels
import SwiftUI
import SyncEngine
import UniformTypeIdentifiers

/// Settings → Data sources: what was detected, which source drives Recovery, the order used
/// where sources overlap, profiles for unrecognised sources, and the WHOOP export import.
struct DataSourcesView: View {
    @Environment(\.appServices) private var services
    @Environment(ProAccess.self) private var pro

    @State private var sources: [DataSource] = []
    @State private var primaryID: UUID?
    @State private var wornDevice: String?
    @State private var isImporting = false
    @State private var message: String?

    private let registry = DeviceProfileRegistry()

    var body: some View {
        List {
            Section {
                if sources.isEmpty {
                    Text("No sources yet. Connect Apple Health or load sample data.").foregroundStyle(.secondary)
                }
                ForEach(sources) { source in
                    row(source)
                }
                .onMove(perform: reorder)
            } header: {
                Text("Detected sources")
            } footer: {
                Text("Drag to reorder. Where two sources record the same time, the one higher in the list is used.")
            }

            Section {
                Picker("I wear", selection: $wornDevice) {
                    Text("Choose automatically").tag(String?.none)
                    ForEach(AppServices.wearableChoices, id: \.profileID) { choice in
                        Text(choice.name).tag(Optional(choice.profileID))
                    }
                }
                .accessibilityIdentifier("sources.wornDevice")
                .onChange(of: wornDevice) { _, chosen in
                    Task { await setWornDevice(chosen) }
                }
            } header: {
                Text("Your device")
            } footer: {
                Text(AppServices.wearableChoices.first { $0.profileID == wornDevice }?.note
                    ?? "Recovery comes from the first source in the list that records sleep, and other sources fill in where it has no heart rate.")
            }
            if !sources.isEmpty, !pro.isUnlocked(.multipleDevices) {
                Section {
                    ProLockedCard(feature: .multipleDevices)
                } footer: {
                    Text("Without Pro, Recovery comes from the first source in the list that records sleep.")
                }
            }
            if !sources.isEmpty, pro.isUnlocked(.multipleDevices) {
                Section {
                    Picker("Recovery source", selection: $primaryID) {
                        Text("Automatic").tag(UUID?.none)
                        ForEach(sources.filter(canDriveRecovery)) { source in
                            Text(Self.name(of: source)).tag(Optional(source.id))
                        }
                    }
                    .onChange(of: primaryID) { _, chosen in
                        Task { await setPrimary(chosen) }
                    }
                } footer: {
                    Text("Recovery and its baselines come from one source. Switching restarts calibration for the new source.")
                }
            }

            Section {
                Button("Import WHOOP export (CSV)") { isImporting = true }
                    .accessibilityIdentifier("sources.importWhoop")
                    .proGated(.whoopImport)
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text(
                    "In the WHOOP app request your data export, unzip it in Files, then pick the CSV files here. "
                        + "Your WHOOP history seeds your baselines; WHOOP's own scores are shown only on trend charts as \"WHOOP (imported)\"."
                )
            }
        }
        .navigationTitle("Data sources")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.commaSeparatedText, .plainText], allowsMultipleSelection: true) { result in
            Task { await importFiles(result) }
        }
        .task { await reload() }
    }

    /// Reordering is part of Pro; without it the rows cannot be dragged.
    private var reorder: ((IndexSet, Int) -> Void)? {
        pro.isUnlocked(.multipleDevices) ? { offsets, destination in move(from: offsets, to: destination) } : nil
    }

    private func row(_ source: DataSource) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Self.name(of: source))
            if let profile = source.profileID.flatMap(registry.profile(id:)) {
                Text(profile.recoveryMode == .lite && profile.canBePrimaryRecoverySource ? "\(profile.displayName) · Recovery (Lite)" : profile.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Menu("Unrecognised: choose what this is") {
                    ForEach(registry.enabledProfiles.filter { $0.id != "sample" }) { profile in
                        Button(profile.displayName) {
                            Task { await assign(profile.id, to: source) }
                        }
                    }
                }
                .font(.caption)
            }
        }
    }

    /// The name shown for a source. A device name can contain the owner's name; it stays on screen
    /// and is never logged.
    static func name(of source: DataSource) -> String {
        source.origin.sourceName ?? source.origin.deviceName ?? source.kind.rawValue
    }

    private func canDriveRecovery(_ source: DataSource) -> Bool {
        source.profileID.flatMap(registry.profile(id:))?.canBePrimaryRecoverySource ?? true
    }

    private func reload() async {
        sources = (try? await services.sources.all()) ?? []
        let stored = try? await services.profile.setting(DailyScorer.primarySourceSettingKey)
        primaryID = stored.flatMap { $0 }.flatMap(UUID.init(uuidString:))
        wornDevice = await services.wornDevice()
    }

    private func move(from offsets: IndexSet, to destination: Int) {
        sources.move(fromOffsets: offsets, toOffset: destination)
        let ordered = sources
        Task {
            for (index, source) in ordered.enumerated() {
                try? await services.sources.setPriority(index, for: source.id)
            }
            _ = try? await services.rescore()
            await reload()
        }
    }

    private func setPrimary(_ id: UUID?) async {
        let current = (try? await services.profile.setting(DailyScorer.primarySourceSettingKey)).flatMap { $0 }
        guard current != id?.uuidString else { return }
        try? await services.profile.setSetting(DailyScorer.primarySourceSettingKey, to: id?.uuidString)
        _ = try? await services.rescore()
    }

    private func setWornDevice(_ profileID: String?) async {
        guard await services.wornDevice() != profileID else { return }
        try? await services.setWornDevice(profileID)
        await reload()
    }

    private func assign(_ profileID: String, to source: DataSource) async {
        try? await services.sources.setProfile(profileID, for: source.id)
        _ = try? await services.rescore()
        await reload()
    }

    private func importFiles(_ result: Result<[URL], any Error>) async {
        do {
            let urls = try result.get()
            var files: [Data] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                files.append(try Data(contentsOf: url))
            }
            let summary = try await services.importWhoopExport(files: files)
            let fileCount = "\(summary.files) file\(summary.files == 1 ? "" : "s")"
            message = "Imported \(summary.records) records and WHOOP scores for \(summary.days) days from \(fileCount)."
                + (summary.skippedRows > 0 ? " \(summary.skippedRows) rows had no usable time and were skipped." : "")
        } catch {
            message = "Could not import: \(HealthKitProbeModel.describe(error))"
        }
        await reload()
    }
}
