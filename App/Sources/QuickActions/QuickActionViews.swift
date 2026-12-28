import SwiftUI
import DexterityCore

/// The card's place in the menu: empty while the module is off.
struct QuickActionsSlot: View {
    @ObservedObject var model: QuickActionsModel

    var body: some View {
        if model.state.enabled {
            QuickActionsCard(model: model)
                .onAppear { model.load() }
        }
    }
}

/// Quick actions in the menu (#172), there while the module is on: up to five equal buttons and what the last one had to say.
struct QuickActionsCard: View {
    @ObservedObject var model: QuickActionsModel
    @Environment(\.colorScheme) private var scheme

    private var shown: [QuickAction] { model.settings.shown }

    var body: some View {
        if !shown.isEmpty || model.state.notice != nil {
            VStack(alignment: .leading, spacing: 8) {
                Text("Quick actions", comment: "Heading of the card in the menu with buttons for Dark Mode, locking the screen, turning the display off, ejecting disks and emptying the Trash.")
                    .fontWeight(.semibold)
                    .accessibilityAddTraits(.isHeader)
                if !shown.isEmpty {
                    // Three to a row, two for four, so that every name has room; all buttons are equally wide.
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: Self.columns(shown.count)), spacing: 6) {
                        ForEach(shown, id: \.self) { button($0) }
                    }
                }
                if let notice = model.state.notice { line(notice) }
            }
            .menuCard()
        }
    }

    static func columns(_ count: Int) -> Int { count == 4 ? 2 : max(1, min(3, count)) }

    private func button(_ action: QuickAction) -> some View {
        let running = model.state.running.contains(action)
        let on = action == .darkMode && scheme == .dark
        return Button { model.perform(action) } label: {
            VStack(spacing: 3) {
                Image(systemName: action.symbol)
                    .frame(height: 17)
                    .accessibilityHidden(true)
                Group {
                    if running {
                        Text("Running…", comment: "Menu, quick actions: the name of a button while what it does is still going on. Keep it short.")
                    } else {
                        shortName(action)
                    }
                }
                .font(MenuLook.small)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            .foregroundStyle(on ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 3)
            .padding(.vertical, 6)
        }
        .buttonStyle(MenuButtonStyle(fill: on ? MenuLook.accentFill : Color.primary.opacity(0.08), overFill: on))
        .disabled(running)
        .help(Text(verbatim: action.title))
        .accessibilityLabel(Text(verbatim: action.title))
        .accessibilityValue(value(action, running: running, on: on))
    }

    private func value(_ action: QuickAction, running: Bool, on: Bool) -> Text {
        if running { return Text("Running…", comment: "Menu, quick actions: the name of a button while what it does is still going on. Keep it short.") }
        guard action == .darkMode else { return Text(verbatim: "") }
        return on ? Text("On") : Text("Off")
    }

    private func shortName(_ action: QuickAction) -> Text {
        switch action {
        case .darkMode: return Text("Dark Mode", comment: "Menu, quick actions: short name of the button that switches Dark Mode on or off. One word is best.")
        case .lockScreen: return Text("Lock", comment: "Menu, quick actions: short name of the button that locks the screen.")
        case .displayOff: return Text("Display", comment: "Menu, quick actions: short name of the button that turns the display off.")
        case .ejectDisks: return Text("Eject", comment: "Menu, quick actions: short name of the button that ejects disks. Use Finder's word.")
        case .emptyTrash: return Text("Trash", comment: "Menu, quick actions: short name of the button that empties the Trash. Use macOS's name for the Trash.")
        }
    }

    private func line(_ notice: QuickNotice) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Group {
                    if notice.isFailure {
                        WarningLabel(notice.text)
                    } else {
                        Text(verbatim: notice.text)
                    }
                }
                .font(MenuLook.small)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { model.dismissNotice() } label: {
                    Image(systemName: "xmark")
                        .font(MenuLook.small)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(MenuButtonStyle())
                .accessibilityLabel(Text("Dismiss"))
                .help(Text("Dismiss"))
            }
            if case .notAllowed = notice {
                Button {
                    AutomationSettings.open()
                } label: {
                    Text("Open System Settings")
                }
            }
        }
    }
}

/// System Settings → Privacy & Security → Automation.
enum AutomationSettings {
    static func open() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Settings → System: the switch of "Quick actions" and which buttons the menu shows.
struct QuickActionsSettingsSections: View {
    @ObservedObject var model: QuickActionsModel

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.state.enabled }, set: { model.setEnabled($0) })) {
                Text("Quick actions in the menu", comment: "Settings → System: switch of the module “Quick actions”.")
                Text("Adds buttons to Dexterity’s menu. The same actions work for gestures and keys without this. Switching Dark Mode and emptying the Trash need macOS’s permission under Automation, asked at the first use.", comment: "Settings → System → Quick actions: under the module's switch. Use macOS's names for Dark Mode, the Trash and Automation.")
            }
        } header: {
            Text("Quick actions", comment: "Heading of the card in the menu with buttons for Dark Mode, locking the screen, turning the display off, ejecting disks and emptying the Trash.")
        }
        Section {
            ForEach(QuickAction.allCases, id: \.self) { action in
                Toggle(isOn: Binding(get: { !model.settings.hidden.contains(action) }, set: { model.setShown(action, $0) })) {
                    Label { Text(verbatim: action.title) } icon: { Image(systemName: action.symbol) }
                }
            }
        } header: {
            Text("Buttons in the menu", comment: "Settings → System → Quick actions: heading of the switches that choose the buttons.")
        }
        .disabled(!model.state.enabled)
    }
}
