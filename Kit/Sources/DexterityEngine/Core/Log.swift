import Foundation

/// Writes one line to the system log. Log only through this, in Kit and in the app: `NSLog` appears nowhere
/// else (a test checks). NSLog reads its first argument as a format string, so a `%@` or `%s` inside text
/// from a rules file, a bundle id, a key name or an error would read random memory and could crash the app
/// (security audit, #11). Never pass a key press that matched no rule (ADR-0015).
public func dexLog(_ message: String) {
    NSLog("%@", message)
}
