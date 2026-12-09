import SwiftUI

/// Milestone 0 probe: is HealthKit available, does authorization work, and what did the last
/// 7 days of Apple Health contain, per source? Used by device test DT-1.
struct HealthKitProbeView: View {
    @State private var model = HealthKitProbeModel(probe: HealthProbeFactory.make())

    var body: some View {
        List {
            Section {
                statusRow
                Button("Run probe") {
                    Task { await model.run() }
                }
                .disabled(model.isBusy)
                .accessibilityIdentifier("probe.run")
            } footer: {
                Text("Asks for read access, then reads the last 7 days from Apple Health. Nothing leaves this iPhone.")
            }

            if case .finished(let result) = model.phase {
                heartRateSection(result.heartRate)
                sourcesSection(result)
            }

            Section {
                ShareLink("Share report", item: model.reportText)
                    .accessibilityIdentifier("probe.share")
            } footer: {
                Text("The report lists data types, source apps and sample counts. It contains no health values.")
            }
        }
        .navigationTitle("HealthKit probe")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var statusRow: some View {
        switch model.phase {
        case .idle:
            Label("Not run yet", systemImage: "circle")
        case .unavailable(let reason):
            Label(reason, systemImage: "xmark.octagon")
                .foregroundStyle(.orange)
        case .requestingAuthorization:
            Label("Requesting authorization…", systemImage: "hourglass")
        case .reading:
            Label("Reading the last 7 days…", systemImage: "hourglass")
        case .finished(let result):
            Label("Finished: \(result.heartRate.sampleCount) heart-rate samples", systemImage: "checkmark.circle")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
        }
    }

    private func heartRateSection(_ summary: ProbeHeartRateSummary) -> some View {
        Section("Heart rate, last 7 days") {
            LabeledContent("Samples", value: "\(summary.sampleCount)")
            LabeledContent("Lowest", value: Self.bpm(summary.minBPM))
            LabeledContent("Highest", value: Self.bpm(summary.maxBPM))
            LabeledContent("Average", value: Self.bpm(summary.meanBPM))
            LabeledContent("Latest sample") {
                if let latest = summary.latestSample {
                    Text(latest, format: .dateTime.day().month().hour().minute())
                } else {
                    Text("None")
                }
            }
        }
    }

    @ViewBuilder private func sourcesSection(_ result: ProbeResult) -> some View {
        Section("Sources by data type") {
            if result.sources.isEmpty {
                Text("No samples found. Either Apple Health has no data for the last 7 days, or read access was not granted.")
                    .foregroundStyle(.secondary)
            }
            ForEach(result.sources) { source in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(source.dataType).font(.headline)
                        Spacer()
                        Text("\(source.sampleCount)").monospacedDigit()
                    }
                    Text(source.sourceName)
                    Text([source.bundleIdentifier, source.productType, source.device].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        if !result.emptyTypes.isEmpty {
            Section("No samples") {
                Text(result.emptyTypes.joined(separator: ", "))
                    .foregroundStyle(.secondary)
            }
        }
        if !result.failedTypes.isEmpty {
            Section("Failed") {
                ForEach(result.failedTypes.sorted(by: { $0.key < $1.key }), id: \.key) { type, message in
                    LabeledContent(type, value: message)
                }
            }
        }
    }

    private static func bpm(_ value: Double?) -> String {
        guard let value else { return "None" }
        return "\(Int(value.rounded())) bpm"
    }
}
