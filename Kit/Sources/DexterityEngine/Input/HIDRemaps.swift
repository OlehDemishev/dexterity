import Foundation
import DexterityCore

/// Runs `hidutil property --set <json>` and `--get UserKeyMapping`. `SystemHIDUtil` is the real one; tests pass
/// a fake, so they never read or change the Mac's key mapping.
protocol HIDUtilRunning: AnyObject {
    /// True if hidutil ran and exited with status 0 within `timeout`. Blocks the calling thread.
    func set(_ json: String, timeout: TimeInterval) -> Bool
    /// What `hidutil property --get UserKeyMapping` printed; nil if it did not run, did not exit with status 0
    /// within `timeout`, or printed something that is not text. Blocks the calling thread.
    func get(timeout: TimeInterval) -> String?
}

/// One entry of hidutil's `UserKeyMapping`: a source usage and a destination usage, each with its usage page in
/// the upper 32 bits (the keyboard page 7 for Dexterity's own: `0x7_0000_0000 | usage`).
struct HIDMappingEntry: Hashable, Codable {
    var src: UInt64
    var dst: UInt64

    static let keyboardPage: UInt64 = 0x7_0000_0000

    init(src: UInt64, dst: UInt64) {
        self.src = src
        self.dst = dst
    }

    init(_ remap: HIDKeyRemap) {
        self.init(src: Self.keyboardPage | UInt64(remap.fromUsage), dst: Self.keyboardPage | UInt64(remap.toUsage))
    }
}

/// The whole `UserKeyMapping`, read and written as hidutil does.
enum HIDMapping {
    private static let srcKey = "HIDKeyboardModifierMappingSrc"
    private static let dstKey = "HIDKeyboardModifierMappingDst"

    /// The entries `hidutil property --get UserKeyMapping` printed. "(null)" or nothing is no mapping. nil if
    /// the text is neither JSON nor an old-style property list, or an entry is anything but a source and a
    /// destination: setting a list made from a part of what is there would lose the rest.
    static func parse(_ text: String) -> [HIDMappingEntry]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "(null)" { return [] }
        let data = Data(trimmed.utf8)
        let value: Any
        if let json = try? JSONSerialization.jsonObject(with: data) {
            value = json
        } else if let list = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            value = list
        } else {
            return nil
        }
        guard let items = value as? [Any] else { return nil }
        var entries: [HIDMappingEntry] = []
        for item in items {
            guard let dictionary = item as? [String: Any], dictionary.count == 2,
                  let src = number(dictionary[srcKey]), let dst = number(dictionary[dstKey])
            else { return nil }
            entries.append(HIDMappingEntry(src: src, dst: dst))
        }
        return entries
    }

    private static func number(_ value: Any?) -> UInt64? {
        if let text = value as? String { return UInt64(text) }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.uint64Value }
        return nil
    }

    /// JSON for `hidutil property --set`.
    static func json(_ entries: [HIDMappingEntry]) -> String {
        let items = entries.map { "{\"\(srcKey)\":\($0.src),\"\(dstKey)\":\($0.dst)}" }
        return "{\"UserKeyMapping\":[" + items.joined(separator: ",") + "]}"
    }
}

/// Why Dexterity's key remaps are not all on, for the menu (never a pop-up).
enum HIDRemapProblem: Equatable {
    /// The mapping that is on could not be read, so nothing was changed: replacing a mapping nobody can see
    /// would take other apps' remaps away.
    case unreadable
    /// The marker could not be written or hidutil failed.
    case notApplied
    /// These keys (usages on the keyboard page) are already mapped by another app: theirs stay, ours is not applied.
    case conflicts([UInt32])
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

