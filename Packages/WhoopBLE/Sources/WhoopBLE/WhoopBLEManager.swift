#if canImport(CoreBluetooth)
@preconcurrency import CoreBluetooth
import CoreModels
import Foundation
import Observation
import Storage
import WhoopProtocol

@Observable
@MainActor
public final class WhoopBLEManager: NSObject {
    public enum Connection: Equatable {
        case idle, scanning, ready, connecting, connected, unavailable, disconnected
    }

    public struct Discovered: Identifiable, Equatable {
        public let id: UUID
        public let name: String
    }

    public private(set) var family: WhoopDeviceFamily
    public private(set) var connection: Connection = .idle
    public private(set) var discovered: [Discovered] = []
    public private(set) var batteryPercent: Double?
    public private(set) var firmware: String?
    public private(set) var bpm: Int?
    public private(set) var liveRMSSD: Double?
    public private(set) var receivedSamples = 0
    public private(set) var recentBeatCount = 0
    public private(set) var historyState: WhoopOffloadStateMachine.State = .idle
    public private(set) var message: String?
    public private(set) var confirmedAlarm: Date?
    public private(set) var canControl = false
    public private(set) var canSyncHistory = false
    public private(set) var hasStoredSamples = false

    private static let familyKey = "strap.selectedFamily"
    private static let peripheralKey = "strap.peripheral"
    private let defaults: UserDefaults
    private let samples: SampleRepository
    private let sources: SourceRepository

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var candidates: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var commandWrite: CBCharacteristic?
    @ObservationIgnored private var commandNotificationsReady = false
    @ObservationIgnored private var historyNotificationsReady = false
    @ObservationIgnored private var wantsScan = false
    @ObservationIgnored private var buffers: [CBUUID: WhoopFrameBuffer] = [:]
    @ObservationIgnored private var sequence: UInt8 = 0
    @ObservationIgnored private var pending: [UInt8: PendingCommand] = [:]
    @ObservationIgnored private var linkedBattery = false
    @ObservationIgnored private var offload: WhoopOffloadStateMachine
    @ObservationIgnored private var units: RRUnitValidator
    @ObservationIgnored private var rolling = RollingRMSSD()
    @ObservationIgnored private var lastNotification: Date?
    @ObservationIgnored private var lastBeat: Date?
    @ObservationIgnored private var historyTimer: Task<Void, Never>?
    @ObservationIgnored private var liveTimer: Task<Void, Never>?
    @ObservationIgnored private var writeTask: Task<Void, Never>?
    @ObservationIgnored private var writes: [Recording] = []
    @ObservationIgnored private var recordingGeneration = UUID()

    public var didStore: (@MainActor ([HeartRateSample], WhoopDeviceFamily, Bool) async -> Void)?

    private struct PendingCommand {
        let command: WhoopCommand
        let expires: Date
    }

    private struct Recording {
        let family: WhoopDeviceFamily
        var heartRate: HeartRateSample?
        var beats: [TimedRR]
    }

    public init(samples: SampleRepository, sources: SourceRepository, defaults: UserDefaults = .standard) {
        self.samples = samples
        self.sources = sources
        self.defaults = defaults
        let selection = defaults.string(forKey: Self.familyKey).flatMap(WhoopDeviceFamily.init(rawValue:)) ?? .whoop5
        family = selection
        offload = WhoopOffloadStateMachine(family: selection)
        units = RRUnitValidator(family: selection)
        super.init()
    }

    public func restoreIfNeeded() {
        if defaults.string(forKey: Self.peripheralKey) != nil { startCentral() }
    }

    public func select(_ family: WhoopDeviceFamily) {
        guard self.family != family else { return }
        disconnect()
        self.family = family
        defaults.set(family.rawValue, forKey: Self.familyKey)
        resetSession()
        discovered = []
        candidates = [:]
    }

    public func scan() {
        guard peripheral == nil else { return }
        wantsScan = true
        startCentral()
        if let central, central.state == .poweredOn { startScan(central) }
    }

