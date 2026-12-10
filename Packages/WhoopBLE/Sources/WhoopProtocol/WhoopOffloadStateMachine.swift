import Foundation

public struct WhoopOffloadStateMachine: Sendable {
    public enum Reason: Equatable, Sendable { case firmwareHistoryGated }
    public enum State: Equatable, Sendable {
        case idle
        case syncing(records: Int)
        case liveOnlyFallback(reason: Reason)
        case finished(records: Int, reachedBatchBoundary: Bool)
        case nothingBanked
        case timedOut(records: Int)
        case failed(records: Int)
    }

    public private(set) var state: State = .idle
    public private(set) var deadline: Date?
    private let family: WhoopDeviceFamily
    private let timeout: TimeInterval
    private var firmware: String?
    private var helloOK = false
    private var batteryOK = false
    private var lastLiveRR: Date?
    private var receivedHistory = false
    private var started: Date?

    public init(family: WhoopDeviceFamily, timeout: TimeInterval = 15) {
        self.family = family
        self.timeout = timeout
    }

    public mutating func identified(firmware: String) { self.firmware = firmware }
    public mutating func helloSucceeded() { helloOK = true }
    public mutating func batterySucceeded() { batteryOK = true }
    public mutating func observedLiveRR(at now: Date) { lastLiveRR = now }

    @discardableResult
    public mutating func begin(at now: Date) -> Bool {
        switch state {
        case .syncing, .liveOnlyFallback: return false
        default:
            started = now
            receivedHistory = false
            deadline = now.addingTimeInterval(timeout)
            state = .syncing(records: 0)
            return true
        }
    }

    public mutating func receivedHistoryPacket(at now: Date, decoded: Bool) {
        guard case .syncing(let records) = state else { return }
        receivedHistory = true
        deadline = now.addingTimeInterval(timeout)
        state = .syncing(records: records + (decoded ? 1 : 0))
    }

    public mutating func complete(reachedBatchBoundary: Bool) {
        guard case .syncing(let records) = state else { return }
        deadline = nil
        if records == 0 {
            state = receivedHistory ? .failed(records: 0) : .nothingBanked
        } else {
            state = .finished(records: records, reachedBatchBoundary: reachedBatchBoundary)
        }
    }

    public mutating func fail() {
        guard case .syncing(let records) = state else { return }
        deadline = nil
        state = .failed(records: records)
    }

    public mutating func checkTimeout(at now: Date) {
        guard case .syncing(let records) = state, let deadline, now >= deadline else { return }
        self.deadline = nil
        let components = firmware?.split(separator: ".").compactMap { Int($0) } ?? []
        let affected = family == .whoop5 && components.count >= 2 && components[0] == 50 && components[1] >= 43
        let live = lastLiveRR.map { $0 >= (started ?? now) && (0...5).contains(now.timeIntervalSince($0)) } ?? false
        state = affected && helloOK && batteryOK && live && !receivedHistory
            ? .liveOnlyFallback(reason: .firmwareHistoryGated)
            : .timedOut(records: records)
    }
}
