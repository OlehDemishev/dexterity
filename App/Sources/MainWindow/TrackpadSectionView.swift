import SwiftUI
import DexterityCore

/// The section Trackpad of the main window (#180, ADR-0064): the head with a chip for each page, and the chosen page. It was the
/// former tab Gestures.
struct TrackpadSectionView: View {
    @ObservedObject var section: TrackpadSectionModel

    var body: some View {
        VStack(spacing: 0) {
            SectionHead(title: MainSection.trackpad.title, pages: TrackpadPage.allCases, selected: section.page, name: { $0.title },
                        choose: { section.choose($0) }) { EmptyView() }
            page
                .toggleStyle(LookFormSwitchStyle())
                // Each page begins at its top, with its groups closed.
                .id(section.page)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(Look.accentFill)
    }

    @ViewBuilder private var page: some View {
        switch section.page {
        case .edges:
            CardPage {
                EdgePictureSection()
                TrackpadCheckSection()
            } trailing: {
                EdgeSlidersSection(section: section)
            }
        case .sensitivity:
            CardPage {
                SensitivityCards(kinds: [.taps, .swipes, .pinches, .rotations])
            } trailing: {
                SensitivityCards(kinds: [.holds, .following, .shapes])
                DoubleTapCard()
                SensitivityResetCard()
                ExactValuesSection()
            }
        case .palm:
            CardPage {
                PalmCard()
                ThreeFingerDragCard()
            } trailing: {
                HapticsCard()
            }
        }
    }
}

/// The trackpad with its two edges, drawn: a strip is lit where a rule slides.
private struct EdgePictureSection: View {
    @EnvironmentObject var model: AppModel

    private func level(_ edge: TrackpadEdge) -> SystemLevel? {
        TrackpadSectionModel.rule(for: edge, in: model.rules)?.followedLevel
    }

    var body: some View {
        let left = level(.left), right = level(.right)
        let off = String(localized: "Off", comment: "Trackpad section → Edge sliders: no rule for this edge is on.")
        SettingsCard(title: Text(verbatim: MainSection.trackpad.title)) {
            SmallTrackpad(summary: OverviewModel.Trackpad(rules: 0, leftEdge: left != nil, rightEdge: right != nil), scale: 2,
                          outlinesEmptyEdges: true, leftLevel: left, rightLevel: right)
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .accessibilityElement()
                .accessibilityLabel(Text("Trackpad. Left edge: \(left?.title ?? off). Right edge: \(right?.title ?? off).", comment: "Trackpad section: what VoiceOver says for the drawing of the trackpad. Each value is what sliding along that edge changes (volume, brightness), or Off."))
        }
    }
}

/// How many devices there are, the last gesture, and the ways to see what Dexterity reads.
private struct TrackpadCheckSection: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        SettingsCard(title: Text("Check")) {
            TouchDevicesText()
            Text("Last gesture: \(model.status.lastEvent)")
                .fixedSize(horizontal: false, vertical: true)
            Text("The Touch Visualizer shows your fingers live and says what Dexterity recognized, or why a gesture did not work. It can also record touches.", comment: "Trackpad section → Check: what the Touch Visualizer is for.")
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
            ChipsLayout(spacing: 8) {
                Button("Open Touch Visualizer…") { openWindow.front(TouchVisualizerWindow.id) }
                Button {
                    model.toggleRecording()
                } label: {
                    model.status.recordingTouches ? Text("Stop recording") : Text("Record touches")
                }
                .help(Text("Saves finger positions to a file, for a problem report", comment: "Menu, Touches section: what recording touches is for."))
            }
        }
    }
}
