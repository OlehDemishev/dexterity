import SwiftUI
import DexterityCore

/// One tile: symbol, title (a button to the feature's place), the module's switch, what it does now and a quiet foot line.
struct OverviewTileView: View {
    let tile: OverviewTile
    @ObservedObject var overview: OverviewModel
    @EnvironmentObject var model: AppModel

    private var module: ModuleInfo? { model.modules.first { $0.id == tile.moduleID } }
    private var isOff: Bool { module.map { !$0.enabled } ?? false }

    var body: some View {
        let title = tile.title(modules: model.modules)
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Image(systemName: tile.symbol)
                    .foregroundStyle(Look.accentText)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                TileTitle(tile: tile, title: title)
                Spacer(minLength: 0)
                if let module {
                    Toggle(isOn: Binding(get: { module.enabled }, set: { overview.setEnabled(tile, $0) })) {
                        Text(verbatim: title)
                    }
                    .toggleStyle(LookSwitchStyle())
                }
            }
            // As high as the switch, so that a title without one stands level with its neighbours.
            .frame(minHeight: 20)
            if let module, module.enabled, !module.running {
                ModuleWarning(module: module)
            }
            if isOff {
                tile.about?
                    .font(.system(size: 13))
                    .foregroundStyle(Look.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else {
                content
            }
        }
        .foregroundStyle(Look.mid)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(minHeight: 150)
        .lookCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: title))
    }

    @ViewBuilder private var content: some View {
        switch tile {
        case .trackpad: TrackpadTile(overview: overview)
        case .keyboard: KeyboardTile(overview: overview)
        case .layouts: LayoutsTile(model: model.layoutSettings)
        case .snippets: SnippetsTile(overview: overview)
        case .keepAwake: KeepAwakeTile(model: model.keepAwake, apps: model.editor.apps, overview: overview)
        case .macLoad: MacLoadTile(overview: overview)
        case .quickActions: QuickActionsTile(model: model.quickActions)
        case .protection: ProtectionTile(overview: overview, protection: model.quitProtection, cleaning: model.cleaning)
        case .shortcuts: ShortcutsTile(overview: overview)
        case .windows, .other:
            if tile == .windows { tile.about.map { TileLine($0) } }
            Spacer(minLength: 0)
        }
    }
}

private struct TileTitle: View {
    let tile: OverviewTile
    let title: String
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var hovering = false

    var body: some View {
        if let destination = tile.destination {
            Button { open(destination) } label: {
                name.underline(hovering)
            }
            .buttonStyle(.plain)
            .focusable()
            .onKeyPress(.return) { open(destination); return .handled }
            .onKeyPress(.space) { open(destination); return .handled }
            .onHover { hovering = $0 }
            .help(help(destination))
        } else {
            name
        }
    }

    private var name: some View {
        Text(verbatim: title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Look.text)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
    }

    private func help(_ destination: MainSection.Destination) -> Text {
        switch destination {
        case .here(.rules): return Text("Shows the rules", comment: "Overview: tooltip of a tile's title that leads to the rules.")
        case .here, .keyboard, .trackpad: return Text("Opens its settings", comment: "Overview: tooltip of a tile's title that leads to the feature's settings.")
        case .window: return Text("Opens another window", comment: "Read by VoiceOver for an entry of the sidebar that is still a window of its own.")
        case .settings: return Text("Opens its settings", comment: "Overview: tooltip of a tile's title that leads to the feature's settings.")
        }
    }

    private func open(_ destination: MainSection.Destination) {
        switch model.mainWindow.follow(destination) {
        case nil, .here?, .keyboard?, .trackpad?: break
        case .window(let id)?: openWindow.front(id)
        case .settings(let tab)?:
            model.settingsTab = tab
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

/// A module that is on but does not run, in the words the list of modules had.
struct ModuleWarning: View {
    let module: ModuleInfo

    var body: some View {
        WarningLabel {
            if module.missingPermissions.isEmpty {
                Text("not running")
            } else {
                Text("needs \(Loc.list(module.missingPermissions.map(Self.permissionName)))")
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Look.text)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A permission's name as System Settings → Privacy & Security shows it. `raw` is `Permission.rawValue`.
    static func permissionName(_ raw: String) -> String {
        switch raw {
        case "accessibility": return AccessibilityPane.current.name
        case "inputMonitoring": return String(localized: "Input Monitoring", comment: "macOS privacy permission, as named in System Settings → Privacy & Security.")
        case "screenRecording": return String(localized: "Screen Recording", comment: "macOS privacy permission, as named in System Settings → Privacy & Security.")
        default: return raw
        }
    }
}

/// Under what the keyboard module carries out but has a tile of its own, while that module does not run.
struct KeyboardOffWarning: View {
    var body: some View {
        WarningLabel(String(localized: "The keyboard module is off or has no access, so nothing here works.", comment: "Overview, tiles Protection and Snippets: why nothing of the tile works."))
            .font(.system(size: 12))
            .foregroundStyle(Look.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A line of a tile's content.
struct TileLine: View {
    let text: Text

    init(_ text: Text) { self.text = text }

    var body: some View {
        text
            .font(.system(size: 13))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The quiet line at the foot of a tile, pushed down.
struct TileFoot: View {
    let text: Text?

    init(_ text: Text?) { self.text = text }

    var body: some View {
        Spacer(minLength: 0)
        if let text {
            text
                .font(.system(size: 12))
                .foregroundStyle(Look.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
