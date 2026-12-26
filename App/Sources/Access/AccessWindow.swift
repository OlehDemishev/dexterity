import SwiftUI
import DexterityCore

/// Why Dexterity needs the permission, what macOS will say about it, and the steps of the macOS 27.3 pane with its own words
/// (#156). As tall as its text, so nothing is cut off in any language.
struct AccessWindow: View {
    static let id = "access"

    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let pane = AccessibilityPane.current.name
        VStack(alignment: .leading, spacing: 14) {
            Text("Allow Dexterity to work in every app", comment: "Heading of the window that leads through allowing Dexterity in System Settings.")
                .font(.title2.bold())
            paragraph(Text("Dexterity needs this to see shortcuts, press keys and move windows in every app. Without it, trackpad gestures are still recognized, but clicks, and actions that press keys or move windows, do not work.",
                           comment: "Permission window: why the permission is needed."))
            paragraph(Text("macOS will warn that an app with this access can read everything. That is true of any app with this access. On its own, Dexterity does not open or read what is inside your mail, messages, photos or web pages. To switch windows it reads their titles, only to show them. Keys you type that match no rule are never saved or sent.",
                           comment: "Permission window: what the access allows and what Dexterity does with it."))

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                step(1, Text("Click “Open System Settings” below. In the list “\(pane)”, click +.",
                             comment: "Permission window, step 1. The value is the name of the pane in System Settings → Privacy & Security. “Open System Settings” is the button below."))
                step(2, Text("Choose Dexterity: under “\(AccessibilityPaneControl.recentlyRequested.title)”, or with “\(AccessibilityPaneControl.chooseApp.title)”. If a file dialog opens at once, choose it there. “Show Dexterity in Finder” shows where it is.",
                             comment: "Permission window, step 2. The first two values are texts of the macOS menu behind +. “Show Dexterity in Finder” is a button below."))
                step(3, Text("Click “\(AccessibilityPaneControl.overrideProtections.title)”, not “\(AccessibilityPaneControl.chooseApps.title)”: Dexterity needs the keys in every app.",
                             comment: "Permission window, step 3. The values are the two buttons of a macOS sheet; the second is highlighted by macOS but is not enough."))
                step(4, Text("Confirm each item with OK, then click “\(AccessibilityPaneControl.allow.title)”. Enter your password if macOS asks.",
                             comment: "Permission window, step 4. The value is the last button of the macOS sheets."))
            }
            paragraph(Text("Is Dexterity in the list already, but does not work? Select it, click −, then add it again.",
                           comment: "Permission window: what to do if an earlier entry does not work. − is the button under the macOS list."))
                .foregroundStyle(.secondary)

            state

            HStack {
                Button("Open System Settings") { model.access.openSettings() }
                Button(String(localized: "Show Dexterity in Finder", comment: "Button of the permission window.")) { model.access.showInFinder() }
                Spacer()
                Button(String(localized: "Close", comment: "Button that closes the permission window.")) { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 540, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(WindowFinder { model.access.attach($0) })
        .onAppear { model.refreshStatus() }
    }

    @ViewBuilder private var state: some View {
        switch model.status.accessibility ?? (model.status.accessibilityGranted ? .all : .none) {
        case .none:
            Label {
                paragraph(Text("Waiting for access…", comment: "Permission window: the permission is not given yet."))
            } icon: {
                Image(systemName: "hourglass").accessibilityHidden(true)
            }
        case .someApps:
            WarningLabel {
                paragraph(Text("macOS allows only single apps so far, which is not enough. Remove Dexterity from the list with −, add it again and click “\(AccessibilityPaneControl.overrideProtections.title)”.",
                               comment: "Permission window: Dexterity was allowed for single apps only. The value is the button of the macOS sheet that is needed."))
            }
        case .all:
            Label {
                paragraph(Text("Done. Dexterity has access in every app.", comment: "Permission window: the permission is given."))
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
            }
        }
    }

    private func step(_ number: Int, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "\(Loc.integer(number)).").monospacedDigit()
            paragraph(text)
        }
    }

    private func paragraph(_ text: Text) -> some View {
        text.fixedSize(horizontal: false, vertical: true)
    }
}
