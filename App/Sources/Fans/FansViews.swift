import SwiftUI
import DexterityCore

/// Section System → Fans (ADR-0065): the switch, the fans and the temperatures.
struct FansSettingsSections: View {
    @ObservedObject var model: FansModel

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.state.enabled }, set: { model.setEnabled($0) })) {
                Text("Fans and temperatures", comment: "Section System → Fans: switch of the module “Fans”.")
                Text("Shows how fast the fans turn and how warm the Mac is. Dexterity only reads and changes nothing.", comment: "Section System → Fans: under the module's switch.")
            }
        }
        // The page is on screen while this is and its window can be seen: the window keeps its views when it goes.
        .background(WindowVisibility { model.setOnScreen($0) })
        .onDisappear { model.setOnScreen(false) }
        if model.state.enabled {
            if let reading = model.state.reading {
                fans(reading.fans)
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
                ForEach(samples.indices, id: \.self) { index in
                    LabeledContent {
                        VStack(alignment: .trailing) {
                            Text(verbatim: Self.rpm(samples[index].actual))
                            Text("\(Self.rpm(samples[index].minimum)) to \(Self.rpm(samples[index].maximum))", comment: "Section System → Fans: the lowest and the highest speed of a fan, each with its unit, such as “1,000 rpm to 4,900 rpm”.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .monospacedDigit()
                    } label: {
                        Text("Fan \(index + 1)", comment: "Section System → Fans: a fan by its number.")
                    }
                }
            }
        } header: {
            Text("Fans", comment: "Section System: the page with the Mac's fan speeds and temperatures.")
        }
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
