// The idea of user presets with temperature curves is MacFanOverride's (commit 47c92f1, Presets.swift), MIT License,
// Copyright (c) 2026 Huntly Digital. Dexterity's own shape: speeds in percent of the fan's range, so a preset fits any Mac.

import Foundation

/// A fan profile of the user's own (ADR-0065 point 7).
public struct FanPreset: Codable, Hashable, Sendable, Identifiable {
    public enum Sensor: String, Codable, CaseIterable, Sendable {
        case cpu, gpu

        /// The reading it follows.
        public var sensorID: String { self == .cpu ? "cpu.average" : "gpu.average" }
    }

    public struct Point: Codable, Hashable, Sendable {
        public var celsius: Int
        /// 0 is the fan's slowest speed, 100 its fastest.
        public var percent: Int

        public init(celsius: Int, percent: Int) {
            (self.celsius, self.percent) = (celsius, percent)
        }
    }

    /// The module option that holds the presets as JSON.
    public static let optionKey = "presets"
    public static let maxPresets = 8, pointRange = 2...8, celsiusRange = 20...105, maxNameLength = 24

    public var id: String
    public var name: String
    public var sensor: Sensor
    public var points: [Point]

    public init(id: String = UUID().uuidString, name: String, sensor: Sensor = .cpu, points: [Point] = FanPreset.startingPoints) {
        (self.id, self.name, self.sensor, self.points) = (id, name, sensor, points)
    }

    public static let startingPoints = [Point(celsius: 50, percent: 0), Point(celsius: 70, percent: 35), Point(celsius: 85, percent: 100)]

    /// As it can be used: values in range, temperatures rising, speeds never falling, a name on one line. nil: nothing left to use.
    public var cleaned: FanPreset? {
        var seen = Set<Int>()
        var points = self.points
            .map { Point(celsius: min(Self.celsiusRange.upperBound, max(Self.celsiusRange.lowerBound, $0.celsius)),
                         percent: min(100, max(0, $0.percent))) }
            .sorted { $0.celsius < $1.celsius }
            .filter { seen.insert($0.celsius).inserted }
        points = Array(points.prefix(Self.pointRange.upperBound))
        for index in points.indices.dropFirst() {
            points[index].percent = max(points[index].percent, points[index - 1].percent)
        }
        let line = name.components(separatedBy: CharacterSet.newlines.union(.controlCharacters)).joined(separator: " ")
        let name = String(line.trimmingCharacters(in: .whitespaces).prefix(Self.maxNameLength))
        guard !id.isEmpty, !name.isEmpty, Self.pointRange.contains(points.count) else { return nil }
        return FanPreset(id: id, name: name, sensor: sensor, points: points)
    }

    /// The share of the fan's range at a temperature.
    public func percent(at celsius: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if celsius <= Double(first.celsius) { return Double(first.percent) }
        for (a, b) in zip(points, points.dropFirst()) where celsius <= Double(b.celsius) {
            return Double(a.percent) + Double(b.percent - a.percent) * (celsius - Double(a.celsius)) / Double(b.celsius - a.celsius)
        }
        return Double(last.percent)
    }

    public static func list(from text: String?) -> [FanPreset] {
        guard let text, let entries = try? JSONDecoder().decode([Lenient].self, from: Data(text.utf8)) else { return [] }
        var seen = Set<String>()
        return Array(entries.compactMap { $0.preset?.cleaned }.filter { seen.insert($0.id).inserted }.prefix(maxPresets))
    }

    /// One entry that cannot be read does not take the others with it.
    private struct Lenient: Decodable {
        var preset: FanPreset?
        init(from decoder: Decoder) throws { preset = try? FanPreset(from: decoder) }
    }

    public static func text(of presets: [FanPreset]) -> String? {
        guard !presets.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(presets)).map { String(decoding: $0, as: UTF8.self) }
    }
}
