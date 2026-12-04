import Foundation

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() { lock.lock(); value += 1; lock.unlock() }
    func read() -> Int { lock.lock(); defer { lock.unlock() }; return value }
}

let starts = Counter()
let stops = Counter()
let lease = LockdownHeartbeatLease(idleGrace: 0.15)
let worker: LockdownHeartbeatLease.Worker = { state in
    starts.increment()
    defer { stops.increment() }
    var beat: UInt64 = 10
    while state.shouldContinue() {
        guard state.didBeat(interval: beat) else { break }
        beat += 1
        Thread.sleep(forTimeInterval: 0.01)
    }
}
func until(_ predicate: () -> Bool, timeout: TimeInterval = 3) -> Bool {
    let end = ProcessInfo.processInfo.systemUptime + timeout
    while ProcessInfo.processInfo.systemUptime < end {
        if predicate() { return true }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return predicate()
}

let initial = try lease.acquire { worker }
let next = try lease.acquire(waitForNext: true) { worker }
require(next > initial, "explicit heartbeat must wait for a fresh beat")
require(starts.read() == 1, "overlapping leases must share one worker")
lease.release()
Thread.sleep(forTimeInterval: 0.3)
require(stops.read() == 0, "active lease must prevent idle expiry")
lease.release()
require(until { stops.read() == 1 }, "idle worker did not stop")
_ = try lease.acquire { worker }
require(starts.read() == 2, "subsequent operation did not restart heartbeat")
lease.invalidate()
lease.release()
require(until { stops.read() == 2 }, "invalidated worker did not stop")

let failing = LockdownHeartbeatLease()
do {
    _ = try failing.acquire(timeout: 1) {
        { state in state.beginClosing(reason: "simulated transport failure") }
    }
    fatalError("service must not proceed without first Polo")
} catch {
    require(error.localizedDescription.contains("simulated transport failure"), "transport failure was not preserved")
}

let timed = LockdownHeartbeatLease()
let blocked = DispatchSemaphore(value: 0)
let finished = DispatchSemaphore(value: 0)
do {
    _ = try timed.acquire(timeout: 0.1) {
        { state in
            _ = blocked.wait(timeout: .now() + 2)
            require(!state.didBeat(interval: 10), "timed-out worker must not become ready")
            finished.signal()
        }
    }
    fatalError("first-beat timeout must fail")
} catch {
    require(error.localizedDescription.contains("timeout"), "unexpected timeout error")
}
blocked.signal()
require(finished.wait(timeout: .now() + 3) == .success, "timed-out worker did not exit")
print("Heartbeat lease smoke tests passed")
