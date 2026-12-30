import SwiftUI
import DexterityCore

/// Which edge can work on this Mac (#65): what each edge's rule changes, and whether macOS lets it.
struct EdgeSlidersSection: View {
    @ObservedObject var section: TrackpadSectionModel
    @EnvironmentObject var model: AppModel

    var body: some View {
        SettingsCard(title: Text("Edge sliders")) {
            ForEach(TrackpadEdge.allCases, id: \.self) { edge in
                row(edge)
            }
            Text("Put one finger on the very edge of the trackpad and slide it up or down. Turn the edges on, or choose what they change, in the section Rules.", comment: "Trackpad section → Edge sliders: how to use them. Rules is the name of a section in the window's sidebar.")
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
            Button {
                model.mainWindow.showTrackpadRules()
            } label: {
                Text("Show Rules", comment: "Trackpad section: button that shows the rules for trackpad gestures in the section Rules of the same window.")
            }
        }
    }

    @ViewBuilder private func row(_ edge: TrackpadEdge) -> some View {
        let level = TrackpadSectionModel.rule(for: edge, in: model.rules)?.followedLevel
        VStack(alignment: .leading, spacing: 3) {
            LabeledContent(edge == .left ? String(localized: "Left edge", comment: "Trackpad section → Edge sliders: the row of the trackpad's left edge.") : String(localized: "Right edge", comment: "Trackpad section → Edge sliders: the row of the trackpad's right edge.")) {
                if let level {
                    Text(level.title)
                } else {
                    Text("Off", comment: "Trackpad section → Edge sliders: no rule for this edge is on.")
                        .foregroundStyle(.secondary)
                }
            }
            // Under both, so that a long note does not stand in a narrow column at the right.
            if let level {
                state(of: level)
                    .font(Look.noteFont)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func state(of level: SystemLevel) -> some View {
        let info = section.levels.first { $0.level == level }
        if let reason = info?.unavailable {
            WarningLabel(reason.message)
                // A form row writes its value in grey.
                .foregroundStyle(Color.primary)
        } else if let app = info?.pressesKeysFor {
            Text("\(app) changes the brightness of this display; the slide presses the brightness keys for it.", comment: "Trackpad section → Edge sliders: macOS cannot change the display's brightness, but another app does when the brightness keys are pressed, so the edge slide presses those keys. The value is the app's name, e.g. BetterDisplay.")
                .foregroundStyle(.secondary)
        } else if info != nil {
            Text("Works on this Mac.", comment: "Trackpad section → Edge sliders: macOS can change this level here.")
                .foregroundStyle(.secondary)
        }
    }
}
