import XCTest
import DexterityCore

final class SmoothScrollTests: XCTestCase {
    private func run(_ glide: inout SmoothScroll, from time: Double = 0) -> (sum: Int, ticks: Int) {
        var sum = 0, ticks = 0, at = time
        while glide.isMoving, ticks < 1000 {
            at += SmoothScroll.tick
            sum += glide.step(at: at).y
            ticks += 1
        }
        return (sum, ticks)
    }

    func testTheWholeDistanceArrivesAndItEnds() {
        for distance in [1.0, 10, 100, 2000, -350] {
            var glide = SmoothScroll()
            glide.add(x: 0, y: distance, at: 0)
            let result = run(&glide)
            XCTAssertEqual(Double(result.sum), distance, accuracy: 1)
            XCTAssertLessThan(Double(result.ticks) * SmoothScroll.tick, SmoothScroll.longest)
        }
    }

    func testTurningBackForgetsWhatWasLeft() {
        var glide = SmoothScroll()
        glide.add(x: 0, y: 500, at: 0)
        _ = glide.step(at: 0.01)
        glide.add(x: 0, y: -40, at: 0.02)
        XCTAssertEqual(run(&glide, from: 0.02).sum, -40)
    }

    func testItNeverGoesOnForLong() {
        var glide = SmoothScroll()
        glide.add(x: 0, y: 100_000, at: 0)
        XCTAssertEqual(glide.step(at: 1.1).y, 0)
        XCTAssertFalse(glide.isMoving)
    }
}
