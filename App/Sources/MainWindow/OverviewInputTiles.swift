import SwiftUI
import DexterityCore

/// The tiles of the input features (#180).
struct TrackpadTile: View {
    @ObservedObject var overview: OverviewModel
    @EnvironmentObject var model: AppModel

    var body: some View {
        SmallTrackpad(summary: overview.trackpad)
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
            if summary.rules > 0 {
                HStack(alignment: .top, spacing: 16 * scale) {
                    dot(10)
                    dot(0)
                    dot(6)
                }
            }
        }
        .frame(height: 92 * scale)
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
                .font(.system(size: 11 * scale))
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
        if let keyboard = overview.keyboard, keyboard.count > 0 {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(keyboard.lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        LookKeyCap(text: line.key).fixedSize()
                        Text(verbatim: line.role).font(.system(size: 13)).lineLimit(2)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            TileFoot(Text("\(keyboard.count) keys set up", comment: "Overview, Keyboard tile: how many keys do something else than usual. Plural."))
        } else if overview.keyboard == nil {
            // Not read yet: nothing is said about the keys.
            TileFoot(nil)
        } else {
            TileLine(Text("No key is changed yet. In the Keyboard section you click a key and choose what it does.", comment: "Overview, Keyboard tile: when no key is set up."))
            TileFoot(nil)
        }
    }
}

/// What is on of the layouts, never the name of one (ADR-0055).
struct LayoutsTile: View {
    @ObservedObject var model: LayoutSettingsModel

    var body: some View {
        let settings = model.settings
        if !settings.apps.isEmpty {
            TileLine(Text("Chosen apps have their own layout", comment: "Overview, Keyboard layouts tile. A layout is what macOS calls an input source."))
        }
        if settings.remember {
            TileLine(Text("Each app keeps its last layout", comment: "Overview, Keyboard layouts tile."))
        }
        if settings.otherApps != nil {
            TileLine(Text("Other apps get one set layout", comment: "Overview, Keyboard layouts tile: every app that is not in the list gets the same layout."))
        }
        if settings.labelPlace != .off {
            TileLine(Text("A label shows the layout after a change", comment: "Overview, Keyboard layouts tile."))
        }
        if settings.apps.isEmpty, !settings.remember, settings.otherApps == nil, settings.labelPlace == .off {
            TileLine(Text("Nothing is set up yet.", comment: "Overview: a feature that is on but has nothing to do."))
        }
        TileFoot(settings.apps.isEmpty ? nil : Text("For \(settings.apps.count) apps", comment: "Overview, Keyboard layouts tile: for how many apps a layout is chosen. Plural."))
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

    /// The keyboard module reads the abbreviations.
    private var keyboardRuns: Bool { model.modules.first { $0.id == "keyboard" }?.running ?? true }

    var body: some View {
        if let snippets = overview.snippets {
            if snippets.count > 0, !keyboardRuns { KeyboardOffWarning() }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(snippets.lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        LookKeyCap(text: line.abbreviation)
                        Text(verbatim: line.name).font(.system(size: 13)).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if snippets.count == 0 {
                TileLine(Text("Texts that are inserted when you type their abbreviation.", comment: "Tooltip of the Snippets button in the Rules window."))
            }
            TileFoot(snippets.count == 0 ? nil : Text("\(snippets.count) snippets", comment: "Overview, Snippets tile: how many snippets there are. Plural."))
        } else {
            TileFoot(nil)
        }
    }
}
