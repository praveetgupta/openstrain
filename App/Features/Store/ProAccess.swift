import Foundation
import Observation

/// Whether OpenStrain Pro is unlocked, and the purchase that unlocks it.
///
/// Views read it from the environment: `@Environment(ProAccess.self) private var pro`, then
/// `pro.isUnlocked(.muscleFreshness)` or the `.proGated(_:)` modifier.
@MainActor
@Observable
final class ProAccess {
    enum Mode: Equatable {
        /// This build has no store (free Personal Team, `PAID_DEV_ACCOUNT = NO`). Nothing can be
        /// bought, so nothing is locked.
        case everythingUnlocked
        case store
    }

    /// Launch argument (debug builds only) that runs the app against an in-memory store.
    static let fakeStoreArgument = "-openstrain-fake-store"

    let mode: Mode
    private(set) var isPro = false
    private(set) var product: ProProduct?
    private(set) var isWorking = false
    /// A sentence for the paywall after a purchase or restore that did not unlock Pro.
    private(set) var message: String?

    private let store: (any PurchaseStore)?
    private var listener: Task<Void, Never>?

    init(store: (any PurchaseStore)?) {
        self.store = store
        mode = store == nil ? .everythingUnlocked : .store
    }

    /// The instance for this build and these launch arguments.
    static func make(arguments: [String] = ProcessInfo.processInfo.arguments, paidBuild: Bool = AppBuild.paidDevAccount) -> ProAccess {
        #if DEBUG
        if arguments.contains(fakeStoreArgument) { return ProAccess(store: FakePurchaseStore()) }
        #endif
        return ProAccess(store: paidBuild ? StoreKitPurchaseStore() : nil)
    }

    func isUnlocked(_ feature: ProFeature) -> Bool {
        mode == .everythingUnlocked || isPro
    }

    /// Days of history a screen may show: all of it with Pro, else `ProFeature.freeHistoryDays`.
    func allowsHistory(days: Int) -> Bool {
        days <= ProFeature.freeHistoryDays || isUnlocked(.unlimitedHistory)
    }

    /// Reads what this Apple ID owns and the product's price, and starts listening for changes.
    func load() async {
        guard let store else { return }
        isPro = await store.isEntitled()
        if listener == nil {
            let changes = store.entitlementChanges()
            listener = Task { [weak self] in
                for await _ in changes {
                    await self?.refresh()
                }
            }
        }
        if product == nil {
            product = try? await store.product()
        }
    }

    func purchase() async {
        guard let store, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        message = nil
        do {
            switch try await store.purchase() {
            case .purchased: isPro = await store.isEntitled()
            case .pending: message = "Your purchase is waiting for approval. Pro unlocks as soon as it goes through."
            case .cancelled: break
            }
        } catch PurchaseError.productUnavailable {
            message = "The App Store did not return OpenStrain Pro. Check your connection and try again."
        } catch {
            message = "The purchase did not go through. You have not been charged twice; try again."
        }
    }

    func restore() async {
        guard let store, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        message = nil
        do {
            try await store.restore()
            isPro = await store.isEntitled()
            if !isPro { message = "No earlier purchase of OpenStrain Pro was found for this Apple ID." }
        } catch {
            message = "Could not reach the App Store to restore purchases. Try again."
        }
    }

    private func refresh() async {
        guard let store else { return }
        isPro = await store.isEntitled()
    }
}
