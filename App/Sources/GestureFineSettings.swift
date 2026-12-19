import SwiftUI
import DexterityCore

/// Settings → Gestures: how easy each kind of gesture is to make (five steps), how long a double tap may pause, palm
/// rejection and haptic feedback (#62, ADR-0047). Every change is the same command as the sliders use
/// (`updateGestureSettings`); the steps are applied once, in the core.
struct FineSettingsSections: View {
    @EnvironmentObject var model: AppModel

    private func change(_ edit: @escaping (inout GestureSettings) -> Void) {
        var settings = model.gestures
        edit(&settings)
        model.run(.updateGestureSettings(settings: settings))
    }

    var body: some View {
        Section {
            ForEach(SensitivityKind.allCases, id: \.self) { kind in
                SensitivityRow(kind: kind,
                               step: Binding(get: { model.gestures.sensitivity[kind] },
                                             set: { value in change { $0.sensitivity[kind] = value } }))
            }
            Button {
                change { $0.sensitivity = GestureSensitivity() }
            } label: {
                Text("Reset to Normal", comment: "Settings → Gestures: button that puts every sensitivity step back to the middle one.")
            }
            .disabled(model.gestures.sensitivity.isNormal)
        } header: {
            Text("Sensitivity", comment: "Settings → Gestures: heading over one row per kind of gesture, each with five steps.")
        } footer: {
            Text("More makes a gesture easier to make; Less makes it harder. Normal is how Dexterity worked before these steps existed.", comment: "Settings → Gestures → Sensitivity: what the steps mean.")
        }

        Section {
            Slider(value: Binding(get: { model.gestures.doubleTapInterval },
                                  set: { value in change { $0.doubleTapInterval = value } }), in: 0.2...0.6) {
                Text("Longest pause between the two taps: \(model.gestures.doubleTapInterval, specifier: "%.2f") s",
                     comment: "Settings → Gestures: slider label for how long a double tap may pause between its taps. The value is in seconds.")
            }
            .accessibilityValue(Text("\(model.gestures.doubleTapInterval, specifier: "%.2f") s", comment: "Settings → Gestures: VoiceOver value of the double tap pause slider, in seconds."))
        } header: {
            Text("Double tap", comment: "Settings → Gestures: heading of the double tap pause slider.")
        }

        Section {
            Picker(selection: Binding(get: { model.gestures.palmRejection },
                                      set: { value in change { $0.palmRejection = value } })) {
                Text("Off", comment: "Settings → Gestures → Palm rejection: no contact is left out.").tag(PalmRejection.off)
                Text("Normal", comment: "Settings → Gestures → Palm rejection: a large contact is left out.").tag(PalmRejection.normal)
                Text("Strong", comment: "Settings → Gestures → Palm rejection: a smaller contact is left out too.").tag(PalmRejection.strong)
            } label: {
                Text("Palm rejection", comment: "Settings → Gestures: picker for leaving large contacts out of gestures.")
            }
            Text("A contact much bigger than a fingertip, such as a resting palm, is left out of gestures, so it does not count as another finger. Strong leaves out smaller ones too. Clicks still see every contact. The Touch Visualizer shows what was left out.", comment: "Settings → Gestures → Palm rejection: what it does and does not do.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section {
            Picker(selection: Binding(get: { model.gestures.haptics },
                                      set: { value in change { $0.haptics = value } })) {
                Text("Off", comment: "Settings → Gestures → Haptic feedback: the trackpad never taps back.").tag(HapticFeedbackMode.off)
                Text("Rules", comment: "Settings → Gestures → Haptic feedback: a tap when a rule ran.").tag(HapticFeedbackMode.rules)
                Text("Rules and steps", comment: "Settings → Gestures → Haptic feedback: a tap when a rule ran, and for each window and at the end of a level.").tag(HapticFeedbackMode.rulesAndSteps)
            } label: {
                Text("Haptic feedback", comment: "Settings → Gestures: picker for the trackpad tapping back.")
            }
            Text("The trackpad taps back when a rule ran, and with Rules and steps also for each window while switching windows and when a volume or brightness slide reaches its end. macOS plays it only while a finger rests on a Force Touch trackpad, so a gesture that fires as you lift your fingers may stay silent.", comment: "Settings → Gestures → Haptic feedback: what it does, and the limit macOS sets.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section {
            LabeledContent {
                Text(threeFingerDragIsOn ? String(localized: "On", comment: "Settings → Gestures: a macOS setting is on.")
                                         : String(localized: "Off", comment: "Settings → Gestures: a macOS setting is off."))
                    .foregroundStyle(.secondary)
            } label: {
                Text("Three-finger drag", comment: "Settings → Gestures: the macOS setting of this name, shown read-only. Use the macOS name.")
            }
            Text("This is a macOS setting, and Dexterity never changes it. While it is on, three fingers moving are a drag in macOS, and Dexterity does not keep clicks back.", comment: "Settings → Gestures: why the three-finger drag row is read-only and what it does to Dexterity.")
                .font(.caption)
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

/// One kind of gesture: its name, what More does, and five steps on a slider that snaps.
private struct SensitivityRow: View {
    let kind: SensitivityKind
    @Binding var step: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Slider(value: Binding(get: { Double(step) }, set: { step = GestureSensitivity.step(from: $0) }),
                   in: -2...2, step: 1) {
                title
            } minimumValueLabel: {
                Text("Less", comment: "Settings → Gestures → Sensitivity: the left end of a slider, the gesture is harder to make.")
            } maximumValueLabel: {
                Text("More", comment: "Settings → Gestures → Sensitivity: the right end of a slider, the gesture is easier to make.")
            }
            .accessibilityValue(stepName)
            explanation
                .font(.caption)
                .foregroundStyle(.secondary)
            if kind == .pinches || kind == .rotations {
                Text("With two fingers the steps change only a little, because a two-finger scroll would be taken for it; with three to five fingers they go further.", comment: "Settings → Gestures → Sensitivity: under the rows for pinches and for rotations. Two-finger scrolling looks like a small pinch or rotation, so the recordings allow easier two-finger gestures only a little.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var title: Text {
        switch kind {
        case .taps: return Text("Taps", comment: "Settings → Gestures → Sensitivity: the row for taps.")
        case .swipes: return Text("Swipes", comment: "Settings → Gestures → Sensitivity: the row for swipes.")
        case .pinches: return Text("Pinches and spreads", comment: "Settings → Gestures → Sensitivity: the row for pinches and spreads.")
        case .rotations: return Text("Rotations and turns", comment: "Settings → Gestures → Sensitivity: the row for rotations and turns.")
        case .holds: return Text("Holds", comment: "Settings → Gestures → Sensitivity: the row for resting fingers.")
        case .following: return Text("Slides that follow your fingers", comment: "Settings → Gestures → Sensitivity: the row for slides, turns and spreads that change a level or the windows list as the fingers move.")
        case .shapes: return Text("Drawn shapes", comment: "Settings → Gestures → Sensitivity: the row for shapes drawn on the trackpad.")
        }
    }

    private var explanation: Text {
        switch kind {
        case .taps: return Text("More lets a slower or looser tap count.", comment: "Settings → Gestures → Sensitivity: what More does for taps.")
        case .swipes: return Text("More recognizes shorter swipes.", comment: "Settings → Gestures → Sensitivity: what More does for swipes.")
        case .pinches: return Text("More recognizes smaller pinches and spreads.", comment: "Settings → Gestures → Sensitivity: what More does for pinches.")
        case .rotations: return Text("More recognizes smaller rotations and turns.", comment: "Settings → Gestures → Sensitivity: what More does for rotations.")
        case .holds: return Text("More fires after a shorter rest.", comment: "Settings → Gestures → Sensitivity: what More does for holds.")
        case .following: return Text("More changes a level or the selected window with less movement.", comment: "Settings → Gestures → Sensitivity: what More does for slides that follow the fingers.")
        case .shapes: return Text("More accepts rougher drawings.", comment: "Settings → Gestures → Sensitivity: what More does for drawn shapes.")
        }
    }

    private var stepName: Text {
        switch step {
        case ...(-2): return Text("Much less", comment: "Settings → Gestures → Sensitivity: VoiceOver value of the lowest step.")
        case -1: return Text("Less", comment: "Settings → Gestures → Sensitivity: VoiceOver value of the step below normal.")
        case 0: return Text("Normal", comment: "Settings → Gestures → Sensitivity: VoiceOver value of the middle step, how it worked before.")
        case 1: return Text("More", comment: "Settings → Gestures → Sensitivity: VoiceOver value of the step above normal.")
        default: return Text("Much more", comment: "Settings → Gestures → Sensitivity: VoiceOver value of the highest step.")
        }
    }
}
