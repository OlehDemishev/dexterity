import SwiftUI
import DexterityCore

/// The fans are read while the page is on screen and its window can be seen. On the whole form, not on a section of it: a section
/// scrolled out of sight may go. The window keeps its views when it goes, so the window is watched too.
struct FansPresence: ViewModifier {
    let model: FansModel
    let on: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if on {
            content
                .background(WindowVisibility { model.setOnScreen($0) })
                .onDisappear { model.setOnScreen(false) }
        } else {
            content
        }
    }
}

/// Section System → Fans (ADR-0065): the switch, the fans and the temperatures.
struct FansSettingsSections: View {
    @ObservedObject var model: FansModel

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.state.enabled }, set: { model.setEnabled($0) })) {
                Text("Fans and temperatures", comment: "Section System → Fans: switch of the module “Fans”.")
                Text("Shows how fast the fans turn and how warm the Mac is. Nothing changes without the second switch below.", comment: "Section System → Fans: under the module's switch.")
            }
        }
        if model.state.enabled {
            if let reading = model.state.reading {
                fans(reading.fans)
                if case .values(let samples) = reading.fans, !samples.isEmpty {
                    FanControlSection(model: model)
                } else if model.state.control.enabled {
                    // A helper must be removable also when the fans cannot be read.
                    FanControlSection(model: model)
                }
                sensors(reading.sensors)
            } else {
                Section {
                    Text("Reading…", comment: "Section System → Fans: before the first reading has arrived.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func fans(_ fans: FanReadings) -> some View {
        Section {
            switch fans {
            case .unavailable:
                Text("The fans cannot be read on this Mac.", comment: "Section System → Fans.")
            case .values(let samples) where samples.isEmpty:
                Text("This Mac has no fan.", comment: "Section System → Fans.")
            case .values(let samples):
                gauges(Array(samples.prefix(4)))
            }
        } header: {
            Text("Fans", comment: "Section System: the page with the Mac's fan speeds and temperatures.")
        }
    }

    /// Side by side, each smaller the more there are, as in MacFanOverride's card.
    private func gauges(_ fans: [FanSample]) -> some View {
        let size: CGFloat = [1: 140, 2: 134, 3: 114, 4: 96][fans.count] ?? 134
        return HStack(spacing: 8) {
            ForEach(fans.indices, id: \.self) { index in
                Spacer(minLength: 0)
                FanGauge(index: index, fan: fans[index], size: size)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    private func sensors(_ sensors: [SensorReading]) -> some View {
        Section {
            if sensors.isEmpty {
                Text("No temperature sensor of this Mac is known.", comment: "Section System → Fans.")
            }
            ForEach(sensors, id: \.id) { sensor in
                LabeledContent {
                    Text(verbatim: Self.temperature(sensor.celsius)).monospacedDigit()
                } label: {
                    Text(verbatim: sensor.displayName)
                }
            }
        } header: {
            Text("Temperatures", comment: "Section System → Fans: heading of the list of temperature sensors.")
        }
    }

    /// A dash for a speed that could not be read.
    static func rpm(_ value: Int?) -> String {
        guard let value else { return "—" }
        return String(localized: "\(value) rpm", comment: "A fan's speed in revolutions per minute.")
    }

    /// In the unit the user's region writes temperatures in.
    static func temperature(_ celsius: Double?) -> String {
        guard let celsius else { return "—" }
        return Measurement(value: celsius, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .abbreviated, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}

/// The second switch of ADR-0065 and what the helper says.
private struct FanControlSection: View {
    @ObservedObject var model: FansModel

    private var control: FanControlState { model.state.control }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { control.enabled }, set: { model.setControl($0) })) {
                Text("Control the fans", comment: "Section System → Fans: the second switch.")
                Text("Installs a small helper with administrator rights that does nothing but set the fans. macOS asks you to allow it. Switching off removes it.", comment: "Section System → Fans: under the switch “Control the fans”.")
            }
            if control.enabled {
                switch control.helper {
                case .unavailable:
                    Text("This copy of Dexterity cannot control the fans: it has no signed helper.", comment: "Section System → Fans.")
                case .notRegistered:
                    Button(String(localized: "Set Up the Helper…", comment: "Section System → Fans: button that installs the helper.")) { model.allowHelper() }
                case .requiresApproval:
                    Text("Allow Dexterity in System Settings → General → Login Items & Extensions.", comment: "Section System → Fans: macOS waits for the user's approval of the helper. Use macOS's names of the panes.")
                    Button(String(localized: "Open Login Items Settings")) { model.allowHelper() }
                case .enabled:
                    profiles
                }
            }
        } header: {
            Text("Control", comment: "Section System → Fans: heading of the fan control.")
        }
    }

    @ViewBuilder private var profiles: some View {
        Picker(selection: Binding(get: { control.profile }, set: { model.choose($0) })) {
            Text("macOS", comment: "Fan profile: macOS decides how fast the fans turn. A product name.").tag(FanProfile.system)
            Text("Silent", comment: "Fan profile that stays quiet.").tag(FanProfile.silent)
            Text("Adaptive", comment: "Fan profile that follows the temperature.").tag(FanProfile.adaptive)
            Text("Turbo", comment: "Fan profile: the fans at full speed.").tag(FanProfile.turbo)
        } label: {
            Text("Profile", comment: "Section System → Fans: which fan profile is used.")
        }
        .pickerStyle(.segmented)
        .disabled([.connecting, .needsCheck, .checking, .unavailable].contains(control.phase))
        Toggle(isOn: Binding(get: { control.boost }, set: { _ in model.toggleBoost() })) {
            Text("Boost", comment: "The fans at full speed for five minutes.")
            Text("Full speed for five minutes, then back to the profile.", comment: "Under the switch “Boost”.")
        }
        .disabled([.connecting, .needsCheck, .checking, .unavailable].contains(control.phase))
        Text(verbatim: Self.status(control.phase)).foregroundStyle(.secondary)
        if control.phase == .needsCheck {
            Text("Nobody has tried Dexterity on this Mac model yet. The check turns the fans faster for about a minute, to see that they follow and that macOS gets them back.", comment: "Section System → Fans: before the check.")
            Button(String(localized: "Check the Fans", comment: "Section System → Fans: button that starts the check.")) { model.check() }
        }
        if let notice = control.notice {
            if notice == .checkPassed {
                Text(verbatim: Self.text(notice))
            } else {
                WarningLabel { Text(verbatim: Self.text(notice)) }
            }
        }
    }

    static func status(_ phase: FanControlPhase) -> String {
        switch phase {
        case .connecting: return String(localized: "Connecting to the helper…", comment: "Fan control status.")
        case .system: return String(localized: "macOS controls the fans.", comment: "Fan control status.")
        case .starting: return String(localized: "The fans are speeding up…", comment: "Fan control status.")
        case .active: return String(localized: "Dexterity holds the fans.", comment: "Fan control status.")
        case .checking: return String(localized: "Checking the fans…", comment: "Fan control status.")
        case .needsCheck: return String(localized: "The fans have to be checked first.", comment: "Fan control status.")
        case .conflict: return String(localized: "Another app controls the fans.", comment: "Fan control status.")
        case .recovering: return String(localized: "Handing the fans back to macOS…", comment: "Fan control status.")
        case .unavailable: return String(localized: "The fans cannot be controlled right now.", comment: "Fan control status.")
        }
    }

    static func text(_ notice: FanNotice) -> String {
        switch notice {
        case .issue(let issue): return issue.localized
        case .busy: return String(localized: "Another app controls the fans.", comment: "Fan control status.")
        case .noAnswer: return String(localized: "The helper did not answer. macOS has the fans again.", comment: "Section System → Fans: warning.")
        case .refused: return String(localized: "The fans did not accept control. macOS has them.", comment: "Section System → Fans: warning.")
        case .checkPassed: return String(localized: "The check passed. You can now choose a profile.", comment: "Section System → Fans: after the check.")
        }
    }
}

// Adapted from MacFanOverride (commit 47c92f1, Features/Dashboard/Dashboard.swift, `FanGauge`), MIT License,
// Copyright (c) 2026 Huntly Digital. Sizes, spacing and hierarchy as there.
private struct FanGauge: View {
    let index: Int
    let fan: FanSample
    let size: CGFloat

    var body: some View {
        let low = Double(fan.minimum ?? 0), high = Double(max((fan.minimum ?? 0) + 1, fan.maximum ?? 1))
        let rpm = Double(fan.actual ?? 0)
        let idle = fan.actual == nil || rpm < low * 0.9
        let fraction = min(1, max(0, rpm / high))
        let percent = min(1, max(0, (rpm - low) / (high - low)))
        let arc = idle ? Look.quiet : Look.dot
        let line = 4.5 * size / 108
        VStack(spacing: 6) {
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Look.fanTrack, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(135))
                GaugeArc(fraction: fraction, color: arc, lineWidth: line)
                SpinningFan(rpm: rpm, size: (size * 0.74).rounded(), hub: arc)
            }
            .padding(line / 2)
            .frame(width: size, height: size)
            Text(verbatim: FansSettingsSections.rpm(fan.actual))
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
            HStack(spacing: 4) {
                Text("Fan \(index + 1)", comment: "Section System → Fans: a fan by its number.")
                Text(verbatim: "·")
                if idle {
                    Text("Idle", comment: "Section System → Fans: a fan that stands still.")
                } else {
                    Text(verbatim: percent.formatted(.percent.precision(.fractionLength(0))))
                }
            }
            .font(Look.noteFont)
            .monospacedDigit()
            .foregroundStyle(Look.quiet)
        }
        .accessibilityElement(children: .combine)
    }
}
