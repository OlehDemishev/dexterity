import SwiftUI
import DexterityCore

/// The part of the menu that is there while the module "Keep Awake" is on.
struct KeepAwakeMenuSection: View {
    @ObservedObject var model: KeepAwakeModel
    @ObservedObject var apps: InstalledApps

    private var state: KeepAwakeState { model.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label {
                    Text("Keep Awake", comment: "The name of the feature that stops the Mac from going to sleep by itself: heading in the menu and in Settings.")
                } icon: {
                    Image(systemName: state.holds ? "cup.and.saucer.fill" : "cup.and.saucer")
                }
                Spacer()
                Toggle(isOn: Binding(get: { state.hold != nil }, set: { $0 ? model.hold(.untilOff) : model.release() })) {
                    Text("Keep Awake", comment: "The name of the feature that stops the Mac from going to sleep by itself: heading in the menu and in Settings.")
                }
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(Text("Keep the Mac awake until you switch this off", comment: "Help tag of the switch of Keep Awake in the menu."))
            }
            // Recounted only while the menu is on screen.
            TimelineView(.periodic(from: .now, by: 15)) { context in
                Text(verbatim: KeepAwakeModel.line(state, now: context.date, appName: { apps.catalog.displayName(for: $0) }))
                    .font(.caption)
                    .foregroundStyle(state.reason == nil ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if state.holds, state.displayRefused {
                WarningLabel(String(localized: "macOS refused to keep the display on.", comment: "Menu, Keep Awake: the Mac is held awake, but its display is not."))
                    .font(.caption)
            }
            HStack(spacing: 6) {
                Button { model.hold(.quarterHour) } label: {
                    Text("15 min", comment: "Menu, Keep Awake: button that keeps the Mac awake for 15 minutes.")
                }
                Button { model.hold(.hour) } label: {
                    Text("1 h", comment: "Menu, Keep Awake: button that keeps the Mac awake for 1 hour.")
                }
                Button { model.hold(.twoHours) } label: {
                    Text("2 h", comment: "Menu, Keep Awake: button that keeps the Mac awake for 2 hours.")
                }
            }
            .controlSize(.small)
            Toggle(isOn: Binding(get: { state.settings.keepDisplayOn }, set: { on in model.change { $0.keepDisplayOn = on } })) {
                Text("Keep the display on too", comment: "Keep Awake: switch. Without it only the Mac stays awake and the display still turns off.")
            }
            .font(.caption)
        }
        .onAppear {
            model.load()
            // A chosen app is named, not shown as its id: the apps are read once, if the Rules window has not read them yet.
            let chosen = model.settings.whileApps
            if chosen.isEmpty { return }
            if apps.catalog.apps.isEmpty { apps.scan(extraBundleIDs: chosen) } else { apps.resolve(chosen) }
        }
    }
}

/// Settings → System: the parts of macOS itself that Dexterity helps with. One group of sections per module; the next ones go here.
struct SystemTab: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var apps = InstalledApps()

    var body: some View {
        Form {
            KeepAwakeSettingsSections(model: model.keepAwake)
        }
        .formStyle(.grouped)
        .environmentObject(apps)
        .onAppear {
            model.keepAwake.load()
            apps.scan(extraBundleIDs: model.keepAwake.settings.whileApps)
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
                Text("Adds “Keep Awake” to Dexterity’s menu, with 15 minutes, 1 hour, 2 hours or until you switch it off. Dexterity’s Pause does not end it, and closing the lid still puts the Mac to sleep.", comment: "Settings → System → Keep Awake: under the module's switch. “Pause” is the switch in Dexterity's menu.")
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
