import AppKit
import Combine
import Sparkle
import SwiftUI
import DexterityCore
import DexterityEngine

/// Sparkle updates (#9, ADR-0014, ADR-0032). The only file that imports Sparkle; the decisions it relies on
/// (channel, feed URL, "may the updater run?") are in DexterityCore's `UpdateConfiguration` and tested there.
///
/// Updating is a UI-only feature: it is not a `Command`, so no url, http or mcp transport can reach it.
/// Main actor: Sparkle's updater, controller and `SPUUpdaterDelegate` are main-actor types, and Sparkle
/// calls every delegate on the main thread.
@MainActor
final class UpdaterModel: NSObject, ObservableObject {
    /// Why updates are off, or `.ready`.
    @Published private(set) var availability: UpdaterAvailability
    /// Sparkle can start a check now (false while a check or an update is in progress).
    @Published private(set) var canCheckForUpdates = false
    /// A background check found an update while Dexterity was not in front. Shown in the menu instead of
    /// a window that would steal focus (Sparkle's "gentle reminders").
    @Published private(set) var updateWaiting = false
    @Published private(set) var automaticallyChecks = false
    @Published private(set) var channel: UpdateChannel

    #if DEBUG
    /// Shows a waiting update, for the pictures of `AppCheck --render`. Never in the shipped app.
    func showWaitingForRender() { updateWaiting = true }
    #endif

    private var controller: SPUStandardUpdaterController?
    private var observers: Set<AnyCancellable> = []

    private static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    override init() {
        let info = Bundle.main.infoDictionary ?? [:]
        let defaults = UserDefaults.standard
        let stored = defaults.string(forKey: UpdateConfiguration.channelDefaultsKey)
        let buildChannel = info[UpdateConfiguration.buildChannelInfoKey] as? String
        channel = UpdateConfiguration.channel(stored: stored, buildChannel: buildChannel)
        availability = UpdateConfiguration.availability(
            publicKey: info[UpdateConfiguration.publicKeyInfoKey] as? String,
            isDebugBuild: Self.isDebugBuild
        )
        super.init()

        // Debug builds share the bundle id (and so the defaults) with releases: they write nothing.
        guard availability.isReady else { return }
        if UpdateConfiguration.shouldRemember(stored: stored) {
            defaults.set(channel.rawValue, forKey: UpdateConfiguration.channelDefaultsKey)
        }

        // Not started by the controller: a misconfigured Sparkle would show an alert at launch.
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        do {
            try controller.updater.start()
        } catch {
            dexLog("Dexterity: updater did not start: \(error.localizedDescription)")
            availability = .failedToStart(error.localizedDescription)
            self.controller = nil
            return
        }
        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canCheckForUpdates = $0 }
            .store(in: &observers)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.automaticallyChecks = $0 }
            .store(in: &observers)
    }

    /// "Check for Updates…": brings Dexterity (a menu bar app) to the front so Sparkle's window is visible.
    func checkForUpdates() {
        guard let controller else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    func setAutomaticallyChecks(_ on: Bool) {
        controller?.updater.automaticallyChecksForUpdates = on
    }

    /// Switching to Stable never installs an older version: Sparkle only offers versions newer than the
    /// running one, so a beta tester keeps the beta until a newer stable release comes out.
    func setChannel(_ newChannel: UpdateChannel) {
        guard availability.isReady else { return }
        channel = newChannel
        UserDefaults.standard.set(newChannel.rawValue, forKey: UpdateConfiguration.channelDefaultsKey)
    }
}

// MARK: - Sparkle delegates

extension UpdaterModel: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? {
        UpdateConfiguration.feedURL.absoluteString
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        channel.sparkleChannels
    }
}

// `SPUStandardUserDriverDelegate` is not annotated for the main actor, but SPUStandardUserDriver (a main-actor
// type) calls it on the main thread only; `assumeIsolated` traps if that ever changes instead of racing.
extension UpdaterModel: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// A scheduled check shows Sparkle's window only if Dexterity is already in front; otherwise the menu
    /// shows "Update available" and the window appears when the user asks for it.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        let userInitiated = state.userInitiated
        MainActor.assumeIsolated {
            if !handleShowingUpdate && !userInitiated {
                updateWaiting = true
            }
        }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated { updateWaiting = false }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { updateWaiting = false }
    }
}

// MARK: - Views

/// The update items of the menu's "More": the command, with its reason below it while it is off.
struct UpdatesMenuItems: View {
    @EnvironmentObject var updater: UpdaterModel

    var body: some View {
        Button {
            updater.checkForUpdates()
        } label: {
            updater.updateWaiting ? Text("Install Update…") : Text("Check for Updates…")
        }
        .disabled(!updater.availability.isReady || !updater.canCheckForUpdates)
        .accessibilityHint(updater.availability.explanation.map { Text($0) } ?? Text("Looks for a newer version of Dexterity."))
        // A failure is a warning row of the menu, with its whole text; a menu item does not wrap.
        if case .failedToStart = updater.availability {
            EmptyView()
        } else if let explanation = updater.availability.explanation {
            Text(explanation)
        }
    }
}

/// The "Updates" group of the section General.
struct UpdatesSettingsSection: View {
    @EnvironmentObject var updater: UpdaterModel

    var body: some View {
        let ready = updater.availability.isReady
        Section("Updates") {
            Toggle("Check for updates automatically", isOn: Binding(
                get: { updater.automaticallyChecks },
                set: { updater.setAutomaticallyChecks($0) }
            ))
            .disabled(!ready)
            Picker("Channel", selection: Binding(
                get: { updater.channel },
                set: { updater.setChannel($0) }
            )) {
                ForEach(UpdateChannel.allCases, id: \.self) { channel in
                    Text(channel.title).tag(channel)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!ready)
            .accessibilityHint(updater.channel.explanation)
            Text("\(updater.channel.explanation) Switching channels never installs an older version: you get the next newer release.")
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
            HStack {
                Button("Check Now") { updater.checkForUpdates() }
                    .disabled(!ready || !updater.canCheckForUpdates)
                if let explanation = updater.availability.explanation {
                    Text(explanation)
                        .font(Look.noteFont)
                        .foregroundStyle(.secondary)
                }
            }
            Text("A check downloads one small file from GitHub. GitHub sees your IP address and the Dexterity version; nothing else is sent.")
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
        }
    }
}
