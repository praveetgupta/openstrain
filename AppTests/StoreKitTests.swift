import Foundation
import StoreKit
import StoreKitTest
import Testing
@testable import OpenStrain

private struct TimedOut: Error, CustomStringConvertible {
    let what: String
    var description: String { "\(what) did not finish in time" }
}

/// Lets exactly one of two racing tasks answer.
private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            if claimed { return false }
            claimed = true
            return true
        }
    }
}

/// Runs `work` and throws `TimedOut` if it has not answered after `seconds`. The local StoreKit
/// store has been seen to never answer a purchase (once in each lane, both while another test run
/// was using this Mac). A call that hangs must fail the test, not block the run for minutes. The
/// hung call is left behind: StoreKit does not stop it when its task is cancelled.
private func withDeadline<T: Sendable>(_ what: String, seconds: Double = 20, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        let gate = OnceGate()
        Task {
            do {
                let value = try await work()
                if gate.claim() { continuation.resume(returning: value) }
            } catch {
                if gate.claim() { continuation.resume(throwing: error) }
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if gate.claim() { continuation.resume(throwing: TimedOut(what: what)) }
        }
    }
}

/// The real StoreKit 2 implementation against Xcode's local store (`Config/Products.storekit`).
/// Serialized: the tests share one local store.
@Suite(.serialized) struct StoreKitPurchaseStoreTests {
    private func session() throws -> SKTestSession {
        let session = try SKTestSession(configurationFileNamed: "Products")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        return session
    }

    @Test func theProductComesFromTheCatalogueWithItsPrice() async throws {
        _ = try session()
        let product = try await withDeadline("loading the product") { try await StoreKitPurchaseStore().product() }
        #expect(product.displayName == "OpenStrain Pro")
        #expect(product.displayPrice.contains("9.99"))
    }

    @Test func buyingUnlocksAndARefundLocksAgain() async throws {
        let session = try session()
        let store = StoreKitPurchaseStore()
        #expect(try await withDeadline("reading entitlements") { await store.isEntitled() } == false)

        #expect(try await withDeadline("the purchase") { try await store.purchase() } == .purchased)
        #expect(try await withDeadline("reading entitlements") { await store.isEntitled() })

        let transaction = try #require(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        // The revocation reaches StoreKit a moment later.
        var stillEntitled = true
        for _ in 0..<50 where stillEntitled {
            try await Task.sleep(for: .milliseconds(100))
            stillEntitled = try await withDeadline("reading entitlements") { await store.isEntitled() }
        }
        #expect(!stillEntitled)
    }

    @Test func aPurchaseThatNeedsApprovalIsPendingAndUnlocksNothing() async throws {
        let session = try session()
        session.askToBuyEnabled = true
        let store = StoreKitPurchaseStore()
        #expect(try await withDeadline("the purchase") { try await store.purchase() } == .pending)
        #expect(try await withDeadline("reading entitlements") { await store.isEntitled() } == false)
    }
}

@Suite struct DeadlineTests {
    @Test func aCallThatNeverAnswersFailsInsteadOfHanging() async {
        let clock = ContinuousClock()
        let started = clock.now
        await #expect(throws: TimedOut.self) {
            try await withDeadline("a call that never answers", seconds: 0.3) {
                try await Task.sleep(for: .seconds(600))
                return 1
            }
        }
        #expect(clock.now - started < .seconds(5))
    }

    @Test func aCallThatAnswersKeepsItsResultOrItsError() async throws {
        struct Refused: Error {}
        #expect(try await withDeadline("a quick call") { 7 } == 7)
        await #expect(throws: Refused.self) {
            try await withDeadline("a failing call") { throw Refused() } as Int
        }
    }
}
