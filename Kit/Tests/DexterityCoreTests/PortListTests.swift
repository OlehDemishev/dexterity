import XCTest
@testable import DexterityCore

final class PortListTests: XCTestCase {
    func testListenersAreReadAndConnectionsLeftOut() {
        let text = """
        p501
        cnode
        f20
        PTCP
        n*:3000
        TST=LISTEN
        f21
        PTCP
        n*:3000
        n127.0.0.1:9229
        p77
        cmDNSResponder
        PUDP
        n*:5353
        n10.0.0.2:50000->1.1.1.1:53
        n*:*
        """
        let entries = PortList.parse(text)
        XCTAssertEqual(entries.map(\.port), [3000, 5353, 9229])
        XCTAssertEqual(entries[0].processName, "node")
        XCTAssertTrue(entries[0].listensOnAllInterfaces)
        XCTAssertFalse(entries[2].listensOnAllInterfaces)
        XCTAssertEqual(entries[0].browserURL?.absoluteString, "http://localhost:3000")
        XCTAssertNil(entries[1].browserURL)
        XCTAssertEqual(PortList.found(entries, query: "NODE").map(\.port), [3000, 9229])
        XCTAssertEqual(PortList.found(entries, query: " "), entries)
        XCTAssertTrue(PortList.parse("garbage\nn:1\n").isEmpty)
    }
}
