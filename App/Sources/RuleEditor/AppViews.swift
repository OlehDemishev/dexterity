import SwiftUI
import DexterityCore

/// "In": any app, only in some apps, or any app except some. Shows names and icons, stores bundle IDs.
struct AppScopeEditor: View {
    @EnvironmentObject var apps: InstalledApps
    let ruleID: UUID
    @Binding var draft: RuleDraft

    @State private var showPicker = false

    var body: some View {
        ChipsLayout(spacing: 8) {
            Picker("Works in", selection: $draft.scope) {
                ForEach(AppScopeMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .labelsHidden()
            .fixedSize()
            .frame(minHeight: 28)

            if draft.scope != .anyApp {
                ForEach(draft.apps, id: \.self) { bundleID in
                    HStack(spacing: 6) {
                        AppLabel(bundleID: bundleID)
                        Button {
                            draft.removeApp(bundleID)
                        } label: {
                            Label("Remove \(apps.catalog.displayName(for: bundleID))", systemImage: "xmark")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .help("Remove")
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .lookCard(fill: Look.field, line: Look.strongLine, radius: 7)
                }
                Button("Add App…") { showPicker = true }
                    .buttonStyle(LookButtonStyle())
                    .scaledPopover(isPresented: $showPicker, arrowEdge: .bottom) {
                        AppPicker(excluding: Set(draft.apps)) { bundleID in
                            draft.addApp(bundleID)
                            showPicker = false
                        }
                    }
            }
        }
    }
}

/// An app's icon and name; the bundle ID, marked "not installed", when the app is not on this Mac.
struct AppLabel: View {
    @EnvironmentObject var apps: InstalledApps
    let bundleID: String

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: apps.icon(for: bundleID))
                .resizable()
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
            if let app = apps.catalog.app(bundleID: bundleID) {
                Text(app.name)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text(bundleID)
                    (apps.isScanning ? Text("Looking for the app…") : Text("Not installed"))
                        .font(Look.noteFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// A searchable list of installed apps. Return picks the first match; a bundle ID can be typed too.
struct AppPicker: View {
    @EnvironmentObject var apps: InstalledApps
    let excluding: Set<String>
    let pick: (String) -> Void

    @State private var query = ""

    var body: some View {
        AppPickerContent(apps: apps, excluding: excluding, query: $query, pick: pick)
    }
}

private struct AppPickerContent: View {
    @ObservedObject var apps: InstalledApps
    let excluding: Set<String>
    @Binding var query: String
    let pick: (String) -> Void

    /// A typed bundle ID ("com.example.app") that is not in the list can still be added.
    private var typedBundleID: String? {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.contains("."), !text.contains(" "), !apps.catalog.isInstalled(text),
              !excluding.contains(where: { $0.caseInsensitiveCompare(text) == .orderedSame }) else { return nil }
        return text
    }

    var body: some View {
        let results = apps.catalog.search(query, excluding: excluding)
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search apps", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if let first = results.first { pick(first.bundleID) } else if let typedBundleID { pick(typedBundleID) }
                }

            if apps.isScanning {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Finding apps…").foregroundStyle(.secondary)
                }
            }

            List {
                if let typedBundleID {
                    Button {
                        pick(typedBundleID)
                    } label: {
                        Label("Add “\(typedBundleID)”", systemImage: "plus.app")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                ForEach(results) { app in
                    Button {
                        pick(app.bundleID)
                    } label: {
                        HStack(spacing: 6) {
                            Image(nsImage: apps.icon(for: app.bundleID))
                                .resizable()
                                .frame(width: 18, height: 18)
                                .accessibilityHidden(true)
                            Text(app.name)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(app.bundleID)
                }
            }
            .listStyle(.inset)
        }
        .padding(10)
        .frame(width: 320, height: 400)
    }
}
