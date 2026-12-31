import SwiftUI
import DexterityCore

/// macOS, the built-in profiles and the user's own: side by side while they fit, a menu with presets.
struct FanProfilePicker: View {
    let profile: FanProfile
    let presets: [FanPreset]
    let choose: (FanProfile) -> Void

    var body: some View {
        if presets.isEmpty {
            picker.pickerStyle(.segmented)
        } else {
            picker.pickerStyle(.menu)
        }
    }

    private var picker: some View {
        Picker(selection: Binding(get: { profile }, set: choose)) {
            Text("macOS", comment: "Fan profile: macOS decides how fast the fans turn. A product name.").tag(FanProfile.system)
            Text("Silent", comment: "Fan profile that stays quiet.").tag(FanProfile.silent)
            Text("Adaptive", comment: "Fan profile that follows the temperature.").tag(FanProfile.adaptive)
            Text("Turbo", comment: "Fan profile: the fans at full speed.").tag(FanProfile.turbo)
            ForEach(presets) { preset in
                Text(verbatim: preset.name).tag(FanProfile.preset(preset.id))
            }
        } label: {
            Text("Profile", comment: "Section System → Fans: which fan profile is used.")
        }
    }
}

/// The user's own profiles: list, add, edit, delete.
struct FanPresetsSection: View {
    @ObservedObject var model: FansModel
    @State private var edited: FanPreset?

    var body: some View {
        Section {
            ForEach(model.state.presets) { preset in
                HStack(spacing: 10) {
                    FanCurveView(preset: preset).frame(width: 64, height: 28).accessibilityHidden(true)
                    Text(verbatim: preset.name)
                    Spacer(minLength: 0)
                    Button(String(localized: "Edit…")) { edited = preset }
                    Button(role: .destructive) { model.delete(preset) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .help(String(localized: "Delete"))
                        .accessibilityLabel(Text("Delete"))
                }
            }
            Button(String(localized: "Add Profile…", comment: "Section System → Fans: button that makes a new fan profile.")) {
                edited = FanPreset(name: "")
            }
            .disabled(model.state.presets.count >= FanPreset.maxPresets)
        } header: {
            Text("Your profiles", comment: "Section System → Fans: heading of the user's own fan profiles.")
        }
        .scaledSheet(item: $edited) { preset in
            FanPresetEditor(preset: preset) { model.save($0) } close: { edited = nil }
        }
    }
}

private struct FanPresetEditor: View {
    @State var preset: FanPreset
    let save: (FanPreset) -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(String(localized: "Name", comment: "Field with the name of a fan profile."), text: $preset.name)
                    Picker(selection: $preset.sensor) {
                        Text("Processor", comment: "A fan profile follows the temperature of the processor.").tag(FanPreset.Sensor.cpu)
                        Text("Graphics", comment: "A fan profile follows the temperature of the graphics.").tag(FanPreset.Sensor.gpu)
                    } label: {
                        Text("Follows the temperature of", comment: "Fan profile editor: which sensor.")
                    }
                }
                Section {
                    FanCurveView(preset: preset.cleaned ?? preset).frame(height: 120)
                        .accessibilityHidden(true)
                    ForEach(preset.points.indices, id: \.self) { index in
                        point(index)
                    }
                    Button(String(localized: "Add Point", comment: "Fan profile editor: one more point of the curve.")) {
                        let last = preset.points.last?.celsius ?? 50
                        preset.points.append(.init(celsius: min(FanPreset.celsiusRange.upperBound, last + 5), percent: 100))
                    }
                    .disabled(preset.points.count >= FanPreset.pointRange.upperBound)
                } header: {
                    Text("Curve", comment: "Fan profile editor: heading of the points.")
                } footer: {
                    Text("Speeds run from 0 (the fan’s slowest) to 100 (its fastest). They never fall as it gets warmer.", comment: "Fan profile editor: under the points.")
                        .lookNote()
                }
            }
            .lookForm()
            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Save")) {
                    if let cleaned = preset.cleaned { save(cleaned) }
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(preset.cleaned == nil)
            }
            .padding(16)
        }
        .frame(width: 460, height: 560)
    }

    private func point(_ index: Int) -> some View {
        HStack(spacing: 12) {
            Stepper(value: Binding(get: { preset.points.indices.contains(index) ? preset.points[index].celsius : 0 },
                                   set: { if preset.points.indices.contains(index) { preset.points[index].celsius = $0 } }),
                    in: FanPreset.celsiusRange, step: 5) {
                Text(verbatim: FansSettingsSections.temperature(Double(preset.points.indices.contains(index) ? preset.points[index].celsius : 0)))
                    .monospacedDigit()
            }
            Stepper(value: Binding(get: { preset.points.indices.contains(index) ? preset.points[index].percent : 0 },
                                   set: { if preset.points.indices.contains(index) { preset.points[index].percent = $0 } }),
                    in: 0...100, step: 5) {
                Text(verbatim: (Double(preset.points.indices.contains(index) ? preset.points[index].percent : 0) / 100)
                    .formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            Button {
                if preset.points.indices.contains(index) { preset.points.remove(at: index) }
            } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .disabled(preset.points.count <= FanPreset.pointRange.lowerBound)
                .accessibilityLabel(Text("Delete"))
        }
    }
}

/// The curve: temperature to the right, speed upwards.
struct FanCurveView: View {
    let preset: FanPreset

    var body: some View {
        Canvas { context, size in
            let range = FanPreset.celsiusRange
            func place(_ celsius: Double, _ percent: Double) -> CGPoint {
                CGPoint(x: (celsius - Double(range.lowerBound)) / Double(range.upperBound - range.lowerBound) * (size.width - 4) + 2,
                        y: size.height - 2 - percent / 100 * (size.height - 4))
            }
            var path = Path()
            path.move(to: place(Double(range.lowerBound), preset.percent(at: Double(range.lowerBound))))
            for point in preset.points { path.addLine(to: place(Double(point.celsius), Double(point.percent))) }
            path.addLine(to: place(Double(range.upperBound), preset.percent(at: Double(range.upperBound))))
            var area = path
            area.addLine(to: CGPoint(x: size.width - 2, y: size.height))
            area.addLine(to: CGPoint(x: 2, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .color(Look.dot.opacity(0.15)))
            context.stroke(path, with: .color(Look.dot), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }
}
