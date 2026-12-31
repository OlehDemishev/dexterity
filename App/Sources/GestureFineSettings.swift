import SwiftUI
import DexterityCore

extension AppModel {
    /// Every change of the trackpad's settings is the same command (`updateGestureSettings`).
    func changeGestures(_ edit: (inout GestureSettings) -> Void) {
        var settings = gestures
        edit(&settings)
        run(.updateGestureSettings(settings: settings))
    }
}

/// Section Trackpad → Sensitivity: how easy each kind of gesture is to make (five steps), one card a kind (#62, ADR-0047).
/// The steps are applied once, in the core.
struct SensitivityCards: View {
    let kinds: [SensitivityKind]
    @EnvironmentObject var model: AppModel

    var body: some View {
        ForEach(kinds, id: \.self) { kind in
            SensitivityRow(kind: kind,
                           step: Binding(get: { model.gestures.sensitivity[kind] },
                                         set: { value in model.changeGestures { $0.sensitivity[kind] = value } }))
        }
    }
}

struct SensitivityResetCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SettingsCard(title: Text(verbatim: TrackpadPage.sensitivity.title),
                     note: Text("More makes a gesture easier to make; Less makes it harder. Normal is how Dexterity worked before these steps existed.", comment: "Trackpad section → Sensitivity: what the steps mean.")) {
            Button {
                model.changeGestures { $0.sensitivity = GestureSensitivity() }
            } label: {
                Text("Reset to Normal", comment: "Trackpad section: button that puts every sensitivity step back to the middle one.")
            }
            .disabled(model.gestures.sensitivity.isNormal)
        }
    }
}

/// How long a double tap may pause.
struct DoubleTapCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SettingsCard(title: Text("Double tap", comment: "Trackpad section: heading of the double tap pause slider.")) {
            Slider(value: Binding(get: { model.gestures.doubleTapInterval },
                                  set: { value in model.changeGestures { $0.doubleTapInterval = value } }), in: 0.2...0.6) {
                Text("Longest pause between the two taps: \(model.gestures.doubleTapInterval, specifier: "%.2f") s",
                     comment: "Trackpad section: slider label for how long a double tap may pause between its taps. The value is in seconds.")
            }
            .accessibilityValue(Text("\(model.gestures.doubleTapInterval, specifier: "%.2f") s", comment: "Trackpad section: VoiceOver value of the double tap pause slider, in seconds."))
        }
    }
}

/// Section Trackpad → Palm and Haptics: what is left out as a palm.
struct PalmCard: View {
    @EnvironmentObject var model: AppModel

    private func change(_ edit: (inout GestureSettings) -> Void) { model.changeGestures(edit) }