    public func stopScan() {
        wantsScan = false
        central?.stopScan()
        if connection == .scanning { connection = .ready }
    }

    public func connect(to id: UUID) {
        guard peripheral == nil else { return }
        stopScan()
        defaults.set(id.uuidString, forKey: Self.peripheralKey)
        startCentral()
        guard let central, central.state == .poweredOn else { return }
        if let candidate = candidates[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(candidate, central: central)
        } else {
            connection = .disconnected
            message = "Could not find the paired strap. Keep it nearby and scan again."
        }
    }

    public func disconnect() {
        stopScan()
        defaults.removeObject(forKey: Self.peripheralKey)
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        flush()
        resetSession()
        connection = .idle
    }

    public func stopAndForgetData() {
        recordingGeneration = UUID()
        writes = []
        writeTask?.cancel()
        hasStoredSamples = false
        disconnect()
    }

    public func syncHistory() {
        guard canSyncHistory, offload.begin(at: Date()) else { return }
        if issue(.sendHistoricalData) {
            publishHistory()
            runHistoryTimer()
        } else {
            offload.fail()
            publishHistory()
        }
    }

    public func buzz(_ pulses: HapticPulses) {
        _ = issue(.haptic(pulses))
    }

    public func setAlarm(_ date: Date?) {
        guard let date else {
            _ = issue(.disableAlarm)
            return
        }
        guard date > Date(), let seconds = UInt32(exactly: date.timeIntervalSince1970.rounded(.down)) else { return }
        _ = issue(.setAlarm(unixSeconds: seconds))
    }

    public func enableHeartRateBroadcast() {
        _ = issue(.toggleHRBroadcast(true))
    }

