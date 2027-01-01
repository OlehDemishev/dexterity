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
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                LookSymbol(symbol: tile.symbol, hue: tile.hue, plain: Look.accentText, side: 24)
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
            content
                .environment(\.tileState, TileState(isOff: isOff, about: tile.about, hue: tile.hue))
        }
        .foregroundStyle(Look.mid)
        .padding(.horizontal, Look.style.tilePadding.width)
        .padding(.vertical, Look.style.tilePadding.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .lookCard(fill: Look.card(tile.hue), line: Look.style.tileGrid ? .clear : Look.edge,
                  radius: Look.style.tileGrid ? 0 : Look.cardRadius)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: title))
    }

    @ViewBuilder private var content: some View {
        switch tile {
        case .trackpad: TrackpadTile(overview: overview)
        case .keyboard: KeyboardTile(overview: overview)
        case .layouts: LayoutsTile(model: model.layoutSettings)
        case .menuShortcuts: MenuShortcutsTile(model: model.menuShortcuts)
        case .snippets: SnippetsTile(overview: overview)
        case .keepAwake: KeepAwakeTile(model: model.keepAwake, apps: model.editor.apps, overview: overview)
        case .macLoad: MacLoadTile(overview: overview)
        case .fans:
            StripContent(foot: Text("Speeds and temperatures are on the page System → Fans.", comment: "Overview, Fans tile. Use the names of the section System and its page Fans.")) {
                // Still: nothing is read for this tile.
                SpinningFan(rpm: 0, size: 30, hub: Look.quiet).accessibilityHidden(true)
            }
        case .quickActions: QuickActionsTile(model: model.quickActions)
        case .protection: ProtectionTile(overview: overview, protection: model.quitProtection, cleaning: model.cleaning)
        case .shortcuts: ShortcutsTile(overview: overview)
        case .appVolume:
            StripContent(foot: tile.about) {
                Image(systemName: "speaker.wave.2")
                    .font(.system(size: 22))
                    .foregroundStyle(Look.quiet)
                    .accessibilityHidden(true)
            }
        case .microphone:
            StripContent(foot: tile.about) {
                Image(systemName: "mic.slash")
                    .font(.system(size: 22))
                    .foregroundStyle(Look.quiet)
                    .accessibilityHidden(true)
            }
        case .radialMenu:
            StripContent(foot: tile.about) {
                Image(systemName: "circle.grid.cross")
                    .font(.system(size: 22))
                    .foregroundStyle(Look.quiet)
                    .accessibilityHidden(true)
            }
        case .windows:
            StripContent(foot: tile.about) { WindowsDrawing() }
        case .mouse:
            StripContent(foot: tile.about) {
                Image(systemName: "computermouse")
                    .font(.system(size: 22))
                    .foregroundStyle(Look.quiet)
                    .accessibilityHidden(true)
            }
        case .other:
            StripContent(foot: nil) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 22))
                    .foregroundStyle(Look.quiet)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct TileTitle: View {
    let tile: OverviewTile
    let title: String
    @EnvironmentObject var model: AppModel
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
            .font(Look.cardTitleFont)
            .foregroundStyle(Look.text)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
    }

    private func help(_ destination: MainSection.Destination) -> Text {
        switch destination {
        case .here(.rules): return Text("Shows the rules", comment: "Overview: tooltip of a tile's title that leads to the rules.")
        case .here, .keyboard, .trackpad, .system: return Text("Opens its settings", comment: "Overview: tooltip of a tile's title that leads to the feature's settings.")
        }
    }

    private func open(_ destination: MainSection.Destination) {
        model.mainWindow.follow(destination)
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
            .font(Look.textFont)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The one quiet line at the foot of a tile. Off, it says what the feature does.
struct TileFoot: View {
    let text: Text?
    @Environment(\.tileState) private var tile

    init(_ text: Text?) { self.text = text }

    var body: some View {
        if let line = tile.isOff ? tile.about ?? text : text {
            line
                .lookNote()
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
