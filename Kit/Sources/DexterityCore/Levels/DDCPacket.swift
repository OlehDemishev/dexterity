/// The two messages of DDC/CI that brightness needs (ADR-0076): read and set the monitor's VCP code 0x10. Only the bytes;
/// the wire is `DDCMonitor`.
public enum DDCPacket {
    public static let brightness: UInt8 = 0x10
    /// The monitor's address and the address of the host, on the I²C bus of the display cable.
    public static let chip: UInt32 = 0x37
    public static let host: UInt32 = 0x51

    public static func read(_ code: UInt8 = brightness) -> [UInt8] { sealed([0x82, 0x01, code]) }

    public static func set(_ value: UInt16, code: UInt8 = brightness) -> [UInt8] {
        sealed([0x84, 0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    private static func sealed(_ bytes: [UInt8]) -> [UInt8] {
        bytes + [bytes.reduce(UInt8(0x6E ^ 0x51), ^)]
    }

    /// The answer to a read: the value and the highest value. Nil: not an answer to this code, a refusal or a bad checksum.
    public static func reply(_ bytes: [UInt8], code: UInt8 = brightness) -> (value: UInt16, maximum: UInt16)? {
        // Source, length 0x88, "VCP reply", result, code, type, max high/low, current high/low, checksum.
        // Some LG monitors put the host's address where the length goes and still count 0x88 in the checksum (as m1ddc reads
        // them); such an answer is taken only with the display's own source byte.
        guard bytes.count >= 11, bytes[1] == 0x88 || (bytes[0] == 0x6E && bytes[1] == UInt8(host)),
              bytes[2] == 0x02, bytes[3] == 0, bytes[4] == code,
              bytes[2..<10].reduce(UInt8(0x50) ^ bytes[0] ^ 0x88, ^) == bytes[10] else { return nil }
        let maximum = UInt16(bytes[6]) << 8 | UInt16(bytes[7])
        let value = UInt16(bytes[8]) << 8 | UInt16(bytes[9])
        guard maximum > 0, value <= maximum else { return nil }
        return (value, maximum)
    }
}
