import SwiftUI
import DexterityCore

/// Mac load in Settings → System (#172).
struct MacLoadSettingsSections: View {
    @ObservedObject var model: MacLoadModel

    private var settings: MacLoadSettings { model.settings }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.state.enabled }, set: { model.setEnabled($0) })) {
                Text("Show how busy the Mac is", comment: "Settings → System: switch of the module “Mac load”.")
                Text("Adds “Mac” to Dexterity’s menu: processor, memory, graphics, disk, network, battery and the busiest apps. They are read every 2 seconds while the menu shows them, every 30 seconds for numbers in the menu bar or notifications, and otherwise not at all.", comment: "Settings → System → Mac load: under the module's switch. “Mac” is the name of a section of Dexterity's menu.")
            }
        } header: {
            Text("Mac load", comment: "Settings → System: heading of the feature that shows how busy the Mac is.")
        }
        Section {
            Toggle(isOn: Binding(get: { settings.menuBarProcessor }, set: { on in model.change { $0.menuBarProcessor = on } })) {
                Text("Processor", comment: "Menu, Mac: the processor's load.")
            }
            Toggle(isOn: Binding(get: { settings.menuBarMemory }, set: { on in model.change { $0.menuBarMemory = on } })) {
                Text("Memory", comment: "Menu, Mac: the memory in use. As Activity Monitor says it.")
            }
        } header: {
            Text("Numbers in the menu bar", comment: "Settings → System → Mac load: heading of the switches that put numbers beside Dexterity's menu bar icon.")
        }
        .disabled(!model.state.enabled)
        Section {
            Toggle(isOn: Binding(get: { settings.notifications }, set: { model.setNotifications($0) })) {
                Text("Notify me about the Mac’s load", comment: "Settings → System → Mac load: switch for notifications.")
                Text("Each event is told once, and again only after it has passed.", comment: "Settings → System → Mac load: under the switch for notifications.")
            }
            if model.permission == .denied {
                VStack(alignment: .leading, spacing: 6) {
                    WarningLabel {
                        Text("macOS does not allow Dexterity to send notifications, so none would arrive. Allow them in System Settings, then switch this on again.", comment: "Settings → System → Mac load: macOS refused the permission for notifications.")
                    }
                    Button {
                        if let url = MacLoadModel.notificationSettingsURL { NSWorkspace.shared.open(url) }
                    } label: {
                        Text("Open Notification Settings", comment: "Button: opens System Settings at Dexterity's notifications.")
                    }
                }
            }
            Group {
                kind(.processor, Text("Processor over \(MacLoadText.percent(MacAlerts.processorHigh)) for 5 minutes", comment: "Settings → System → Mac load: a kind of notification. The value is a percentage."))
                kind(.memory, Text("Memory critically short", comment: "Settings → System → Mac load: a kind of notification."))
                kind(.swap, Text("Large swap", comment: "Settings → System → Mac load: a kind of notification: macOS uses much disk space as extra memory."))
                kind(.battery, Text("Battery under \(MacLoadText.percent(Double(MacAlerts.batteryLow))) on battery power", comment: "Settings → System → Mac load: a kind of notification. The value is a percentage."))
                kind(.disk, Text("Low disk space", comment: "Settings → System → Mac load: a kind of notification."))
            }
            .disabled(!settings.notifications)
            // Not only for notifications: the menu marks the disk by it too.
            Stepper(value: Binding(get: { settings.diskLimitGB }, set: { value in model.change { $0.diskLimitGB = value } }),
                    in: MacLoadSettings.diskLimitRange) {
                Text("Low disk space means less than \(settings.diskLimitGB) GB free", comment: "Settings → System → Mac load: the limit for free disk space, in gigabytes; also marks the disk in the menu.")
            }
        } header: {
            Text("Notifications", comment: "Settings → System → Mac load: heading.")
        }
        .disabled(!model.state.enabled)
    }

    private func kind(_ kind: MacAlertKind, _ title: Text) -> some View {
        Toggle(isOn: Binding(get: { !settings.mutedKinds.contains(kind) }, set: { on in
            model.change { if on { $0.mutedKinds.remove(kind) } else { $0.mutedKinds.insert(kind) } }
        })) { title }
    }
}