    private func startCentral() {
        guard central == nil else { return }
        central = CBCentralManager(
            delegate: self, queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: "org.openstrain.strap.central"]
        )
    }

    private func startScan(_ central: CBCentralManager) {
        candidates = [:]
        discovered = []
        central.scanForPeripherals(withServices: scanServices)
        connection = .scanning
    }

    private var scanServices: [CBUUID] {
        family.service.map { [CBUUID(string: $0), GATT.heartRate] } ?? [GATT.heartRate]
    }

    private func connect(_ candidate: CBPeripheral, central: CBCentralManager) {
        peripheral = candidate
        connection = .connecting
        candidate.delegate = self
        central.connect(candidate, options: [CBConnectPeripheralOptionEnableAutoReconnect: true])
    }

    private func discoverServices(_ peripheral: CBPeripheral) {
        connection = .connected
        peripheral.delegate = self
        peripheral.discoverServices(scanServices + [GATT.battery, GATT.deviceInformation])
    }

    private func resetSession() {
        commandWrite = nil
        commandNotificationsReady = false
        historyNotificationsReady = false
        canControl = false
        canSyncHistory = false
        buffers = [:]
        pending = [:]
        batteryPercent = nil
        linkedBattery = false
        firmware = nil
        bpm = nil
        liveRMSSD = nil
        receivedSamples = 0
        recentBeatCount = 0
        message = nil
        confirmedAlarm = nil
        offload = WhoopOffloadStateMachine(family: family)
        publishHistory()
        units = RRUnitValidator(family: family)
        rolling = RollingRMSSD()
        lastNotification = nil
        lastBeat = nil
        historyTimer?.cancel()
        liveTimer?.cancel()
    }

    private func refreshCommands() {
        let wasReady = canControl
        canControl = commandWrite != nil && commandNotificationsReady
        let isGated = historyState == .liveOnlyFallback(reason: .firmwareHistoryGated)
        canSyncHistory = canControl && historyNotificationsReady && !isGated
        guard canControl, !wasReady else { return }
        _ = issue(.hello)
        if family == .whoop4 { _ = issue(.version) }
        _ = issue(.battery)
        _ = issue(.dataRange)
    }

    @discardableResult
    private func issue(_ command: WhoopCommand) -> Bool {
        guard canControl, let peripheral, let commandWrite,
              let bytes = command.encode(for: family, sequence: sequence) else { return false }
        let withResponse = commandWrite.properties.contains(.write)
        guard withResponse || (commandWrite.properties.contains(.writeWithoutResponse) && peripheral.canSendWriteWithoutResponse) else {
            message = "Bluetooth is busy. Try again."
            return false
        }
        let request = sequence
        sequence &+= 1
        let now = Date()
        pending = pending.filter { $0.value.expires > now }
        pending[request] = PendingCommand(command: command, expires: now.addingTimeInterval(15))
        if userCommand(command) { message = "Waiting for the strap to confirm…" }
        peripheral.writeValue(Data(bytes), for: commandWrite, type: withResponse ? .withResponse : .withoutResponse)
        if userCommand(command) {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard let self, pending[request]?.command == command, (pending[request]?.expires ?? .distantFuture) <= Date() else { return }
                pending.removeValue(forKey: request)
                message = "The strap did not confirm the command."
            }
        }
        return true
    }

    private func userCommand(_ command: WhoopCommand) -> Bool {
        switch command {
        case .haptic, .setAlarm, .disableAlarm, .toggleHRBroadcast: true
        default: false
        }
    }

    private func receive(_ response: WhoopCommandResponse) {
        guard let request = pending[response.requestSequence], request.command.opcode(for: family) == response.opcode,
              request.expires >= Date(), !response.pending else { return }
        pending.removeValue(forKey: response.requestSequence)
        guard response.succeeded else {
            if userCommand(request.command) { message = "The strap declined the command." }
            if request.command == .sendHistoricalData {
                offload.fail()
                publishHistory()
            }
            return
        }
        switch request.command {
        case .hello, .version:
            if request.command == .hello { offload.helloSucceeded() }
            if let version = response.firmware(for: family) { updateFirmware(version) }
        case .battery:
            if let percent = response.battery(for: family) {
                linkedBattery = true
                batteryPercent = percent
                offload.batterySucceeded()
            }
        case .setAlarm(let seconds):
            confirmedAlarm = Date(timeIntervalSince1970: Double(seconds))
            message = "Alarm command accepted. Test your strap before relying on it."
        case .disableAlarm:
            confirmedAlarm = nil
            message = "Alarm disable command accepted."
        case .haptic:
            message = "Haptic command accepted."
        case .toggleHRBroadcast:
            message = "Broadcast command accepted. Reconnect if live heart rate does not appear."
        default: break
        }
    }

    private func updateFirmware(_ version: String) {
        firmware = version
        offload.identified(firmware: version)
    }

    private func receive(_ frame: WhoopFrame, now: Date) {
        if let response = WhoopCommandResponse(frame) {
            receive(response)
        } else if frame.packetType == 0x2F, case .syncing = offload.state {
            let record = WhoopHistoryDecoder.decode(frame, family: family).flatMap { $0.timestamp <= now ? $0 : nil }
            offload.receivedHistoryPacket(at: now, decoded: record != nil)
            if let record {
                writes.append(Recording(
                    family: family, heartRate: HeartRateSample(timestamp: record.timestamp, bpm: Double(record.bpm)),
                    beats: TimedRR.intervals(record.rrMilliseconds, endingAt: record.timestamp)
                ))
                if writes.count >= 64 { flush() }
            }
            publishHistory()
        } else if [0x31, 0x38].contains(frame.packetType), [2, 3].contains(frame.opcode) {
            offload.complete(reachedBatchBoundary: frame.opcode == 2)
            publishHistory()
        }
    }

    private func publishHistory() {
        historyState = offload.state
        if case .syncing = historyState { return }
        if historyState == .liveOnlyFallback(reason: .firmwareHistoryGated) { canSyncHistory = false }
        historyTimer?.cancel()
        flush()
    }

    private func runHistoryTimer() {
        historyTimer?.cancel()
        historyTimer = Task { [weak self] in
            while let deadline = self?.offload.deadline {
                do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) } catch { return }
                guard let self else { return }
                offload.checkTimeout(at: Date())
                publishHistory()
            }
        }
    }

    private func receiveLive(_ bytes: [UInt8], now: Date) {
        guard let measurement = StandardHRMeasurement(bytes), measurement.bpm > 0, measurement.contact != .absent else { return }
        let elapsed = lastNotification.map { now.timeIntervalSince($0) }
        lastNotification = now
        let rr = units.normalize(measurement.rawRR, elapsed: elapsed)
        let predicted = lastBeat?.addingTimeInterval(rr.reduce(0, +) / 1_000)
        let end = predicted.flatMap { abs($0.timeIntervalSince(now)) <= 0.3 ? $0 : nil } ?? now
        let beats = TimedRR.intervals(rr, endingAt: end).filter { $0.end > (lastBeat ?? .distantPast) }
        if let latest = beats.last {
            lastBeat = latest.end
            offload.observedLiveRR(at: now)
        }
        rolling.append(beats, now: now)
        bpm = measurement.bpm
        liveRMSSD = rolling.milliseconds
        recentBeatCount = rolling.count
        receivedSamples += 1
        writes.append(Recording(family: family, heartRate: HeartRateSample(timestamp: now, bpm: Double(measurement.bpm)), beats: beats))
        flush()
        liveTimer?.cancel()
        liveTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.bpm = nil
            self?.liveRMSSD = nil
            self?.recentBeatCount = 0
        }
    }

    private func flush() {
        guard let family = writes.first?.family, writeTask == nil else { return }
        let batch = Array(writes.prefix { $0.family == family })
        writes.removeFirst(batch.count)
        let generation = recordingGeneration
        writeTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await save(batch, family: family, generation: generation)
            } catch {
                if generation == recordingGeneration { message = "Could not save strap samples." }
            }
            writeTask = nil
            flush()
        }
    }

    private func save(_ batch: [Recording], family: WhoopDeviceFamily, generation: UUID) async throws {
        let isWhoop = family != .standard
        let origin = RecordOrigin(kind: .bluetoothHeartRate, sourceName: family.label, deviceModel: family.rawValue)
        try Task.checkCancellation()
        let source = try await sources.resolve(origin: origin, profileID: isWhoop ? "whoop_ble" : nil, priority: isWhoop ? 0 : 2, now: Date())
        try Task.checkCancellation()
        let heartRate = batch.compactMap(\.heartRate)
        let beats = batch.flatMap(\.beats).map { RRInterval(timestamp: $0.end, ms: $0.milliseconds) }
        try await samples.insertHeartRate(heartRate, beats: beats, sourceID: source.id)
        guard generation == recordingGeneration else { return }
        hasStoredSamples = true
        let syncing: Bool
        if case .syncing = offload.state { syncing = true } else { syncing = false }
        if let didStore { await didStore(heartRate, family, !syncing && writes.isEmpty) }
    }
}

