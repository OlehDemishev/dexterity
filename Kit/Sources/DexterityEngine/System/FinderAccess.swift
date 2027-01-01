import AppKit
import ApplicationServices
import DexterityCore

/// What the Finder actions read and do (ADR-0075). The default knows nothing and makes nothing. Every call may block and is
/// made off main.
struct FinderAccess {
    var frontBundleID: () -> String? = { nil }
    var editingText: () -> Bool = { false }
    var changeCount: () -> Int = { 0 }
    /// Makes an empty text file in the folder Finder shows and selects it. False: it could not.
    var newTextFile: () -> Bool = { false }

    static let live = FinderAccess(
        frontBundleID: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
        editingText: {
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.3)
            var focused: CFTypeRef?
            // Unknown is taken for "typing": then the key is pressed as it is.
            guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
                  let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return true }
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXRoleAttribute as CFString, &role)
            return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role as? String ?? "")
        },
        changeCount: { NSPasteboard.general.changeCount },
        newTextFile: {
            // A fixed script: nothing of it comes from a rule or a file.
            let ask = "tell application \"Finder\" to get POSIX path of (insertion location as alias)"
            let done = DispatchSemaphore(value: 0)
            let folder = Atomic<String?>(nil)
            CommandOutput.run("/usr/bin/osascript", ["-e", ask], limit: 60) { run in
                if run.status == 0 { folder.set(run.output.trimmingCharacters(in: .newlines)) }
                done.signal()
            }
            done.wait()
            guard let path = folder.value, !path.isEmpty else { return false }
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            let name = FinderCut.freeName(Loc.string("untitled", comment: "Name of a new empty file, as Finder names a new folder “untitled folder”."),
                                          extension: "txt") {
                FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
            }
            let file = directory.appendingPathComponent(name)
            guard (try? Data().write(to: file, options: .withoutOverwriting)) != nil else { return false }
            NSWorkspace.shared.activateFileViewerSelecting([file])
            return true
        })
}
