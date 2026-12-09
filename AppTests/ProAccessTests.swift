import Foundation
import Testing
@testable import OpenStrain

@MainActor
@Suite struct ProAccessTests {
    @Test func aBuildWithoutAStoreLocksNothing() async {
        let pro = ProAccess.make(arguments: ["app"], paidBuild: false)
        #expect(pro.mode == .everythingUnlocked)
        #expect(ProFeature.allCases.allSatisfy(pro.isUnlocked))
        #expect(pro.allowsHistory(days: 90))
        await pro.load()
        await pro.purchase()
        #expect(!pro.isPro)
        #expect(pro.message == nil)
    }

    @Test func thePaidBuildUsesTheStoreAndTheFakeStoreArgumentWinsInDebug() {
        #expect(ProAccess.make(arguments: ["app"], paidBuild: true).mode == .store)
        #expect(ProAccess.make(arguments: ["app", ProAccess.fakeStoreArgument], paidBuild: false).mode == .store)
    }

    @Test func withoutProEveryProFeatureIsLockedAndHistoryStopsAtThirtyDays() async {
        let pro = ProAccess(store: FakePurchaseStore())
        await pro.load()
        #expect(!pro.isPro)
        #expect(ProFeature.allCases.allSatisfy { !pro.isUnlocked($0) })
        #expect(pro.allowsHistory(days: 7))
        #expect(pro.allowsHistory(days: 30))
        #expect(!pro.allowsHistory(days: 31))
        #expect(pro.product == ProProduct(displayName: "OpenStrain Pro", displayPrice: "$9.99"))
    }

    @Test func buyingUnlocksEverything() async {
        let pro = ProAccess(store: FakePurchaseStore())
        await pro.load()
        await pro.purchase()
        #expect(pro.isPro)
        #expect(ProFeature.allCases.allSatisfy(pro.isUnlocked))
        #expect(pro.allowsHistory(days: 90))
        #expect(pro.message == nil)
        #expect(!pro.isWorking)
    }

    @Test func anEarlierPurchaseIsFoundAtLaunch() async {
        let pro = ProAccess(store: FakePurchaseStore(owned: true))
        #expect(!pro.isPro)
        await pro.load()
        #expect(pro.isPro)
    }

    @Test func aPendingPurchaseExplainsItselfAndUnlocksNothing() async {
        let pro = ProAccess(store: FakePurchaseStore(outcome: .pending))
        await pro.purchase()
        #expect(!pro.isPro)
        #expect(pro.message?.contains("waiting for approval") == true)
    }

    @Test func aCancelledPurchaseSaysNothing() async {
        let pro = ProAccess(store: FakePurchaseStore(outcome: .cancelled))
        await pro.purchase()
        #expect(!pro.isPro)
        #expect(pro.message == nil)
    }

    @Test func restoreFindsAnEarlierPurchaseOrSaysThereIsNone() async {
        let store = FakePurchaseStore()
        let pro = ProAccess(store: store)
        await pro.restore()
        #expect(!pro.isPro)
        #expect(pro.message == "No earlier purchase of OpenStrain Pro was found for this Apple ID.")

        store.setOwned(true)
        await pro.restore()
        #expect(pro.isPro)
        #expect(pro.message == nil)
    }

    @Test func aMissingProductLeavesThePaywallUsable() async {
        let store = FakePurchaseStore()
        store.productError = .productUnavailable
        let pro = ProAccess(store: store)
        await pro.load()
        #expect(pro.product == nil)
        #expect(!pro.isPro)
    }

    @Test func everyFeatureHasCopyAndTheListMatchesTheLaunchPlan() {
        #expect(ProFeature.allCases.count == 7)
        #expect(ProFeature.allCases.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty && !$0.symbol.isEmpty })
        #expect(ProFeature.freeHistoryDays == 30)
        // The store never uses another company's name to sell.
        let copy = ProFeature.allCases.filter { $0 != .whoopImport }.map { $0.title + $0.detail }.joined()
        #expect(!copy.lowercased().contains("whoop"))
    }
}
