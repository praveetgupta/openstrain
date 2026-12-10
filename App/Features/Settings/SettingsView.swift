import SwiftUI

struct SettingsView: View {
    @Environment(\.appServices) private var services

    private var storageDescription: String {
        switch services.storageMode {
        case .onDisk: "On this iPhone"
        case .inMemory: "Temporary (test mode)"
        case .inMemoryAfterFailure: "Temporary: the database could not be opened"
        }
    }

    @State private var stored: StoredDataSummary?
    /// Changes after "Delete all data", so sections that cache their own state start over.
    @State private var dataGeneration = 0

    var body: some View {
        List {
            Section {
                NavigationLink("Profile") {
                    ProfileView()
                }
                .accessibilityIdentifier("settings.profile")
            }
            HealthConnectionSection()
                .id(dataGeneration)
            Section("Data sources") {
                NavigationLink("Bluetooth strap") { StrapView() }
                    .accessibilityIdentifier("settings.strap")
                NavigationLink("Sources and priority") {
                    DataSourcesView()
                }
                .accessibilityIdentifier("settings.dataSources")
                NavigationLink("HealthKit probe") {
                    HealthKitProbeView()
                }
            }
            Section("Stored data") {
                if let stored {
                    if stored.isSampleData {
                        Label("Sample data", systemImage: "testtube.2")
                            .accessibilityIdentifier("settings.sampleDataBadge")
                    }
                    LabeledContent("Nights of sleep", value: "\(stored.nights)")
                    LabeledContent("Workouts", value: "\(stored.workouts)")
                    LabeledContent("Heart-rate samples", value: "\(stored.heartRateSamples)")
                } else {
                    Text("Counting…").foregroundStyle(.secondary)
                }
            }
            ExportSection {
                dataGeneration += 1
                Task { stored = await StoredDataSummary.load(from: services) }
            }
            Section {
                Label(ProAccess.edition, systemImage: "lock.open")
                    .accessibilityIdentifier("settings.openSource")
            }
            Section("About") {
                LabeledContent("Version", value: AppBuild.versionDescription)
                LabeledContent("Data storage", value: storageDescription)
                LabeledContent("HealthKit in this build", value: AppBuild.healthKitCompiledIn ? "Yes" : "No")
                LabeledContent("Paid developer features", value: AppBuild.paidDevAccount ? "On" : "Off")
            }
            Section {
                Text(Copy.medicalDisclaimer)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        .task { stored = await StoredDataSummary.load(from: services) }
    }
}
