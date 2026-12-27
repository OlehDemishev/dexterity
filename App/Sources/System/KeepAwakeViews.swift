import SwiftUI
import DexterityCore

/// Settings → System: the parts of macOS itself that Dexterity helps with. One group of sections per module; the next ones go here.
struct SystemTab: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var apps = InstalledApps()

    var body: some View {
        Form {
            KeepAwakeSettingsSections(model: model.keepAwake)
            MacLoadSettingsSections(model: model.macLoad)
            QuickActionsSettingsSections(model: model.quickActions)
        }
        .formStyle(.grouped)
        .environmentObject(apps)
        .onAppear {
            model.keepAwake.load()
            model.quickActions.load()
            apps.scan(extraBundleIDs: model.keepAwake.settings.whileApps)
            model.macLoad.load()
            model.macLoad.refreshPermission()
        }
        // Back from System Settings, where notifications may have been allowed or refused.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.macLoad.refreshPermission()
        }
    }
}

struct KeepAwakeSettingsSections: View {
    @ObservedObject var model: KeepAwakeModel
    @EnvironmentObject var apps: InstalledApps
    @State private var showPicker = false

    private var settings: KeepAwakeSettings { model.settings }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.state.enabled }, set: { model.setEnabled($0) })) {
                Text("Keep the Mac from going to sleep", comment: "Settings → System: switch of the module “Keep Awake”.")
                Text("Adds “Keep Awake” to Dexterity’s menu, with 15 minutes, 1 hour, 2 hours or until you switch it off. Dexterity’s Pause does not end it, and closing the lid still puts the Mac to sleep.", comment: "Settings → System → Keep Awake: under the module's switch. “Pause” is the button in Dexterity's menu.")
            }
        } header: {
            Text("Keep Awake", comment: "The name of the feature that stops the Mac from going to sleep by itself: heading in the menu and in Settings.")
        }
        Section {
            Toggle(isOn: Binding(get: { settings.whileOnPower }, set: { on in model.change { $0.whileOnPower = on } })) {
                Text("While the Mac is on power", comment: "Settings → System → Keep Awake: switch of a rule. On power: plugged in.")
                if !model.state.hasBattery {
                    Text("This Mac has no battery, so it is always on power: with this on, it never goes to sleep by itself.", comment: "Settings → System → Keep Awake: under the rule “While the Mac is on power”, on a desktop Mac.")
                }
            }
            Toggle(isOn: Binding(get: { settings.whileExternalDisplay }, set: { on in model.change { $0.whileExternalDisplay = on } })) {
                Text("While an external display is connected", comment: "Settings → System → Keep Awake: switch of a rule.")
                Text("Any display that is not the Mac’s own. On a Mac without a built-in display, every display counts.", comment: "Settings → System → Keep Awake: under the rule about an external display.")
            }
        } header: {
            Text("Keep awake by itself", comment: "Settings → System → Keep Awake: heading of the rules that hold the Mac awake without a click.")
        }
        // Without the module they would do nothing.
        .disabled(!model.state.enabled)
        Section {
            ForEach(settings.whileApps, id: \.self) { bundleID in
                HStack {
                    AppLabel(bundleID: bundleID)
                    Spacer()
                    Button {
                        model.change { $0.whileApps.removeAll { $0 == bundleID } }
                    } label: {
                        Label("Remove \(apps.catalog.displayName(for: bundleID))", systemImage: "minus.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove")
                }
            }
            Button("Add App…") { showPicker = true }
                .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                    AppPicker(excluding: Set(settings.whileApps)) { bundleID in
                        model.addApp(bundleID)
                        showPicker = false
                    }
                    .environmentObject(apps)
                }
        } header: {
            Text("While these apps are running", comment: "Settings → System → Keep Awake: heading of the list of apps that hold the Mac awake while they run.")
        }
        .disabled(!model.state.enabled)
        Section {
            Toggle(isOn: Binding(get: { settings.keepDisplayOn }, set: { on in model.change { $0.keepDisplayOn = on } })) {
                Text("Keep the display on too", comment: "Keep Awake: switch. Without it only the Mac stays awake and the display still turns off.")
                Text("Without this only the Mac stays awake, and its display still turns off.", comment: "Settings → System → Keep Awake: under “Keep the display on too”.")
            }
        }
        .disabled(!model.state.enabled)
    }
}
