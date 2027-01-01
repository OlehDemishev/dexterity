import AppKit
import SwiftUI
import DexterityCore

/// One sheet of notes, kept in a file of this Mac (ADR-0075).
@MainActor
final class ScratchpadModel: ObservableObject {
    @Published var text: String { didSet { if text != oldValue { changed() } } }
    /// Nil: kept in memory only (checks).
    private let file: URL?
    private var save: DispatchWorkItem?
    private var quitting: NSObjectProtocol?
    /// A file that could not be read is never written over.
    let unreadable: Bool

    init(file: URL? = nil) {
        self.file = file
        if let file, FileManager.default.fileExists(atPath: file.path) {
            let read = try? String(contentsOf: file, encoding: .utf8)
            text = read ?? ""
            unreadable = read == nil
        } else {
            text = ""
            unreadable = false
        }
        // What was typed in the last half second before Quit is written too.
        quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.writeWaiting() }
        }
    }

    deinit {
        if let quitting { NotificationCenter.default.removeObserver(quitting) }
    }

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Dexterity/state/scratchpad.txt")
    }

    private func changed() {
        save?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.write() } }
        save = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Writes only what is still waiting to be written.
    func writeWaiting() {
        if save != nil { write() }
    }

    func write() {
        save?.cancel()
        save = nil
        guard let file, !unreadable else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try Data(text.utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            failed = false
        } catch {
            failed = true
        }
    }

    @Published private(set) var failed = false
}

struct ScratchpadView: View {
    @ObservedObject var model: ScratchpadModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $model.text)
                .font(.body)
                .disabled(model.unreadable)
            if model.unreadable {
                WarningLabel(String(localized: "The notes file could not be read, so it is left as it is.", comment: "Scratchpad window: warning."))
            } else if model.failed {
                WarningLabel(String(localized: "The notes could not be saved.", comment: "Scratchpad window: warning."))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear { model.writeWaiting() }
    }
}
