import AppKit
import DexterityCore
import Vision

/// Screenshots, text from the screen, the colour picker and screen recording (roadmap step 6). The capture itself is
/// macOS's own `screencapture`, so the user chooses the area, window or recording in macOS's own picture of it, and
/// macOS asks for the permission only when one of these is first used. Everything stays on this Mac; nothing is logged.
/// Main thread.
enum ScreenCapture {
    /// `say` gets a line for the HUD, on main; nil when there is nothing to say.
    static func run(_ command: SystemCommand, say: @escaping (String) -> Void) {
        if command == .pickColor { return pickColor(say: say) }
        // Asks once; until it is allowed macOS would capture the wallpaper only.
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            return say(Loc.string("Allow Dexterity to record the screen in System Settings, then try again.",
                                  comment: "Shown when a screenshot rule ran without the permission Screen Recording."))
        }
        switch command {
        case .screenshotToClipboard: capture(["-i", "-c"])
        case .screenshotToFile: capture(["-i", desktopFile("Screenshot", "png")])
        case .recordScreen: capture(["-i", "-U", "-J", "video", desktopFile("Screen Recording", "mov")])
        case .copyTextFromScreen: copyText(say: say)
        default: break
        }
    }

    /// One capture at a time: a second rule while the crosshair is up does nothing.
    private static var running: Process?

    private static func capture(_ arguments: [String], then: (() -> Void)? = nil) {
        guard running == nil else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments
        process.terminationHandler = { _ in
            DispatchQueue.main.async {
                running = nil
                then?()
            }
        }
        do {
            try process.run()
            running = process
        } catch {
            dexLog("screencapture did not start")
        }
    }

    private static func desktopFile(_ name: String, _ kind: String) -> String {
        let folder = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return folder.appendingPathComponent("\(name) \(format.string(from: Date())).\(kind)").path
    }

    /// The picture of the text lives in the temporary folder only while it is read.
    private static func copyText(say: @escaping (String) -> Void) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("dexterity-ocr-\(UUID().uuidString).png")
        capture(["-i", "-x", file.path]) {
            // Cancelled with Escape: no file, nothing to say.
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.automaticallyDetectsLanguage = true
                try? VNImageRequestHandler(url: file).perform([request])
                try? FileManager.default.removeItem(at: file)
                let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                DispatchQueue.main.async {
                    guard !text.isEmpty else {
                        return say(Loc.string("No text found.", comment: "Shown after reading text from the screen found none."))
                    }
                    copy(text)
                    say(Loc.string("Text copied", comment: "Shown after the text of a part of the screen was copied."))
                }
            }
        }
    }

    private static func pickColor(say: @escaping (String) -> Void) {
        NSColorSampler().show { color in
            guard let color = color?.usingColorSpace(.sRGB) else { return }
            let hex = String(format: "#%02X%02X%02X", Int((color.redComponent * 255).rounded()),
                             Int((color.greenComponent * 255).rounded()), Int((color.blueComponent * 255).rounded()))
            copy(hex)
            say(hex)
        }
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
