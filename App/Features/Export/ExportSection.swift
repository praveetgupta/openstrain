import SwiftUI

/// Settings → Your data: export everything to the share sheet, or delete everything.
struct ExportSection: View {
    @Environment(\.appServices) private var services
    @State private var isWorking = false
    @State private var summary: DataExporter.Summary?
    @State private var problem: String?
    @State private var confirmsDelete = false
    @State private var didDelete = false
    /// Called after a delete, so the screen around this section can reload what it shows.
    private let onDataChanged: () -> Void

    init(onDataChanged: @escaping () -> Void = {}) {
        self.onDataChanged = onDataChanged
    }

    var body: some View {
        Section {
            Button("Export data") { export() }
                .disabled(isWorking)
                .accessibilityIdentifier("settings.export")
                .proGated(.dataExport)
            if isWorking {
                ProgressView("Writing your data…")
            }
            if let summary {
                Text("\(summary.days) days and \(summary.sampleRows) samples in \(summary.files.count) files.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.exportSummary")
                ShareLink("Share or save the export", item: summary.archive ?? summary.folder)
                    .accessibilityIdentifier("settings.exportShare")
            }
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.secondary)
            }
            Button("Delete all data", role: .destructive) { confirmsDelete = true }
                .disabled(isWorking)
                .accessibilityIdentifier("settings.deleteAll")
                .confirmationDialog(
                    "Delete everything OpenStrain has stored on this iPhone?",
                    isPresented: $confirmsDelete,
                    titleVisibility: .visible
                ) {
                    Button("Delete all data", role: .destructive) { deleteAll() }
                        .accessibilityIdentifier("settings.deleteAllConfirm")
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(
                        "Scores, synced samples, workouts, routines, journal answers, your profile and settings are removed. "
                            + "This cannot be undone. Data in Apple Health stays where it is. Export first if you want a copy."
                    )
                }
            if didDelete {
                Text("All data deleted.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.deleteAllDone")
            }
        } header: {
            Text("Your data")
        } footer: {
            Text(
                "Everything OpenStrain stores about you as CSV and JSON files in one zip: daily scores, raw samples, sleep, workouts "
                    + "and sets, journal answers and your profile. A README inside describes every column. Nothing is uploaded; "
                    + "you choose where the file goes."
            )
        }
    }

    private func deleteAll() {
        isWorking = true
        problem = nil
        Task {
            do {
                try await services.deleteAllData()
                summary = nil
                didDelete = true
                onDataChanged()
            } catch {
                problem = "Could not delete: \(HealthKitProbeModel.describe(error))"
            }
            isWorking = false
        }
    }

    private func export() {
        isWorking = true
        problem = nil
        didDelete = false
        Task {
            do {
                summary = try await DataExporter(services: services).export()
            } catch {
                problem = "Could not export: \(HealthKitProbeModel.describe(error))"
            }
            isWorking = false
        }
    }
}
