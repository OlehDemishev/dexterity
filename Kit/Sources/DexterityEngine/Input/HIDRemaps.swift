import Foundation
import Security
import DexterityCore

/// Runs `hidutil property --set <json>`. `SystemHIDUtil` is the real one; tests pass a fake, so they never
/// change the Mac's key mapping.
protocol HIDUtilRunning: AnyObject {
    /// True if hidutil ran and exited with status 0 within `timeout`. Blocks the calling thread.
    func set(_ json: String, timeout: TimeInterval) -> Bool
}

final class SystemHIDUtil: HIDUtilRunning {
    func set(_ json: String, timeout: TimeInterval) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = ["property", "--set", json]
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            dexLog("Dexterity: hidutil failed: \(error)")
            return false
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if process.isRunning {
            dexLog("Dexterity: hidutil did not finish within \(timeout) s")
            return false
        }
        if process.terminationStatus != 0 {
            dexLog("Dexterity: hidutil exited with status \(process.terminationStatus)")
            return false
        }
        return true
    }
}

/// One login session on one boot of the Mac. `hidutil` remaps end with it (they are reset on logout and
/// restart), so a marker from another session says nothing about the remaps that are on now.
struct LoginSession: Codable, Equatable {
    /// When the Mac started, in microseconds since 1970 (`kern.boottime`).
    var bootTime: Int64
    /// The audit session of this login (`SessionGetInfo`): a new one on every login.
    var auditSession: UInt32

    /// nil if the system does not say.
    static func current() -> LoginSession? {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &boot, &size, nil, 0) == 0 else { return nil }
        var session = SecuritySessionId()
        var attributes = SessionAttributeBits()
        guard SessionGetInfo(callerSecuritySession, &session, &attributes) == errSecSuccess else { return nil }
        return LoginSession(bootTime: Int64(boot.tv_sec) * 1_000_000 + Int64(boot.tv_usec), auditSession: session)
    }
}

/// Applies and clears simple remaps through `hidutil` (ADR-0008) and makes sure a crash cannot leave them on
/// (security audit D5).
///
/// hidutil remaps outlive the app: after a crash or `kill -9` they stay on until logout. So a marker file is
/// written before remaps are applied and removed only after clearing them succeeded. On the next start, a
/// marker from the same login session means Dexterity's remaps may still be on, and they are cleared before
/// any module starts (the keyboard module then applies the configured ones, if any). A marker from another
/// session is only removed: those remaps ended with it, and clearing now could remove remaps someone else set
/// since. Without a marker hidutil is never run at start, so remaps the user set outside Dexterity stay.
///
/// Threads: call from the main thread. hidutil and the marker run in order on a serial queue of their own,
/// so neither the main thread nor the input thread ever waits for them; only `waitUntilIdle` (Quit) waits.
final class HIDRemapController {
    /// The longest one hidutil run may take before it counts as failed.
    static let runTimeout: TimeInterval = 5
    /// How long Quit waits for clearing, so a stuck hidutil cannot hang it. If the app exits first, the
    /// marker stays and the next start clears.
    static let quitTimeout: TimeInterval = 1

    let markerURL: URL
    private let hidutil: HIDUtilRunning
    private let currentSession: () -> LoginSession?
    private let queue = DispatchQueue(label: "app.dexterity.hidutil", qos: .userInitiated)

    init(markerURL: URL, hidutil: HIDUtilRunning, currentSession: @escaping () -> LoginSession?) {
        self.markerURL = markerURL
        self.hidutil = hidutil
        self.currentSession = currentSession
    }

    /// The remaps in the keyboard module's option "hidRemaps" (a JSON array of HIDKeyRemap); empty if there
    /// are none or the option cannot be read.
    static func configuredRemaps(_ settings: ModuleSettings) -> [HIDKeyRemap] {
        guard let json = settings.options["hidRemaps"],
              let remaps = try? JSONDecoder().decode([HIDKeyRemap].self, from: Data(json.utf8))
        else { return [] }
        return remaps
    }

    /// Writes the marker, then applies `remaps`. If the marker cannot be written the remaps are not applied:
    /// remaps nobody would clear after a crash are worse than none.
    func apply(_ remaps: [HIDKeyRemap]) {
        let json = HIDKeyRemap.hidutilJSON(remaps)
        queue.async { [self] in
            guard writeMarker() else { return }
            if !hidutil.set(json, timeout: Self.runTimeout) {
                dexLog("Dexterity: could not apply the key remaps")
            }
        }
    }

    /// Clears every hidutil remap; the marker goes only once that succeeded.
    func clear() {
        queue.async { [self] in clearNow() }
    }

    /// Call once at start, before the modules start: clears remaps an earlier run left on (crash, kill,
    /// clearing failed). Does nothing without a marker.
    func clearLeftovers() {
        queue.async { [self] in
            guard FileManager.default.fileExists(atPath: markerURL.path) else { return }
            if let marked = readMarker(), let now = currentSession(), marked != now {
                // That session's remaps ended with it.
                removeMarker()
                return
            }
            // Same session, or it cannot be told: clearing is harmless if they are already gone.
            clearNow()
        }
    }

    /// Waits until everything queued so far has run, at most `timeout`. True if it has.
    @discardableResult
    func waitUntilIdle(timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    // MARK: - On the queue

    private func clearNow() {
        if hidutil.set(HIDKeyRemap.hidutilJSON([]), timeout: Self.runTimeout) {
            removeMarker()
        } else {
            dexLog("Dexterity: could not clear the key remaps; trying again at the next start")
        }
    }

    private struct Marker: Encodable {
        let note = "Dexterity applied key remaps with hidutil. If Dexterity does not clear them, it does at its next start."
        var session: LoginSession?
    }

    /// Reads only the session, so the note's text can change.
    private struct MarkerSession: Decodable {
        var session: LoginSession?
    }

    private func writeMarker() -> Bool {
        do {
            let data = try JSONEncoder().encode(Marker(session: currentSession()))
            try data.write(to: markerURL, options: .atomic)
            return true
        } catch {
            dexLog("Dexterity: key remaps not applied, the marker could not be written: \(error.localizedDescription)")
            return false
        }
    }

    /// nil if the marker cannot be read or names no session. Our own small file; read at most 64 KB.
    private func readMarker() -> LoginSession? {
        guard let handle = try? FileHandle(forReadingFrom: markerURL) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024) else { return nil }
        return (try? JSONDecoder().decode(MarkerSession.self, from: data))?.session
    }

    private func removeMarker() {
        do {
            try FileManager.default.removeItem(at: markerURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        } catch {
            dexLog("Dexterity: could not remove the key remap marker: \(error.localizedDescription)")
        }
    }
}
