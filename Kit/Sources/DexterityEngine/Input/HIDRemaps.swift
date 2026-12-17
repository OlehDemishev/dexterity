import Foundation
import DexterityCore

/// Runs `hidutil property --set <json>`. `SystemHIDUtil` is the real one; tests pass a fake, so they never
/// change the Mac's key mapping.
protocol HIDUtilRunning: AnyObject {
    /// True if hidutil ran and exited with status 0 within `timeout`. Blocks the calling thread.
    func set(_ json: String, timeout: TimeInterval) -> Bool
}

final class SystemHIDUtil: HIDUtilRunning {
    /// How long a hidutil that timed out gets to end after SIGTERM, and again after SIGKILL.
    static let killGrace: TimeInterval = 1

    private let executableURL: URL

    /// Tests pass a script of their own; nothing else changes the path.
    init(executableURL: URL = URL(fileURLWithPath: "/usr/bin/hidutil")) {
        self.executableURL = executableURL
    }

    func set(_ json: String, timeout: TimeInterval) -> Bool {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["property", "--set", json]
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            dexLog("Dexterity: hidutil failed: \(error)")
            return false
        }
        // DispatchTime is monotonic: a clock change cannot cut the wait short or stretch it.
        guard Self.waitForExit(process, upTo: timeout) else {
            // A hidutil left running could set its mapping after a later run, with no marker to match.
            // End it before the next run starts.
            dexLog("Dexterity: hidutil did not finish within \(timeout) s; stopping it")
            process.terminate()
            if !Self.waitForExit(process, upTo: Self.killGrace) {
                kill(process.processIdentifier, SIGKILL)
                _ = Self.waitForExit(process, upTo: Self.killGrace)
            }
            return false
        }
        if process.terminationStatus != 0 {
            dexLog("Dexterity: hidutil exited with status \(process.terminationStatus)")
            return false
        }
        return true
    }

    private static func waitForExit(_ process: Process, upTo seconds: TimeInterval) -> Bool {
        let deadline = DispatchTime.now() + seconds
        while process.isRunning && DispatchTime.now() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        return !process.isRunning
    }
}

/// This boot of the Mac. hidutil remaps apply to every user and last until the Mac restarts (or the keyboard
/// service is removed), not only until logout (Apple TN2450). So a marker from another boot says nothing
/// about the remaps that are on now.
enum BootSession {
    /// `kern.bootsessionuuid`: made once per boot, unchanged by clock changes (unlike `kern.boottime`).
    /// nil if the system does not say.
    static func current() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        let uuid = String(cString: buffer)
        return uuid.isEmpty ? nil : uuid
    }
}

/// Applies and clears simple remaps through `hidutil` (ADR-0008) and makes sure a crash cannot leave them on
/// (security audit D5).
///
/// hidutil remaps outlive the app: after a crash or `kill -9` they stay on until the Mac restarts, also across
/// logout. So a marker file is written before remaps are applied and removed only after clearing them
/// succeeded. On the next start, a marker from this boot (or one whose boot cannot be told) means Dexterity's
/// remaps may still be on, and they are cleared before any module starts (the keyboard module then applies
/// the configured ones, if any). A marker from another boot is only removed: a restart ended those remaps,
/// and clearing now could remove remaps someone else set since. Without a marker, and without having applied
/// any itself, Dexterity never runs hidutil to clear, so remaps the user set outside Dexterity stay.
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
    private let currentBoot: () -> String?
    private let queue = DispatchQueue(label: "app.dexterity.hidutil", qos: .userInitiated)
    /// On the queue only: this run wrote the marker and ran hidutil to apply, and has not cleared since.
    private var applied = false

    init(markerURL: URL, hidutil: HIDUtilRunning, currentBoot: @escaping () -> String?) {
        self.markerURL = markerURL
        self.hidutil = hidutil
        self.currentBoot = currentBoot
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
            // Set before hidutil runs: even a failed or timed-out run may have changed the mapping.
            applied = true
            if !hidutil.set(json, timeout: Self.runTimeout) {
                dexLog("Dexterity: could not apply the key remaps")
            }
        }
    }

    /// Clears every hidutil remap, but only if this run applied some or a marker says an earlier one did:
    /// otherwise the remaps that are on are someone else's. The marker goes only once clearing succeeded.
    func clear() {
        queue.async { [self] in
            guard applied || FileManager.default.fileExists(atPath: markerURL.path) else { return }
            clearNow()
        }
    }

    /// Call once at start, before the modules start: clears remaps an earlier run left on (crash, kill,
    /// clearing failed). Does nothing without a marker.
    func clearLeftovers() {
        queue.async { [self] in
            guard FileManager.default.fileExists(atPath: markerURL.path) else { return }
            if let marked = readMarker(), let now = currentBoot(), marked != now {
                // A restart ended those remaps.
                removeMarker()
                return
            }
            // This boot (also after a logout), or it cannot be told: clearing is harmless if they are gone.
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
            applied = false
            removeMarker()
        } else {
            dexLog("Dexterity: could not clear the key remaps; trying again at the next start")
        }
    }

    private struct Marker: Encodable {
        let note = "Dexterity applied key remaps with hidutil. If Dexterity does not clear them, it does at its next start."
        var bootSessionUUID: String?
    }

    /// Reads only the boot, so the note's text can change.
    private struct MarkerBoot: Decodable {
        var bootSessionUUID: String?
    }

    private func writeMarker() -> Bool {
        do {
            let data = try JSONEncoder().encode(Marker(bootSessionUUID: currentBoot()))
            try data.write(to: markerURL, options: .atomic)
            return true
        } catch {
            dexLog("Dexterity: key remaps not applied, the marker could not be written: \(error.localizedDescription)")
            return false
        }
    }

    /// nil if the marker cannot be read or names no boot. Our own small file; read at most 64 KB.
    private func readMarker() -> String? {
        guard let handle = try? FileHandle(forReadingFrom: markerURL) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024) else { return nil }
        return (try? JSONDecoder().decode(MarkerBoot.self, from: data))?.bootSessionUUID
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