extension WhoopBLEManager: @preconcurrency CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            if central.state != .unknown && central.state != .resetting { connection = .unavailable }
            return
        }
        if wantsScan { startScan(central) }
        if peripheral == nil, !wantsScan,
           let id = defaults.string(forKey: Self.peripheralKey).flatMap(UUID.init(uuidString:)),
           let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(known, central: central)
        } else if connection == .unavailable && peripheral == nil {
            connection = .idle
        }
    }

    public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let remembered = defaults.string(forKey: Self.peripheralKey),
              let devices = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral],
              let restored = devices.first(where: { $0.identifier.uuidString == remembered }) else { return }
        peripheral = restored
        restored.delegate = self
        if restored.state == .connected {
            discoverServices(restored)
        } else {
            connection = .connecting
        }
    }

    public func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        guard wantsScan, candidates[peripheral.identifier] == nil else { return }
        candidates[peripheral.identifier] = peripheral
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "Heart rate strap"
        discovered.append(Discovered(id: peripheral.identifier, name: name))
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        discoverServices(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        endedConnection(peripheral, reconnecting: false)
    }

    public func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
        timestamp: CFAbsoluteTime, isReconnecting: Bool, error: (any Error)?
    ) {
        endedConnection(peripheral, reconnecting: isReconnecting)
    }

    private func endedConnection(_ peripheral: CBPeripheral, reconnecting: Bool) {
        guard peripheral === self.peripheral else { return }
        flush()
        resetSession()
        if !reconnecting { self.peripheral = nil }
        connection = reconnecting ? .connecting : .disconnected
    }
}