    func get(timeout: TimeInterval) -> String? {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["property", "--get", "UserKeyMapping"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // The output is a few lines, read after hidutil ended. One that fills the pipe (64 KB) stops hidutil, the
        // wait times out and nothing is read: the caller then changes nothing.
        do {
            try process.run()
        } catch {
            dexLog("Dexterity: hidutil failed: \(error)")
            return nil
        }
        guard Self.waitForExit(process, upTo: timeout) else {
            dexLog("Dexterity: hidutil did not finish within \(timeout) s; stopping it")
            process.terminate()
            if !Self.waitForExit(process, upTo: Self.killGrace) {
                kill(process.processIdentifier, SIGKILL)
                _ = Self.waitForExit(process, upTo: Self.killGrace)
            }
            return nil
        }
        if process.terminationStatus != 0 {
            dexLog("Dexterity: hidutil exited with status \(process.terminationStatus)")
            return nil
        }
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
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
/// (security audit D5). It shares the mapping with other apps (#67).
///
/// `hidutil property --set` replaces the whole mapping, and other apps use it too (BetterDisplay maps the
/// brightness and volume keys). So Dexterity reads the mapping that is on (`--get`), keeps every entry that is
/// not its own, and sets the merged list; clearing removes only the entries Dexterity added. A key that
/// another app already maps (the same source, whatever the destination) is never taken over: that app's entry
/// stays, Dexterity's is not applied, and `onProblem` says which keys. A mapping that cannot be read changes
/// nothing and is reported. Known race, accepted: another app may set its mapping between our `get` and our
/// `set`; we do not lock it, and the next apply or clear reads again.
///
/// hidutil remaps outlive the app: after a crash or `kill -9` they stay on until the Mac restarts, also across
/// logout. So a marker file is written before remaps are applied and removed only after clearing them
/// succeeded. The marker lists exactly the entries Dexterity added (source and destination usages). On the
/// next start, a marker from this boot (or one whose boot cannot be told) means those entries may still be
/// on: they are removed, each only if it is still there unchanged (an entry someone changed since is theirs),
/// before any module starts (the keyboard module then applies the configured ones, if any). A marker from
/// another boot is only removed: a restart ended those remaps, and clearing now could remove remaps someone
/// else set since. A marker without the list (written by Dexterity before #67, or unreadable) says nothing
/// about which entries are ours; the safest reading is to run hidutil not at all and only remove the marker:
/// at worst an old remap of Dexterity stays until the Mac restarts, where guessing would take another app's
/// remaps away. Without a marker, and without having applied any itself, Dexterity never runs hidutil to
/// clear, so remaps the user set outside Dexterity stay.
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
    /// On the queue only: the entries this run added (what `applied` refers to).
    private var ours: [HIDMappingEntry] = []
    /// Called on the controller's queue, never main, with why the remaps are not all on, or nil when they are
    /// (or none are wanted). Set once, before the first apply.
    var onProblem: ((HIDRemapProblem?) -> Void)?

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

    /// Writes the marker, then merges `remaps` into the mapping that is on. If the marker cannot be written,
    /// or the mapping cannot be read, nothing is applied: remaps nobody would clear after a crash are worse
    /// than none, and a mapping nobody can read must not be replaced.
    func apply(_ remaps: [HIDKeyRemap]) {
        queue.async { [self] in
            guard let current = readMapping() else {
                dexLog("Dexterity: the key remaps are off: the mapping that is on cannot be read")
                onProblem?(.unreadable)
                return
            }
            let before = applied ? ours : []
            // What is there without our own entries from an earlier apply of this run: the other apps' mapping.
            let others = Self.removing(before, from: current)
            var added: [HIDMappingEntry] = []
            var conflicts: [UInt32] = []
            for remap in remaps {
                let entry = HIDMappingEntry(remap)
                if others.contains(where: { $0.src == entry.src }) {
                    // Another app maps this key: theirs stays, ours is not applied, the user is told.
                    if !conflicts.contains(remap.fromUsage) { conflicts.append(remap.fromUsage) }
                } else if !added.contains(where: { $0.src == entry.src }) {
                    added.append(entry)
                }
            }
            let conflictProblem: HIDRemapProblem? = conflicts.isEmpty ? nil : .conflicts(conflicts)
            if added.isEmpty {
                // Nothing of ours to put on. Entries of an earlier apply that are no longer wanted go.
                if before.isEmpty {
                    onProblem?(conflictProblem)
                } else if finishClearing(current: current, ours: before) {
                    onProblem?(conflictProblem)
                }
                return
            }
            // Before hidutil runs, with what an earlier apply added too: a crash from here on finds them all.
            guard writeMarker(Self.union(before, added)) else {
                onProblem?(.notApplied)
                return
            }
            // Set before hidutil runs: even a failed or timed-out run may have changed the mapping.
            applied = true
            ours = added
            let merged = others + added
            var failed = false
            if !Self.sameEntries(merged, current) {
                if !hidutil.set(HIDMapping.json(merged), timeout: Self.runTimeout) {
                    dexLog("Dexterity: could not apply the key remaps")
                    failed = true
                }
            }
            if !failed && before != added { _ = writeMarker(added) }
            onProblem?(failed ? .notApplied : conflictProblem)
        }
    }

    /// Removes Dexterity's own entries from the mapping, but only if this run applied some or a marker says an
    /// earlier one did: otherwise the remaps that are on are someone else's. The marker goes only once the
    /// entries are gone (or were already).
    func clear() {
        queue.async { [self] in
            if applied {
                clearNow(ours)
            } else if FileManager.default.fileExists(atPath: markerURL.path) {
                clearFromMarker()
            } else {
                onProblem?(nil)  // nothing of ours is on; a conflict or failure reported earlier is over
            }
        }
    }

    /// Call once at start, before the modules start: removes the entries an earlier run left on (crash, kill,
    /// clearing failed). Does nothing without a marker.
    func clearLeftovers() {
        queue.async { [self] in
            guard FileManager.default.fileExists(atPath: markerURL.path) else { return }
            if let marked = readMarker().boot, let now = currentBoot(), marked != now {
                // A restart ended those remaps.
                removeMarker()
                return
            }
            // This boot (also after a logout), or it cannot be told: removing is harmless if they are gone.
            clearFromMarker()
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

    /// The marker's list of entries. No list: see the class comment, only the marker goes.
    private func clearFromMarker() {
        guard let added = readMarker().added else {
            dexLog("Dexterity: the key remap marker lists no entries; removing it without running hidutil")
            removeMarker()
            return
        }
        clearNow(added)
    }

    private func clearNow(_ entries: [HIDMappingEntry]) {
        if entries.isEmpty {
            // Nothing of ours is on.
            finishCleared()
            return
        }
        guard let current = readMapping() else {
            dexLog("Dexterity: could not read the key mapping to clear the key remaps; trying again at the next start")
            return
        }
        _ = finishClearing(current: current, ours: entries)
    }

    /// Sets the mapping without `ours` (each only if it is still there unchanged: an entry someone changed is
    /// theirs), unless nothing of ours is there. True once they are gone; then `applied` and the marker go too.
    private func finishClearing(current: [HIDMappingEntry], ours entries: [HIDMappingEntry]) -> Bool {
        let rest = Self.removing(entries, from: current)
        if rest.count != current.count {
            guard hidutil.set(HIDMapping.json(rest), timeout: Self.runTimeout) else {
                dexLog("Dexterity: could not clear the key remaps; trying again at the next start")
                return false
            }
        }
        finishCleared()
        return true
    }

    private func finishCleared() {
        applied = false
        ours = []
        removeMarker()
        onProblem?(nil)
    }

    /// The mapping that is on; nil if hidutil failed or what it printed cannot be read.
    private func readMapping() -> [HIDMappingEntry]? {
        guard let text = hidutil.get(timeout: Self.runTimeout) else { return nil }
        return HIDMapping.parse(text)
    }

    /// `list` without one occurrence of each entry in `removed`.
    private static func removing(_ removed: [HIDMappingEntry], from list: [HIDMappingEntry]) -> [HIDMappingEntry] {
        var result = list
        for entry in removed {
            if let index = result.firstIndex(of: entry) { result.remove(at: index) }
        }
        return result
    }

    private static func union(_ a: [HIDMappingEntry], _ b: [HIDMappingEntry]) -> [HIDMappingEntry] {
        a + b.filter { !a.contains($0) }
    }

    private static func sameEntries(_ a: [HIDMappingEntry], _ b: [HIDMappingEntry]) -> Bool {
        a.count == b.count && removing(a, from: b).isEmpty
    }

    private struct Marker: Encodable {
        let note = "Dexterity applied key remaps with hidutil. If Dexterity does not clear them, it does at its next start."
        var bootSessionUUID: String?
        /// Exactly the entries Dexterity added to the mapping.
        var added: [HIDMappingEntry]
    }

    /// What is read of a marker; the note's text can change. `added` is nil in a marker without the list.
    private struct MarkerContents: Decodable {
        var bootSessionUUID: String?
        var added: [HIDMappingEntry]?
    }

    private func writeMarker(_ added: [HIDMappingEntry]) -> Bool {
        do {
            let data = try JSONEncoder().encode(Marker(bootSessionUUID: currentBoot(), added: added))
            try data.write(to: markerURL, options: .atomic)
            return true
        } catch {
            dexLog("Dexterity: key remaps not applied, the marker could not be written: \(error.localizedDescription)")
            return false
        }
    }

    /// Our own small file; read at most 64 KB. A file that cannot be read has neither a boot nor a list.
    private func readMarker() -> (boot: String?, added: [HIDMappingEntry]?) {
        guard let handle = try? FileHandle(forReadingFrom: markerURL) else { return (nil, nil) }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024),
              let contents = try? JSONDecoder().decode(MarkerContents.self, from: data)
        else { return (nil, nil) }
        return (contents.bootSessionUUID, contents.added)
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
