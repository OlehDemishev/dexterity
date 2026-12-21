import Foundation
import DexterityCore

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

/// What Dexterity added to which keyboards: the `--matching` that selects them and the entries added to each.
/// This is what the marker keeps, enough to clear after a crash. Only vendor and product numbers (and a
/// location), never a name, serial number or Bluetooth address (ADR-0035).
struct HIDMarkerGroup: Codable, Equatable {
    var matching: String
    var entries: [HIDMappingEntry]
    /// The services it was applied to (registry ids: they last until the Mac restarts, and a marker from another
    /// boot is never acted on). A keyboard connected since is not among them, so its entries are never taken.
    /// nil: every service the matching selects.
    var services: [String]?
}

/// Applies and clears simple remaps through `hidutil` (ADR-0008) and makes sure a crash cannot leave them on
/// (security audit D5). It shares hidutil's mappings with other apps (#67).
///
/// hidutil keeps one `UserKeyMapping` per keyboard service, and `--set` replaces the whole mapping of every
/// service it selects. Other apps use it too (BetterDisplay maps the brightness and volume keys, and its list
/// differs from one keyboard to the next). So Dexterity reads every keyboard's mapping (`--matching keyboard
/// --get`, a table with one row per service), keeps every entry that is not its own, and sets each keyboard's
/// merged list through a `--matching` that selects exactly the keyboards with that same current mapping (built
/// from `hidutil list`, then read back with `--get`: if it selects anything else, nothing is set for them and
/// the menu says so). Non-keyboards and entries of other usage pages are never touched. A key another app
/// already maps on a keyboard (the same source, whatever the destination) is never taken over there: that
/// app's entry stays, Dexterity's is not applied, and `onProblem` says which keys. Mappings that cannot be read
/// change nothing and are reported. Known limits: a keyboard connected after the apply does not get Dexterity's
/// remaps (per-keyboard remaps: #103); another app may set a mapping between our `get` and our `set`, which we
/// do not lock.
///
/// hidutil remaps outlive the app: after a crash or `kill -9` they stay on until the Mac restarts, also across
/// logout. So a marker file is written before remaps are applied and removed only after clearing them
/// succeeded. It lists, per group of keyboards, the matching and exactly the entries Dexterity added. On the
/// next start, a marker from this boot (or one whose boot cannot be told) means those entries may still be on:
/// they are removed from the keyboards the recorded matching selects now, each only if it is still there
/// unchanged (an entry someone changed since is theirs), before any module starts. A marker from another boot
/// is only removed: a restart ended those remaps, and clearing now could remove remaps someone else set since.
/// A marker without a list (written before #67, or unreadable) says nothing about which entries are ours or
/// where; the safest reading is to run hidutil not at all and only remove it: at worst an old remap of
/// Dexterity stays until the Mac restarts, where guessing would take another app's remaps away. Without a
/// marker, and without having applied any itself, Dexterity never runs hidutil to clear.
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
    private let productNames: KeyboardProductReading
    private let queue = DispatchQueue(label: "app.dexterity.hidutil", qos: .userInitiated)
    /// On the queue only: this run wrote the marker and ran hidutil to apply, and has not cleared since.
    private var applied = false
    /// On the queue only: what this run added (what `applied` refers to).
    private var ours: [HIDMarkerGroup] = []
    /// Called on the controller's queue, never main, with why the remaps are not all on, or nil when they are
    /// (or none are wanted). Set once, before the first apply.
    var onProblem: ((HIDRemapProblem?) -> Void)?

    init(markerURL: URL, hidutil: HIDUtilRunning, currentBoot: @escaping () -> String?,
         productNames: KeyboardProductReading = NoKeyboardProductNames()) {
        self.markerURL = markerURL
        self.hidutil = hidutil
        self.currentBoot = currentBoot
        self.productNames = productNames
    }

    /// The remaps that are switched on (#103), with the keyboards each is for: the option `keyRemaps`, else the older `hidRemaps`.
    static func configuredKeyRemaps(_ settings: ModuleSettings) -> [(remap: HIDKeyRemap, keyboards: KeyboardTarget)] {
        KeyRemapList(settings: settings).active.map { ($0.remap, $0.keyboards) }
    }

    /// The remaps in the keyboard module's option "hidRemaps" (a JSON array of HIDKeyRemap); empty if there
    /// are none or the option cannot be read.
    static func configuredRemaps(_ settings: ModuleSettings) -> [HIDKeyRemap] {
        guard let json = settings.options["hidRemaps"],
              let remaps = try? JSONDecoder().decode([HIDKeyRemap].self, from: Data(json.utf8))
        else { return [] }
        return remaps
    }

    /// Writes the marker, then merges `remaps` into the mapping of every keyboard. If the marker cannot be
    /// written, or the mappings cannot be read, nothing is applied: remaps nobody would clear after a crash are
    /// worse than none, and a mapping nobody can read must not be replaced. What an earlier apply of this run
    /// added is cleared first, so applying twice is the same as once.
    func apply(_ remaps: [HIDKeyRemap]) {
        apply(targeted: remaps.map { ($0, KeyboardTarget.all) })
    }

    /// As `apply`, each remap only on the keyboards its target selects (#103): every keyboard, the built-in one, or the ones
    /// of one vendor and product (read from `hidutil list`, the same numbers a matching is made of). A target that selects no
    /// keyboard connected now applies nowhere. A target other than "every keyboard" needs the list: if it cannot be read,
    /// nothing is applied.
    func apply(targeted remaps: [(remap: HIDKeyRemap, keyboards: KeyboardTarget)]) {
        queue.async { [self] in
            // What an earlier apply of this run added, or what a marker on disk says an earlier run left on, goes
            // first: its entries are not another app's, and a marker must never be written over groups still on.
            // If that does not fully succeed nothing new is applied and the marker stays.
            guard clearOurs() else {
                // Nothing wanted applied (`apply([])` from a reload): nothing to say about it, the marker stays.
                if !remaps.isEmpty { onProblem?(.notApplied) }
                return
            }
            if remaps.isEmpty {
                onProblem?(nil)
                return
            }
            guard let services = readKeyboards(matching: HIDMapping.keyboards) else {
                dexLog("Dexterity: the key remaps are off: the mappings that are on cannot be read")
                onProblem?(.unreadable)
                return
            }
            // Read once, and only if a remap names some keyboards: the numbers each service has.
            var listed: [HIDListedDevice]?
            if remaps.contains(where: { $0.keyboards != .all }) {
                guard let devices = readDevices() else {
                    onProblem?(.unreadable)
                    return
                }
                listed = devices
            }
            // Per keyboard: what Dexterity adds there (a key another app maps on it is a conflict), and the
            // keyboards with the same mapping and the same additions go together.
            struct Plan { var mapping: [HIDMappingEntry]; var added: [HIDMappingEntry]; var ids: Set<String> }
            var plans: [Plan] = []
            var conflicts: [UInt32] = []
            for service in services {
                var added: [HIDMappingEntry] = []
                for (remap, keyboards) in remaps {
                    guard Self.selects(keyboards, service: service.registryID, in: listed) else { continue }
                    let entry = HIDMappingEntry(remap)
                    if service.mapping.contains(where: { $0.src == entry.src }) {
                        if !conflicts.contains(remap.fromUsage) { conflicts.append(remap.fromUsage) }
                    } else if !added.contains(where: { $0.src == entry.src }) {
                        added.append(entry)
                    }
                }
                guard !added.isEmpty else { continue }
                if let index = plans.firstIndex(where: { $0.mapping == service.mapping && $0.added == added }) {
                    plans[index].ids.insert(service.registryID)
                } else {
                    plans.append(Plan(mapping: service.mapping, added: added, ids: [service.registryID]))
                }
            }
            let conflictProblem: HIDRemapProblem? = conflicts.isEmpty ? nil : .conflicts(conflicts)
            if plans.isEmpty {
                onProblem?(conflictProblem)
                return
            }
            guard let devices = listed ?? readDevices() else {
                onProblem?(.unreadable)
                return
            }
            var groups: [(group: HIDMarkerGroup, mapping: [HIDMappingEntry])] = []
            var skipped = false
            for plan in plans {
                let selection = selectors(for: plan.ids, devices: devices, hint: nil)
                if selection.skipped { skipped = true }
                for piece in selection.pieces {
                    groups.append((HIDMarkerGroup(matching: piece.matching, entries: plan.added, services: piece.ids.sorted()),
                                   plan.mapping + plan.added))
                }
            }
            if groups.isEmpty {
                onProblem?(.someKeyboardsSkipped)
                return
            }
            // Before hidutil runs: a crash from here on finds the marker.
            guard writeMarker(groups.map(\.group)) else {
                onProblem?(.notApplied)
                return
            }
            // Set before hidutil runs: even a failed or timed-out run may have changed a mapping.
            applied = true
            ours = groups.map(\.group)
            var failed = false
            for item in groups where !hidutil.set(HIDMapping.json(item.mapping), matching: item.group.matching,
                                                   timeout: Self.runTimeout) {
                dexLog("Dexterity: could not apply the key remaps")
                failed = true
            }
            onProblem?(failed ? .notApplied : (skipped ? .someKeyboardsSkipped : conflictProblem))
        }
    }

    /// Whether `target` selects the keyboard service `id`. `.all` always does; the others go by the numbers `hidutil list` gives
    /// the service (none known: no).
    private static func selects(_ target: KeyboardTarget, service id: String, in devices: [HIDListedDevice]?) -> Bool {
        switch target {
        case .all:
            return true
        case .builtIn:
            return devices?.first { $0.registryID == id }?.isBuiltIn == true
        case .device(let vendor, let product):
            // Never the built-in keyboard (it is `.builtIn`'s own), so the two targets never meet on one keyboard.
            guard let device = devices?.first(where: { $0.registryID == id }), device.isBuiltIn != true else { return false }
            return device.vendorID == UInt64(vendor) && device.productID == UInt64(product)
        }
    }

    /// Reads the keyboards connected now, one choice per vendor and product, with the product name the keyboard gives itself
    /// when it can be read (ADR-0049: the name is only for the sheet; never the Bluetooth name a user gave, a serial number
    /// or an address, ADR-0035), and hands them to `completion` on the controller's queue; nil if hidutil failed. Reads only: nothing is set.
    func listKeyboards(completion: @escaping ([KeyboardChoice]?) -> Void) {
        queue.async { [self] in
            guard let services = readKeyboards(matching: HIDMapping.keyboards), let devices = readDevices() else {
                completion(nil)
                return
            }
            // One choice per what a target can select: the built-in keyboard, or a vendor and product (whatever the transport:
            // the same keyboard on USB and over Bluetooth is selected together). The kind is named only if all are of one.
            var choices: [KeyboardChoice] = []
            for service in services {
                guard let device = devices.first(where: { $0.registryID == service.registryID }) else { continue }
                let builtIn = device.isBuiltIn == true
                let kind: KeyboardChoice.Kind
                if builtIn {
                    kind = .builtIn
                } else if device.transport == "USB" {
                    kind = .usb
                } else if device.transport?.contains("Bluetooth") == true {
                    kind = .bluetooth
                } else {
                    kind = .other
                }
                // A device that lacks its vendor or its product (virtual keyboards) cannot be selected: not offered.
                guard builtIn || (device.vendorID != nil && device.productID != nil && (device.vendorID != 0 || device.productID != 0)) else { continue }
                let vendor = UInt32(clamping: device.vendorID ?? 0)
                let product = UInt32(clamping: device.productID ?? 0)
                // Only a USB keyboard's name is read (ADR-0049): over Bluetooth, `Product` is the device's Bluetooth name, which a
                // user sets and which often holds the owner's first name. The built-in and other keyboards are not asked either.
                let name = kind == .usb ? KeyboardName.clean(productNames.productName(registryID: service.registryID)) : nil
                if let index = choices.firstIndex(where: { builtIn ? $0.kind == .builtIn : ($0.kind != .builtIn && $0.vendor == vendor && $0.product == product) }) {
                    choices[index].count += 1
                    // The same numbers say the same name; if they do not, none is shown.
                    if choices[index].name != name { choices[index].name = nil }
                    if choices[index].kind != kind { choices[index].kind = .other; choices[index].name = nil }
                } else {
                    choices.append(KeyboardChoice(kind: kind, vendor: vendor, product: product, name: name))
                }
            }
            completion(choices)
        }
    }

    /// Removes Dexterity's own entries, but only if this run applied some or a marker says an earlier one did:
    /// otherwise the remaps that are on are someone else's. The marker goes only once the entries are gone.
    func clear() {
        queue.async { [self] in
            // The module is stopping: what was reported while it ran (a key another app maps, a failure) is over.
            // A clear that fails is logged and retried at the next start; the marker stays. No text of its own.
            _ = clearOurs()
            onProblem?(nil)
        }
    }

    /// Call once at start, before the modules start: removes the entries an earlier run left on (crash, kill,
    /// clearing failed). Does nothing without a marker.
    func clearLeftovers() {
        queue.async { [self] in
            guard FileManager.default.fileExists(atPath: markerURL.path) else { return }
            _ = clearMarkerOnDisk()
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

    /// Removes what this run added, or what the marker on disk lists. True if nothing of ours is left on (also when
    /// there never was any).
    private func clearOurs() -> Bool {
        if applied { return clearGroups(ours) }
        if FileManager.default.fileExists(atPath: markerURL.path) { return clearMarkerOnDisk() }
        return true
    }

    /// The marker on disk. From another boot, or with no list: see the class comment, only the marker goes.
    private func clearMarkerOnDisk() -> Bool {
        let marker = readMarker()
        if let marked = marker.boot, let now = currentBoot(), marked != now {
            // A restart ended those remaps.
            removeMarker()
            onProblem?(nil)
            return true
        }
        guard let groups = marker.groups else {
            dexLog("Dexterity: the key remap marker lists no entries; removing it without running hidutil")
            removeMarker()
            onProblem?(nil)
            return true
        }
        // This boot (also after a logout), or it cannot be told: removing is harmless if they are gone.
        return clearGroups(groups)
    }

    /// Removes each group's entries from the keyboards it was applied to, each only where still there unchanged.
    /// True once none is left: then `applied` and the marker go too. Otherwise the groups that failed stay in
    /// `ours` and the marker, and only those: a retry never touches a keyboard that was cleared meanwhile.
    private func clearGroups(_ groups: [HIDMarkerGroup]) -> Bool {
        var devices: [HIDListedDevice]?
        var failed: [HIDMarkerGroup] = []
        for group in groups {
            guard let selected = readKeyboards(matching: group.matching) else {
                dexLog("Dexterity: could not read the key mappings to clear the key remaps; trying again at the next start")
                failed.append(group)
                continue
            }
            // The keyboards it was applied to (and are still there) that still have one of ours, by what they have now.
            let rows = selected.filter { group.services?.contains($0.registryID) ?? true }
            var changes: [(old: [HIDMappingEntry], ids: Set<String>)] = []
            for row in rows {
                let rest = Self.removing(group.entries, from: row.mapping)
                guard rest.count != row.mapping.count else { continue }
                if let index = changes.firstIndex(where: { $0.old == row.mapping }) {
                    changes[index].ids.insert(row.registryID)
                } else {
                    changes.append((row.mapping, [row.registryID]))
                }
            }
            // The keyboards of this group that are still not cleared: only those stay in the marker, so a retry never
            // touches one that was cleared (another app may have mapped the same key there since).
            var notCleared = Set<String>()
            for change in changes {
                var targets: [(matching: String, ids: Set<String>)]
                if change.ids.count == selected.count {
                    targets = [(group.matching, change.ids)]  // it selects exactly the keyboards just read
                } else {
                    if devices == nil { devices = readDevices() }
                    guard let devices else { notCleared.formUnion(change.ids); continue }
                    let selection = selectors(for: change.ids, devices: devices, hint: group.matching)
                    targets = selection.pieces
                    let selectable = selection.pieces.reduce(into: Set<String>()) { $0.formUnion($1.ids) }
                    if selection.skipped {
                        dexLog("Dexterity: no way to select one keyboard to clear its key remaps; trying again at the next start")
                        notCleared.formUnion(change.ids.subtracting(selectable))
                    }
                }
                let rest = Self.removing(group.entries, from: change.old)
                for target in targets where !hidutil.set(HIDMapping.json(rest), matching: target.matching, timeout: Self.runTimeout) {
                    dexLog("Dexterity: could not clear the key remaps; trying again at the next start")
                    notCleared.formUnion(target.ids)
                }
            }
            if !notCleared.isEmpty {
                failed.append(HIDMarkerGroup(matching: group.matching, entries: group.entries, services: notCleared.sorted()))
            }
        }
        if failed.isEmpty {
            applied = false
            ours = []
            removeMarker()
            onProblem?(nil)
            return true
        }
        applied = true
        ours = failed
        _ = writeMarker(failed)
        return false
    }

    /// The keyboards `matching` selects, with their mappings; nil if hidutil failed or what it printed cannot
    /// be read.
    private func readKeyboards(matching: String) -> [HIDService]? {
        guard let text = hidutil.get(matching: matching, timeout: Self.runTimeout) else { return nil }
        return HIDMapping.parseTable(text)
    }

    private func readDevices() -> [HIDListedDevice]? {
        guard let text = hidutil.list(timeout: Self.runTimeout) else { return nil }
        return HIDDeviceList.parse(text)
    }

    /// `--matching`s that select exactly the services `ids`, as a whole if one does (`hint` first, then one built
    /// from their vendor and product, then one that also names the location of each USB keyboard), else one
    /// keyboard at a time. Each is read back before it is used. `skipped`: some keyboard cannot be selected alone
    /// (two of the same kind, nothing tells them apart): nothing is set for it.
    private func selectors(for ids: Set<String>, devices: [HIDListedDevice], hint: String?)
        -> (pieces: [(matching: String, ids: Set<String>)], skipped: Bool) {
        if let whole = verifiedMatching(for: ids, devices: devices, hint: hint) { return ([(whole, ids)], false) }
        guard ids.count > 1 else { return ([], true) }
        var pieces: [(matching: String, ids: Set<String>)] = []
        var skipped = false
        for id in ids.sorted() {
            if let one = verifiedMatching(for: [id], devices: devices, hint: nil) {
                pieces.append((one, [id]))
            } else {
                skipped = true
            }
        }
        return (pieces, skipped)
    }

    private func verifiedMatching(for ids: Set<String>, devices: [HIDListedDevice], hint: String?) -> String? {
        let wanted = devices.filter { ids.contains($0.registryID) }
        guard Set(wanted.map(\.registryID)) == ids else { return nil }
        var candidates: [String] = []
        if let hint { candidates.append(hint) }
        candidates.append(HIDMatching.json(for: wanted, withLocation: false))
        if wanted.contains(where: { $0.allowedLocation != nil }) {
            candidates.append(HIDMatching.json(for: wanted, withLocation: true))
        }
        for candidate in candidates {
            if let selected = readKeyboards(matching: candidate), Set(selected.map(\.registryID)) == ids,
               selected.count == ids.count {
                return candidate
            }
        }
        return nil
    }

    /// `list` without one occurrence of each entry in `removed`.
    private static func removing(_ removed: [HIDMappingEntry], from list: [HIDMappingEntry]) -> [HIDMappingEntry] {
        var result = list
        for entry in removed {
            if let index = result.firstIndex(of: entry) { result.remove(at: index) }
        }
        return result
    }

    private struct Marker: Encodable {
        let note = "Dexterity applied key remaps with hidutil. If Dexterity does not clear them, it does at its next start."
        var bootSessionUUID: String?
        /// Exactly what Dexterity added, and to which keyboards.
        var groups: [HIDMarkerGroup]
    }

    /// What is read of a marker; the note's text can change. `groups` is nil in a marker without the list.
    private struct MarkerContents: Decodable {
        var bootSessionUUID: String?
        var groups: [HIDMarkerGroup]?
    }

    private func writeMarker(_ groups: [HIDMarkerGroup]) -> Bool {
        do {
            let data = try JSONEncoder().encode(Marker(bootSessionUUID: currentBoot(), groups: groups))
            try data.write(to: markerURL, options: .atomic)
            return true
        } catch {
            dexLog("Dexterity: key remaps not applied, the marker could not be written: \(error.localizedDescription)")
            return false
        }
    }

    /// Our own small file; read at most 64 KB. A file that cannot be read has neither a boot nor a list.
    private func readMarker() -> (boot: String?, groups: [HIDMarkerGroup]?) {
        guard let handle = try? FileHandle(forReadingFrom: markerURL) else { return (nil, nil) }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024),
              let contents = try? JSONDecoder().decode(MarkerContents.self, from: data)
        else { return (nil, nil) }
        return (contents.bootSessionUUID, contents.groups)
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
