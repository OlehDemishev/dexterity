import DexterityCore
import Foundation

/// Writes many approvals into the store off the main thread (#109): an import approves up to 5,000 snippets, one keychain
/// call each. One serial queue with one ordered list, so what was asked first for a fingerprint is written first: a
/// revoke never overtakes its approve. The engine counts what is under way itself (`Engine.underWay`); this only writes
/// and reports, in batches, on main.
final class ApprovalWriter {
    struct Operation {
        var fingerprint: RuleFingerprint
        /// false: revoke.
        var approve: Bool
        /// Tells the latest operation of a fingerprint from an earlier one.
        var ticket: Int
    }

    struct Done {
        var operation: Operation
        /// nil: written.
        var failure: String?
    }

    /// How long reports wait to be gathered into one batch.
    static let batchInterval: TimeInterval = 0.1

    private let store: RuleApprovalStoring
    private let queue = DispatchQueue(label: "app.dexterity.rule-approvals", qos: .userInitiated)
    /// Guards everything below.
    private let condition = NSCondition()
    private var waiting: [Operation] = []
    /// The place of the next one in `waiting`: nothing is shifted per item.
    private var next = 0
    private var working = false
    /// The one in the store call now.
    private var current: Operation?
    private var done: [Done] = []
    private var reportScheduled = false

    /// Set once, before the first `add`. Called on main.
    var report: (([Done]) -> Void)?

    init(store: RuleApprovalStoring) {
        self.store = store
    }

    func add(_ operations: [Operation]) {
        guard !operations.isEmpty else { return }
        condition.lock()
        defer { condition.unlock() }
        waiting += operations
        guard !working else { return }
        working = true
        queue.async { [self] in work() }
    }

    /// Quit: writes on, approvals for at most `limit` in all and revocations for at most `revocations`, then forgets what is left and returns how many that were. An operation
    /// already in the store call is not interrupted. Only the latest operation of each fingerprint decides what the
    /// store holds at the end, so the rest is dropped, and **revocations go first**: an approval that is not written
    /// only means the user is asked again after the next start, a revocation that is not written leaves an approval
    /// of something that was deleted or changed.
    func finish(within limit: TimeInterval, revocations: TimeInterval) -> Int {
        let start = Date()
        condition.lock()
        defer { condition.unlock() }
        var latest: [RuleFingerprint: Operation] = [:]
        for operation in waiting[next...] { latest[operation.fingerprint] = operation }
        let kept = latest.values.sorted { $0.ticket < $1.ticket }
        let revoked = kept.filter { !$0.approve }
        waiting = revoked + kept.filter(\.approve)
        next = 0
        let last = start.addingTimeInterval(max(limit, revocations))
        while working, next < revoked.count || current?.approve == false, condition.wait(until: last) {}
        while working, condition.wait(until: start.addingTimeInterval(limit)) {}
        let left = waiting.count - next
        waiting = []
        next = 0
        return left
    }

    private func work() {
        while true {
            condition.lock()
            guard next < waiting.count else {
                waiting = []
                next = 0
                working = false
                condition.broadcast()
                condition.unlock()
                return
            }
            let operation = waiting[next]
            next += 1
            current = operation
            condition.unlock()

            var failure: String?
            do {
                if operation.approve {
                    try store.approve(operation.fingerprint)
                } else {
                    try store.revoke(operation.fingerprint)
                }
            } catch {
                failure = "\(error)"
            }

            condition.lock()
            current = nil
            condition.broadcast()
            done.append(Done(operation: operation, failure: failure))
            if !reportScheduled {
                reportScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.batchInterval) { [weak self] in self?.deliver() }
            }
            condition.unlock()
        }
    }

    private func deliver() {
        condition.lock()
        let batch = done
        done = []
        reportScheduled = false
        condition.unlock()
        report?(batch)
    }
}
