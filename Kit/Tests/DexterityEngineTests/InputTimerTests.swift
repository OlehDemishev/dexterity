import XCTest
@testable import DexterityEngine

final class InputTimerTests: XCTestCase {
    private var input: InputThread!

    override func setUp() {
        super.setUp()
        input = InputThread()
        input.startAndWait()
    }

    override func tearDown() {
        input.cancel()
        input = nil
        super.tearDown()
    }

    func testFiresOnceOnItsThreadAndNotBeforeTheTime() {
        let input = self.input!
        let fired = Counter(), elsewhere = Counter(), early = Counter()
        var timer: InputTimer?
        input.performSync {
            let start = DispatchTime.now().uptimeNanoseconds
            timer = InputTimer(after: 0.05) {
                fired.increment()
                if Thread.current !== input { elsewhere.increment() }
                if DispatchTime.now().uptimeNanoseconds < start + 49_000_000 { early.increment() }
            }
        }
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertEqual(fired.value, 1)
        XCTAssertEqual(elsewhere.value, 0)
        XCTAssertEqual(early.value, 0)
        input.performSync { timer?.cancel() }
    }

    /// The time is up while the thread is busy, and what keeps it busy cancels the timer or lets go of it.
    func testNeverFiresAfterCancelAlsoWhenTheTimeWasUp() {
        let fired = Counter()
        var timer: InputTimer?
        input.performSync {
            timer = InputTimer(after: 0.01) { fired.increment() }
            Thread.sleep(forTimeInterval: 0.1)
            timer?.cancel()
        }
        input.performSync {
            timer = InputTimer(after: 0.01) { fired.increment() }
            Thread.sleep(forTimeInterval: 0.1)
            timer = nil
        }
        Thread.sleep(forTimeInterval: 0.1)
        input.performSync {}
        XCTAssertEqual(fired.value, 0)
    }

    func testTheActionMaySetTheNextOne() {
        let fired = Counter()
        final class Box { var timer: InputTimer? }
        let box = Box()
        func next() {
            box.timer = InputTimer(after: 0.01) {
                fired.increment()
                if fired.value < 3 { next() }
            }
        }
        input.performSync { next() }
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(fired.value, 3)
        input.performSync { box.timer = nil }
    }
}
