#if os(iOS) && canImport(AccessorySetupKit)
import AccessorySetupKit
import CoreBluetooth
import Foundation
import UIKit
import WhoopProtocol

/// Native iOS 26+ AccessorySetupKit pairing sheet for WHOOP straps and standard BLE HR sensors.
/// Pairing through AccessorySetupKit allows iOS to maintain background Bluetooth access and
/// relaunch the app even after a manual force-quit.
@available(iOS 26.0, *)
@MainActor
public final class WhoopAccessoryPicker {
    private var session: ASAccessorySession?
    private var completion: (@MainActor (Result<UUID?, any Error>) -> Void)?

    public init() {}

    public func show(
        for family: WhoopDeviceFamily,
        completion: @escaping @MainActor (Result<UUID?, any Error>) -> Void
    ) {
        guard session == nil, let icon = UIImage(systemName: "waveform.path.ecg") else { return }
        self.completion = completion
        let session = ASAccessorySession()
        self.session = session
        session.activate(on: .main) { [weak self] event in
            switch event.eventType {
            case .activated:
                self?.present(for: family, icon: icon)
            case .accessoryAdded:
                if let id = event.accessory?.bluetoothIdentifier { self?.finish(.success(id)) }
            case .pickerDidDismiss, .invalidated:
                self?.finish(.success(nil))
            default:
                break
            }
        }
    }

    private func present(for family: WhoopDeviceFamily, icon: UIImage) {
        let items = family.accessoryServiceUUIDs.map { uuid -> ASPickerDisplayItem in
            let descriptor = ASDiscoveryDescriptor()
            descriptor.bluetoothServiceUUID = CBUUID(string: uuid)
            let name = uuid == "180D" ? "Heart Rate Sensor" : family.label
            return ASPickerDisplayItem(name: name, productImage: icon, descriptor: descriptor)
        }
        session?.showPicker(for: items) { [weak self] error in
            if let error {
                Task { @MainActor in self?.finish(.failure(error)) }
            }
        }
    }

    private func finish(_ result: Result<UUID?, any Error>) {
        guard let completion else { return }
        self.completion = nil
        session?.invalidate()
        session = nil
        completion(result)
    }
}
#endif
