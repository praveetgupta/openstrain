import CoreModels
import Foundation
import Observation
import WhoopProtocol
#if HEALTHKIT_ENABLED
import HealthKit
#endif

@Observable
@MainActor
final class StrapHealthExport {
    private static let setting = "strap.exportToHealth"
    private(set) var enabled = UserDefaults.standard.bool(forKey: setting)
    private(set) var isAuthorizing = false
    private(set) var message: String?
    var available: Bool {
        #if HEALTHKIT_ENABLED
        HKHealthStore.isHealthDataAvailable()
        #else
        false
        #endif
    }

    #if HEALTHKIT_ENABLED
    private let store = HKHealthStore()
    private var pending: [HKQuantitySample] = []
    private var sending: Task<Void, Never>?
    #endif

    func setEnabled(_ enabled: Bool) async {
        guard enabled else {
            disable()
            return
        }
        #if HEALTHKIT_ENABLED
        guard available, !isAuthorizing else { return }
        isAuthorizing = true
        defer { isAuthorizing = false }
        let type = HKQuantityType(.heartRate)
        do {
            try await store.requestAuthorization(toShare: [type], read: [])
            guard store.authorizationStatus(for: type) == .sharingAuthorized else {
                message = "Allow OpenStrain to write heart rate in Apple Health."
                return
            }
            self.enabled = true
            message = nil
            UserDefaults.standard.set(true, forKey: Self.setting)
        } catch {
            message = "Could not request Apple Health access."
        }
        #endif
    }

    func disable() {
        enabled = false
        UserDefaults.standard.removeObject(forKey: Self.setting)
        #if HEALTHKIT_ENABLED
        pending = []
        sending?.cancel()
        #endif
    }

    func enqueue(_ samples: [HeartRateSample], family: WhoopDeviceFamily) {
        #if HEALTHKIT_ENABLED
        guard enabled else { return }
        let type = HKQuantityType(.heartRate)
        if store.authorizationStatus(for: type) != .sharingAuthorized {
            disable()
            message = "Apple Health write permission has been revoked."
            return
        }
        let unit = HKUnit.count().unitDivided(by: .minute())
        pending += samples.map { value in
            let identifier = "strap.\(family.rawValue).\(value.timestamp.timeIntervalSince1970.bitPattern)"
            return HKQuantitySample(
                type: type, quantity: HKQuantity(unit: unit, doubleValue: value.bpm), start: value.timestamp, end: value.timestamp,
                metadata: [HKMetadataKeySyncIdentifier: identifier, HKMetadataKeySyncVersion: 1]
            )
        }
        if pending.count > 1_024 { pending.removeFirst(pending.count - 1_024) }
        guard sending == nil, !pending.isEmpty else { return }
        sending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch {
                self?.sending = nil
                return
            }
            await self?.flush()
        }
        #endif
    }

    #if HEALTHKIT_ENABLED
    private func flush() async {
        defer { sending = nil }
        while enabled && !pending.isEmpty && !Task.isCancelled {
            let batch = pending
            pending = []
            do {
                try await store.save(batch)
                message = nil
            } catch {
                message = "Could not save strap heart rate to Apple Health."
                return
            }
        }
    }
    #endif
}
