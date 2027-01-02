import XCTest
@testable import DexterityCore

final class DDCPacketTests: XCTestCase {
    func testTheRequestsCarryTheirChecksum() {
        XCTAssertEqual(DDCPacket.read(), [0x82, 0x01, 0x10, 0xAC])
        XCTAssertEqual(DDCPacket.set(50), [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A])
    }

    func testAReplyIsTakenOnlyWholeAndForBrightness() {
        var reply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x4B]
        reply.append(reply.reduce(0x50, ^))
        XCTAssertEqual(DDCPacket.reply(reply)?.value, 75)
        XCTAssertEqual(DDCPacket.reply(reply)?.maximum, 100)
        XCTAssertNil(DDCPacket.reply(reply, code: 0x12))
        XCTAssertNil(DDCPacket.reply(Array(reply.dropLast())))
        reply[9] = 0x4C
        XCTAssertNil(DDCPacket.reply(reply), "a bad checksum")
        XCTAssertNil(DDCPacket.reply([UInt8](repeating: 0, count: 11)))
    }

    func testTheLGReplyWithTheHostAddressAsLengthIsTaken() {
        var reply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x4B]
        reply.append(reply.reduce(0x50, ^))
        reply[1] = 0x51
        XCTAssertEqual(DDCPacket.reply(reply)?.value, 75)
        reply[0] = 0x00
        XCTAssertNil(DDCPacket.reply(reply), "not the display's answer")
    }

    /// What the owner's LG ultrawide over DisplayPort returns to every question: not an answer.
    func testTheRepeatedBytesOfAMonitorThatDoesNotAnswerAreRefused() {
        for pair: [UInt8] in [[0x51, 0x88], [0x00, 0x88], [0x51, 0x82], [0x00, 0x82]] {
            XCTAssertNil(DDCPacket.reply(Array((0..<6).map { _ in pair }.joined())), "\(pair)")
        }
    }
}
