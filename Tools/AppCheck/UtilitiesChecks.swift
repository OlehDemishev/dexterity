import AppKit
import DexterityCore
import DexterityEngine

/// The utility windows (ADR-0075), on files of a temp folder: nothing of this Mac's clipboard or notes is touched.
let utilitiesChecks: [Check] = [
    Check(name: "utilities: the notes are kept for the user only, and read back") { h in
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AppCheck-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("state/scratchpad.txt")
        let model = ScratchpadModel(file: file)
        model.writeWaiting()
        h.expect(!FileManager.default.fileExists(atPath: file.path), "a file was made though nothing was typed")
        model.text = "milk"
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        h.expect((try? String(contentsOf: file, encoding: .utf8)) == "milk", "the notes were not written at Quit")
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions] as? Int
        h.expect(mode == 0o600, "others may read the notes")
        h.expect(ScratchpadModel(file: file).text == "milk", "the notes were not read back")
    },
    Check(name: "utilities: notes that cannot be read are never written over") { h in
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AppCheck-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("scratchpad.txt")
        let bytes = Data([0xFF, 0xFE, 0xFD])
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? bytes.write(to: file)
        let model = ScratchpadModel(file: file)
        h.expect(model.unreadable, "read as if it were text")
        model.text = "new"
        model.write()
        h.expect((try? Data(contentsOf: file)) == bytes, "the unreadable file was written over")
    },
    Check(name: "utilities: the uninstaller moves what is chosen, and nothing of a running app") { h in
        final class Moved: @unchecked Sendable { var urls: [URL] = []; var running = true }
        let moved = Moved()
        let app = RemovableApp(url: URL(fileURLWithPath: "/Applications/X.app"), name: "X", bundleID: "com.vendor.x")
        let items = [RemovableItem(url: app.url, bytes: 10, chosen: true),
                     RemovableItem(url: URL(fileURLWithPath: "/tmp/look-alike"), bytes: 5, chosen: false)]
        let model = UninstallerModel(access: UninstallAccess(apps: { [app] }, items: { _ in items }, isRunning: { _ in moved.running },
                                                             trash: { moved.urls = $0; return [] }))
        model.choose(app)
        model.flush(); h.pump()
        h.expect(model.chosenBytes == 10, "a look-alike is chosen by itself")
        model.remove()
        model.flush(); h.pump()
        h.expect(moved.urls.isEmpty && model.running, "the files of a running app were moved")
        moved.running = false
        model.remove()
        model.flush(); h.pump()
        h.expect(moved.urls == [app.url], "not exactly what was chosen was moved: \(moved.urls)")
        h.expect(model.items.map(\.id) == ["/tmp/look-alike"], "the list still shows what is gone")
    },
    Check(name: "utilities: the radial menu's page shows that the module is on, with the rules to choose") { h in
        let rule = h.savedRule()
        h.app.run(.setModuleEnabled(moduleID: "radialmenu", enabled: true), quiet: true)
        h.app.radialMenu.load()
        h.expect(h.app.radialMenu.state.enabled, "the page shows the module off after it was switched on: \(h.app.message ?? "no message")")
        h.expect(h.app.radialMenu.state.choices.contains { $0.id == rule.id }, "the saved rule is not offered")
    }
]
