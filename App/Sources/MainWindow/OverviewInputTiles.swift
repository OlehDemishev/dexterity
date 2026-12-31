import SwiftUI
import DexterityCore

/// The tiles of the input features (#180).
struct TrackpadTile: View {
    @ObservedObject var overview: OverviewModel
    @EnvironmentObject var model: AppModel

    var body: some View {
        SmallTrackpad(summary: overview.trackpad, scale: 1.4, leftLevel: overview.trackpad.leftLevel,
                      rightLevel: overview.trackpad.rightLevel, fills: true, showsFingers: true)
            .tilePicture()
        TileFoot(foot)
    }

    private var foot: Text {
        if model.status.trackpadDevices == 0 {
            return Text("No trackpad is connected.", comment: "Overview, Trackpad tile: at its foot.")
        }
        return Text("\(overview.trackpad.rules) gesture rules on", comment: "Overview, Trackpad tile: how many rules for gestures are switched on. Plural.")
    }
}

/// A strip at an edge only if a rule slides there, fingers only if a gesture rule is on. Decoration: the foot says the number.
struct SmallTrackpad: View {
    let summary: OverviewModel.Trackpad
    /// Larger in the section Trackpad than in the tile.
    var scale: CGFloat = 1
    /// An edge without a rule is outlined: the section's drawing shows where both edges are.
    var outlinesEmptyEdges = false
    /// The level each edge changes, shown by its sign beside the strip.
    var leftLevel: SystemLevel?
    var rightLevel: SystemLevel?
    /// Takes the height that is there (the Overview's large tile), not a fixed one.
    var fills = false
    /// Fingers are drawn even with no gesture rule on (then quieter).
    var showsFingers = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11 * scale).fill(Look.field)
            HStack(spacing: 6 * scale) {
                strip(summary.leftEdge)
                sign(leftLevel)
                Spacer()
                sign(rightLevel)
                strip(summary.rightEdge)
            }
            .padding(5 * scale)
            if summary.rules > 0 || showsFingers {
                VStack(spacing: 8 * scale) {
                    if fills {
                        Image(systemName: "chevron.compact.up")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(Look.quiet)
                    }
                    HStack(alignment: .top, spacing: 16 * scale) {
                        dot(10)
                        dot(0)
                        dot(6)
                    }
                }
                .opacity(summary.rules > 0 ? 1 : 0.35)
            }
        }
        .frame(height: fills ? nil : 92 * scale)
        .frame(minHeight: fills ? 100 : nil, maxHeight: fills ? .infinity : nil)
        .lookOutline(radius: 11 * scale, line: Look.strongLine)
        .accessibilityHidden(true)
    }

    private func strip(_ lit: Bool) -> some View {
        RoundedRectangle(cornerRadius: 5 * scale)
            .fill(lit ? Look.accentFill : Color.clear)
            .overlay {
                if outlinesEmptyEdges, !lit {
                    RoundedRectangle(cornerRadius: 5 * scale).strokeBorder(Look.quiet, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .frame(width: 12 * scale)
    }

    @ViewBuilder private func sign(_ level: SystemLevel?) -> some View {
        if let level {
            Image(systemName: level == .volume ? "speaker.wave.2.fill" : "sun.max.fill")
                .font(.system(size: 12 * scale))
                .foregroundStyle(Look.text)
        }
    }

    private func dot(_ offset: CGFloat) -> some View {
        Circle().fill(Look.dot).frame(width: 16 * scale, height: 16 * scale).padding(.top, offset * scale)
    }
}

struct KeyboardTile: View {
    @ObservedObject var overview: OverviewModel

    var body: some View {
        let keyboard = overview.keyboard
        MiniKeyboard(lit: keyboard?.changed ?? [])
            .tilePicture()
        // Not read yet: nothing is said about the keys.
        TileFoot(foot(keyboard))
            .help(Text(verbatim: (keyboard?.lines ?? []).map { "\($0.key): \($0.role)" }.joined(separator: "\n")))
    }

    private func foot(_ keyboard: OverviewModel.Keyboard?) -> Text? {
        guard let keyboard else { return nil }
        if keyboard.count == 0 { return Text("Nothing is set up yet.", comment: "Overview: a feature that is on but has nothing to do.") }
        return Text("\(keyboard.count) keys set up", comment: "Overview, Keyboard tile: how many keys do something else than usual. Plural.")
    }
}

/// What is on of the layouts, never the name of one (ADR-0055).
struct LayoutsTile: View {
    @ObservedObject var model: LayoutSettingsModel

    var body: some View {
        let settings = model.settings
        LayoutBadges(lit: !settings.apps.isEmpty ? min(3, settings.apps.count) : settings.remember || settings.otherApps != nil ? 2 : 0,
                     label: settings.labelPlace != .off)
            .tilePicture()
        TileFoot(foot(settings))
    }

    /// One line: the most telling of what is on.
    private func foot(_ settings: LayoutModuleSettings) -> Text {
        if !settings.apps.isEmpty {
            return Text("For \(settings.apps.count) apps", comment: "Overview, Keyboard layouts tile: for how many apps a layout is chosen. Plural.")
        }
        if settings.remember { return Text("Each app keeps its last layout", comment: "Overview, Keyboard layouts tile.") }
        if settings.otherApps != nil {
            return Text("Other apps get one set layout", comment: "Overview, Keyboard layouts tile: every app that is not in the list gets the same layout.")
        }
        if settings.labelPlace != .off { return Text("A label shows the layout after a change", comment: "Overview, Keyboard layouts tile.") }
        return Text("Nothing is set up yet.", comment: "Overview: a feature that is on but has nothing to do.")
    }
}

struct MenuShortcutsTile: View {
    @ObservedObject var model: MenuShortcutsModel

    var body: some View {
        if model.state.enabled, !model.state.keyboardRunning { KeyboardOffWarning() }
        TileLine(Text("Hold Command to see the shortcuts of the app in front.", comment: "Overview, Menu shortcuts tile. Command is the ⌘ key."))
        TileFoot(model.settings.exceptions.isEmpty ? nil : Text("Not by holding in \(model.settings.exceptions.count) apps", comment: "Overview, Menu shortcuts tile: in how many apps holding Command does nothing. Plural."))
    }
}

struct SnippetsTile: View {
    @ObservedObject var overview: OverviewModel
    @EnvironmentObject var model: AppModel
    @Environment(\.tileState) private var tile

    /// The keyboard module reads the abbreviations.
    private var keyboardRuns: Bool { model.modules.first { $0.id == "keyboard" }?.running ?? true }

    var body: some View {
        let snippets = overview.snippets
        if let snippets, snippets.count > 0, !keyboardRuns { KeyboardOffWarning() }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(snippets?.lines ?? []) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    LookKeyCap(text: line.abbreviation,
                               color: Look.style.choice == .graphite ? nil : Look.tileDot(tile.hue))
                    Text(verbatim: line.name).font(Look.textFont).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            if snippets?.lines.isEmpty ?? true { EmptySnippetLines() }
        }
        .tilePicture()
        TileFoot(foot(snippets))
    }

    private func foot(_ snippets: OverviewModel.Snippets?) -> Text? {
        guard let snippets else { return nil }
        if snippets.count == 0 {
            return Text("Texts that are inserted when you type their abbreviation.", comment: "Tooltip of the Snippets button in the Rules window.")
        }
        return Text("\(snippets.count) snippets", comment: "Overview, Snippets tile: how many snippets there are. Plural.")
    }
}