    var body: some View {
        SettingsCard(title: Text("Palm rejection", comment: "Trackpad section: picker for leaving large contacts out of gestures."),
                     note: Text("A contact much bigger than a fingertip, such as a resting palm, is left out of gestures, so it does not count as another finger. Strong leaves out smaller ones too. Clicks still see every contact. The Touch Visualizer shows what was left out.", comment: "Trackpad section → Palm rejection: what it does and does not do.")) {
            Picker(selection: Binding(get: { model.gestures.palmRejection },
                                      set: { value in change { $0.palmRejection = value } })) {
                Text("Off", comment: "Trackpad section → Palm rejection: no contact is left out.").tag(PalmRejection.off)
                Text("Normal", comment: "Trackpad section → Palm rejection: a large contact is left out.").tag(PalmRejection.normal)
                Text("Strong", comment: "Trackpad section → Palm rejection: a smaller contact is left out too.").tag(PalmRejection.strong)
            } label: {
                Text("Palm rejection", comment: "Trackpad section: picker for leaving large contacts out of gestures.")
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
    }
}

/// When the trackpad taps back.
struct HapticsCard: View {
    @EnvironmentObject var model: AppModel

    private func change(_ edit: (inout GestureSettings) -> Void) { model.changeGestures(edit) }

    var body: some View {
        SettingsCard(title: Text("Haptic feedback", comment: "Trackpad section: picker for the trackpad tapping back."),
                     note: Text("The trackpad taps back when a rule ran, and with Rules and steps also for each window while switching windows and when a volume or brightness slide reaches its end. macOS plays it only while a finger rests on a Force Touch trackpad, so a gesture that fires as you lift your fingers may stay silent.", comment: "Trackpad section → Haptic feedback: what it does, and the limit macOS sets.")) {
            Picker(selection: Binding(get: { model.gestures.haptics },
                                      set: { value in change { $0.haptics = value } })) {
                Text("Off", comment: "Trackpad section → Haptic feedback: the trackpad never taps back.").tag(HapticFeedbackMode.off)
                Text("Rules", comment: "Trackpad section → Haptic feedback: a tap when a rule ran.").tag(HapticFeedbackMode.rules)
                Text("Rules and steps", comment: "Trackpad section → Haptic feedback: a tap when a rule ran, and for each window and at the end of a level.").tag(HapticFeedbackMode.rulesAndSteps)
            } label: {
                Text("Haptic feedback", comment: "Trackpad section: picker for the trackpad tapping back.")
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
    }
}

/// macOS's three-finger drag, read only.
struct ThreeFingerDragCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SettingsCard(title: Text("Three-finger drag", comment: "Trackpad section: the macOS setting of this name, shown read-only. Use the macOS name.")) {
            Text(threeFingerDragIsOn ? String(localized: "On", comment: "Trackpad section: a macOS setting is on.")
                                     : String(localized: "Off", comment: "Trackpad section: a macOS setting is off."))
                .font(.system(size: 13, weight: .semibold))
            Text("This is a macOS setting, and Dexterity never changes it. While it is on, three fingers moving are a drag in macOS, and Dexterity does not keep clicks back.", comment: "Trackpad section: why the three-finger drag row is read-only and what it does to Dexterity.")
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
            Button {
                if let url = URL(string: SystemSettingsPane.accessibility.urlString) { NSWorkspace.shared.open(url) }
            } label: {
                Text(SystemSettingsPane.accessibility.buttonTitle)
            }
            .help(SystemSettingsPane.accessibility.help)
        }
    }

    private var threeFingerDragIsOn: Bool {
        model.status.clicksWithoutTheButton?.contains(.threeFingerDrag) ?? false
    }
}

/// The raw numbers the steps work on, closed until asked for.
struct ExactValuesSection: View {
    @EnvironmentObject var model: AppModel

    private func binding(_ keyPath: WritableKeyPath<GestureSettings, Double>) -> Binding<Double> {
        Binding(get: { model.gestures[keyPath: keyPath] },
                set: { value in model.changeGestures { $0[keyPath: keyPath] = value } })
    }

    var body: some View {
        let g = model.gestures
        Group {
            DisclosureGroup {
                Slider(value: binding(\.tapMaxDuration), in: 0.1...0.6) {
                    Text("Max duration: \(g.tapMaxDuration, specifier: "%.2f") s")
                }
                Slider(value: binding(\.tapMaxMovement), in: 0.01...0.1) {
                    Text("Max movement: \(g.tapMaxMovement, specifier: "%.3f")")
                }
                Slider(value: binding(\.swipeMinDistance), in: 0.05...0.4) {
                    Text("Min swipe distance: \(g.swipeMinDistance, specifier: "%.2f")")
                }
                Slider(value: binding(\.pinchMinRatioChange), in: 0.1...0.8) {
                    Text("Pinch threshold: \(g.pinchMinRatioChange, specifier: "%.2f")")
                }
                Toggle("Invert Y axis (if up and down are swapped)", isOn: Binding(
                    get: { model.gestures.invertY },
                    set: { value in model.changeGestures { $0.invertY = value } }
                ))
                Text("The sensitivity steps above move these numbers a little for each kind of gesture; change them here only for an exact value.", comment: "Trackpad section → Exact Values: how the numbers relate to the sensitivity steps.")
                    .font(Look.noteFont)
                    .foregroundStyle(.secondary)
            } label: {
                Text("Exact Values", comment: "Trackpad section: collapsed group with the raw sliders (tap time and movement, swipe distance, pinch threshold).")
                    .font(Look.cardTitleFont)
            }
            .font(Look.textFont)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .lookCard()
        }
    }
}

/// One kind of gesture: its name, what More does, and five steps on a slider that snaps.
private struct SensitivityRow: View {
    let kind: SensitivityKind
    @Binding var step: Int

    var body: some View {
        SettingsCard(title: title, note: explanation) {
            Slider(value: Binding(get: { Double(step) }, set: { step = GestureSensitivity.step(from: $0) }),
                   in: -2...2, step: 1) {
                title
            } minimumValueLabel: {
                Text("Less", comment: "Trackpad section → Sensitivity: the left end of a slider, the gesture is harder to make.")
                    .foregroundStyle(Look.quiet)
            } maximumValueLabel: {
                Text("More", comment: "Trackpad section → Sensitivity: the right end of a slider, the gesture is easier to make.")
                    .foregroundStyle(Look.quiet)
            }
            .labelsHidden()
            .accessibilityValue(stepName)
            if kind == .pinches || kind == .rotations {
                Text("With two fingers the steps change only a little, because a two-finger scroll would be taken for it; with three to five fingers they go further.", comment: "Trackpad section → Sensitivity: under the rows for pinches and for rotations. Two-finger scrolling looks like a small pinch or rotation, so the recordings allow easier two-finger gestures only a little.")
                    .font(Look.noteFont)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var title: Text {
        switch kind {
        case .taps: return Text("Taps", comment: "Trackpad section → Sensitivity: the row for taps.")
        case .swipes: return Text("Swipes", comment: "Trackpad section → Sensitivity: the row for swipes.")
        case .pinches: return Text("Pinches and spreads", comment: "Trackpad section → Sensitivity: the row for pinches and spreads.")
        case .rotations: return Text("Rotations and turns", comment: "Trackpad section → Sensitivity: the row for rotations and turns.")
        case .holds: return Text("Holds", comment: "Trackpad section → Sensitivity: the row for resting fingers.")
        case .following: return Text("Slides that follow your fingers", comment: "Trackpad section → Sensitivity: the row for slides, turns and spreads that change a level or the windows list as the fingers move.")
        case .shapes: return Text("Drawn shapes", comment: "Trackpad section → Sensitivity: the row for shapes drawn on the trackpad.")
        }
    }

    private var explanation: Text {
        switch kind {
        case .taps: return Text("More lets a slower or looser tap count.", comment: "Trackpad section → Sensitivity: what More does for taps.")
        case .swipes: return Text("More recognizes shorter swipes.", comment: "Trackpad section → Sensitivity: what More does for swipes.")
        case .pinches: return Text("More recognizes smaller pinches and spreads.", comment: "Trackpad section → Sensitivity: what More does for pinches.")
        case .rotations: return Text("More recognizes smaller rotations and turns.", comment: "Trackpad section → Sensitivity: what More does for rotations.")
        case .holds: return Text("More fires after a shorter rest.", comment: "Trackpad section → Sensitivity: what More does for holds.")
        case .following: return Text("More changes a level or the selected window with less movement.", comment: "Trackpad section → Sensitivity: what More does for slides that follow the fingers.")
        case .shapes: return Text("More accepts rougher drawings.", comment: "Trackpad section → Sensitivity: what More does for drawn shapes.")
        }
    }

    private var stepName: Text {
        switch step {
        case ...(-2): return Text("Much less", comment: "Trackpad section → Sensitivity: VoiceOver value of the lowest step.")
        case -1: return Text("Less", comment: "Trackpad section → Sensitivity: VoiceOver value of the step below normal.")
        case 0: return Text("Normal", comment: "Trackpad section → Sensitivity: VoiceOver value of the middle step, how it worked before.")
        case 1: return Text("More", comment: "Trackpad section → Sensitivity: VoiceOver value of the step above normal.")
        default: return Text("Much more", comment: "Trackpad section → Sensitivity: VoiceOver value of the highest step.")
        }
    }
}
