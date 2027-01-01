import AppKit
import DexterityCore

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
    }
]