extension WhoopBLEManager: @preconcurrency CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard peripheral === self.peripheral else { return }
        for service in peripheral.services ?? [] {
            switch service.uuid {
            case GATT.heartRate: peripheral.discoverCharacteristics([GATT.measurement], for: service)
            case GATT.battery: peripheral.discoverCharacteristics([GATT.batteryLevel], for: service)
            case GATT.deviceInformation: peripheral.discoverCharacteristics([GATT.firmwareRevision], for: service)
            default:
                let ids = (family.notifications + [family.commandWrite].compactMap { $0 }).map { CBUUID(string: $0) }
                if !ids.isEmpty { peripheral.discoverCharacteristics(ids, for: service) }
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        guard peripheral === self.peripheral else { return }
        for characteristic in service.characteristics ?? [] {
            let uuid = characteristic.uuid
            let isCommand = uuid.uuidString == family.commandWrite
            if isCommand {
                commandWrite = characteristic
            } else {
                if [.notify, .indicate].contains(where: characteristic.properties.contains) {
                    peripheral.setNotifyValue(true, for: characteristic)
                    registerNotifications(characteristic)
                }
                if [GATT.batteryLevel, GATT.firmwareRevision].contains(uuid), characteristic.properties.contains(.read) {
                    peripheral.readValue(for: characteristic)
                }
            }
        }
        refreshCommands()
    }

    public func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?
    ) {
        guard peripheral === self.peripheral, error == nil else { return }
        registerNotifications(characteristic)
        refreshCommands()
    }

    private func registerNotifications(_ characteristic: CBCharacteristic) {
        if characteristic.uuid.uuidString == family.notifications.first { commandNotificationsReady = characteristic.isNotifying }
        if characteristic.uuid.uuidString == family.notifications.dropFirst(2).first { historyNotificationsReady = characteristic.isNotifying }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard peripheral === self.peripheral, error == nil, let value = characteristic.value else { return }
        let now = Date()
        switch characteristic.uuid {
        case GATT.measurement: receiveLive(Array(value), now: now)
        case GATT.batteryLevel:
            if !linkedBattery, let battery = BatteryMeasurement(Array(value)) { batteryPercent = Double(battery.percent) }
        case GATT.firmwareRevision:
            if let version = String(data: value, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters),
               !version.isEmpty, version.count <= 32 {
                updateFirmware(version)
            }
        default:
            let uuid = characteristic.uuid
            guard family.notifications.contains(uuid.uuidString) else { return }
            var buffer = buffers[uuid] ?? WhoopFrameBuffer(family: family)
            let frames = buffer.append(Array(value))
            buffers[uuid] = buffer
            for frame in frames { receive(frame, now: now) }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard peripheral === self.peripheral, error != nil else { return }
        message = "The Bluetooth write failed."
    }
}

private enum GATT {
    static let heartRate = CBUUID(string: "180D")
    static let measurement = CBUUID(string: "2A37")
    static let battery = CBUUID(string: "180F")
    static let batteryLevel = CBUUID(string: "2A19")
    static let deviceInformation = CBUUID(string: "180A")
    static let firmwareRevision = CBUUID(string: "2A26")
}
#endif
