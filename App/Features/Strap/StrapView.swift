import DesignSystem
import SwiftUI
import UniformTypeIdentifiers
import WhoopBLE
import WhoopProtocol

struct StrapView: View {
    @Environment(StrapModel.self) private var model
    @State private var showsImporter = false

    var body: some View {
        List {
            connections
            live
            actions
            transfers
        }
        .navigationTitle("Bluetooth strap")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.commaSeparatedText, .zip], allowsMultipleSelection: true) { result in
            Task { await model.importExport(result) }
        }
    }

    private var connections: some View {
        Section("Device") {
            Picker("Band", selection: Binding(get: { model.manager.family }, set: model.manager.select)) {
                ForEach(WhoopDeviceFamily.allCases, id: \.self) { family in
                    Text(family.label).tag(family)
                }
            }
            switch model.manager.connection {
            case .connected, .connecting:
                Button("Disconnect", action: model.manager.disconnect)
            case .scanning:
                Button("Stop scanning", action: model.manager.stopScan)
            default:
                Button("Scan for strap", action: model.manager.scan)
                if #available(iOS 26.0, *) {
                    StrapAccessoryPickerButton(manager: model.manager)
                }
            }
            if [.scanning, .ready, .disconnected].contains(model.manager.connection) {
                ForEach(model.manager.discovered) { device in
                    Button { model.manager.connect(to: device.id) } label: {
                        Label("Connect to \(device.name)", systemImage: "dot.radiowaves.left.and.right")
                    }
                }
            }
            Label(status, systemImage: "dot.radiowaves.left.and.right")
                .font(.callout)
                .accessibilityIdentifier("strap.status")
            LabeledContent("Battery", value: model.manager.batteryPercent.map { "\(Int($0.rounded()))%" } ?? "—")
            LabeledContent("Firmware", value: model.manager.firmware ?? "—")
        }
    }

    private var live: some View {
        Section("Live pulse") {
            Label(model.manager.bpm.map { "\($0) BPM" } ?? "— BPM", systemImage: "heart.fill")
                .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                .foregroundStyle(Palette.color(for: .red))
                .monospacedDigit()
                .accessibilityIdentifier("strap.pulse")
            LabeledContent("HRV · last 60 seconds", value: model.manager.liveRMSSD.map { String(format: "%.1f ms", $0) } ?? "—")
            LabeledContent("Beat intervals in window", value: model.manager.recentBeatCount.formatted())
            LabeledContent("Heart-rate samples", value: model.manager.receivedSamples.formatted())
        }
    }

    private var actions: some View {
        @Bindable var model = model
        return Section("Strap controls") {
            Button("Sync history", action: model.manager.syncHistory)
                .disabled(!model.manager.canSyncHistory || syncing)
            Picker("Test pattern", selection: $model.pulses) {
                ForEach(HapticPulses.allCases, id: \.self) { pulses in
                    Text(pulses == .single ? "1 pulse" : "\(pulses.rawValue) pulses").tag(pulses)
                }
            }
            Button("Test haptic buzz") { model.manager.buzz(model.pulses) }
                .disabled(!model.manager.canControl)
            DatePicker("Alarm time", selection: $model.alarmTime, displayedComponents: .hourAndMinute)
            Toggle("Silent haptic alarm", isOn: Binding(
                get: { model.manager.confirmedAlarm.map { $0 > Date() } ?? false },
                set: { model.setAlarm(enabled: $0) }
            ))
            .disabled(!model.manager.canControl)
            if let alarm = model.manager.confirmedAlarm, alarm > Date() {
                LabeledContent("One-time alarm", value: alarm.formatted(date: .abbreviated, time: .shortened))
            }
            if model.manager.bpm == nil, model.manager.canControl {
                Button("Enable heart-rate broadcast", action: model.manager.enableHeartRateBroadcast)
            }
            if let message = model.manager.message ?? model.scoreMessage {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var transfers: some View {
        Section("Data transfer") {
            Button("Import WHOOP CSV/ZIP export") { showsImporter = true }
                .disabled(model.isImporting)
            if model.isImporting { ProgressView("Importing…") }
            if let message = model.importMessage { Text(message).font(.footnote).foregroundStyle(.secondary) }
            Toggle("Export strap heart rate to Apple Health", isOn: Binding(
                get: { model.health.enabled && model.health.available },
                set: { enabled in Task { await model.health.setEnabled(enabled) } }
            ))
            .disabled(!model.health.available || model.health.isAuthorizing)
            if let message = model.health.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private var syncing: Bool {
        if case .syncing = model.manager.historyState { return true }
        return false
    }

    private var status: String {
        switch model.manager.connection {
        case .idle: return "Ready to scan"
        case .scanning: return "Scanning for Bluetooth straps…"
        case .ready: return "Choose a strap to connect"
        case .connecting: return "Connecting…"
        case .unavailable: return "Bluetooth unavailable. Check Bluetooth and app permissions in Settings."
        case .disconnected: return "Strap disconnected"
        case .connected: break
        }
        switch model.manager.historyState {
        case .idle: return model.manager.bpm == nil ? "Connected · waiting for live heart rate" : "Normal · live heart rate"
        case .syncing(let count): return "Syncing history · \(count) decoded records"
        case .liveOnlyFallback: return "Firmware 50.43+ History Lock Detected — Live HR & R-R Mode Active"
        case .finished(let count, let reachedBoundary):
            return reachedBoundary ? "Received \(count) records in the available batch" : "History complete · \(count) records received"
        case .nothingBanked: return "The strap reported no stored history. Live heart rate remains available."
        case .timedOut(let count): return "History timed out · \(count) records received"
        case .failed(let count): return "History could not continue · \(count) records received"
        }
    }
}

@available(iOS 26.0, *)
private struct StrapAccessoryPickerButton: View {
    let manager: WhoopBLEManager
    @State private var picker = WhoopAccessoryPicker()
    @State private var failed = false

    var body: some View {
        Button("Pair with iPhone") {
            failed = false
            picker.show(for: manager.family) { result in
                switch result {
                case .success(let id):
                    if let id { manager.connect(to: id) }
                case .failure:
                    failed = true
                }
            }
        }
        if failed {
            Text("iPhone pairing did not finish. Try scanning for your strap.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
