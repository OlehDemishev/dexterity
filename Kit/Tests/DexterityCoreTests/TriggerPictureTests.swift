import XCTest
@testable import DexterityCore

final class TriggerPictureTests: XCTestCase {
    private let surface = TouchSurface(device: nil, settings: GestureSettings())

    private func points(_ picture: TriggerPicture) -> [TriggerPicture.Point] {
        var all = picture.fingers + picture.resting + picture.path + picture.arrows.flatMap { [$0.from, $0.to] }
        if let zone = picture.zone {
            all += [TriggerPicture.Point(x: zone.x, y: zone.y), TriggerPicture.Point(x: zone.x + zone.width, y: zone.y + zone.height)]
        }
        if let arc = picture.arc { all.append(arc.center) }
        return all
    }

    private func isInside(_ picture: TriggerPicture) -> Bool {
        points(picture).allSatisfy { (-1e-9...1 + 1e-9).contains($0.x) && (-1e-9...1 + 1e-9).contains($0.y) }
    }

    private var everyTrigger: [Trigger] {
        var all = TriggerCatalog.entries.map(\.trigger)
        for trigger in all where trigger.acceptsTapZone {
            all += TapZone.allCases.map { trigger.withTapZone($0) }
        }
        return all
    }

    func testGesturesAreDrawnKeysAndTypingAreNot() {
        for trigger in everyTrigger {
            let picture = TriggerPicture.of(trigger, surface: surface)
            let corner = trigger.tapZone.map { [.topLeftCorner, .topRightCorner, .bottomLeftCorner, .bottomRightCorner].contains($0) } ?? false
            let manyInACorner = corner && picture == nil
            // A mouse button (ADR-0067) is no gesture on the trackpad either, nor is something the Mac does (ADR-0071).
            if [.keyboard, .mouse, .system].contains(TriggerCatalog.group(of: trigger)) {
                XCTAssertNil(picture, trigger.title)
            } else if !manyInACorner {
                XCTAssertNotNil(picture, trigger.title)
            }
            if let picture { XCTAssertTrue(isInside(picture), trigger.title) }
        }
    }

    func testOneFingerFitsIntoACornerAndMoreDoNot() {
        XCTAssertNotNil(TriggerPicture.of(.trackpadTap(fingers: 1, zone: .topLeftCorner), surface: surface))
        XCTAssertNil(TriggerPicture.of(.trackpadTap(fingers: 3, zone: .topLeftCorner), surface: surface))
    }

    func testFingersAreCountedAndTapsStayInTheirZone() throws {
        for fingers in 1...5 {
            for zone in [TapZone.upper, .lower, .leftEdge, .rightEdge, .topEdge, .bottomEdge] {
                let picture = try XCTUnwrap(TriggerPicture.of(.trackpadTap(fingers: fingers, zone: zone), surface: surface))
                let area = try XCTUnwrap(picture.zone)
                XCTAssertEqual(picture.fingers.count, fingers)
                let x = picture.fingers.map(\.x).reduce(0, +) / Double(fingers)
                let y = picture.fingers.map(\.y).reduce(0, +) / Double(fingers)
                XCTAssertTrue(x >= area.x && x <= area.x + area.width && y >= area.y && y <= area.y + area.height,
                              "\(fingers) \(zone): \(x), \(y)")
            }
        }
    }

    func testSwipesPointTheirWay() throws {
        for direction in SwipeDirection.everyDirection {
            let picture = try XCTUnwrap(TriggerPicture.of(.trackpadSwipe(fingers: 3, direction: direction), surface: surface))
            let arrow = try XCTUnwrap(picture.arrows.first)
            for part in direction.components {
                switch part {
                case .up: XCTAssertGreaterThan(arrow.to.y, arrow.from.y)
                case .down: XCTAssertLessThan(arrow.to.y, arrow.from.y)
                case .left: XCTAssertLessThan(arrow.to.x, arrow.from.x)
                default: XCTAssertGreaterThan(arrow.to.x, arrow.from.x)
                }
            }
        }
    }

    func testTipTapAndImpossibleCounts() throws {
        let picture = try XCTUnwrap(TriggerPicture.of(.trackpadTipTap(resting: 2, side: .left), surface: surface))
        XCTAssertEqual(picture.resting.count, 2)
        XCTAssertLessThan(picture.fingers[0].x, picture.resting.map(\.x).min() ?? 0)
        XCTAssertNil(TriggerPicture.of(.trackpadTap(fingers: 12), surface: surface))
        XCTAssertNil(TriggerPicture.of(.trackpadTap(fingers: 0, zone: .upper), surface: surface))
        XCTAssertNil(TriggerPicture.of(.trackpadShape(shape: "unknown", fingers: 3), surface: surface))
        XCTAssertNil(TriggerPicture.of(.typed(";x"), surface: surface))
    }
}
