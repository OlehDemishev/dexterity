import Foundation

/// The name of a run's folder (#79, ADR-0045): its local start time, `2026-12-18-143205`. The engine accepts no
/// other name, so a folder can never be made outside the checks folder.
public enum GestureCheckRunName {
    public static func make(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d-%02d-%02d-%02d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0,
                      c.second ?? 0)
    }

    /// Exactly `NNNN-NN-NN-NNNNNN`, ASCII digits.
    public static func isValid(_ name: String) -> Bool {
        let pattern = Array("0000-00-00-000000")
        let characters = Array(name.unicodeScalars)
        guard characters.count == pattern.count else { return false }
        for (character, expected) in zip(characters, pattern) {
            if expected == "-" {
                guard character == "-" else { return false }
            } else {
                guard (48...57).contains(character.value) else { return false }
            }
        }
        return true
    }
}

/// What the Mac had when a run was made (#79): the devices by kind and size only (never a name, serial number or
/// address, ADR-0035), the gesture settings in force, and the macOS trackpad settings Dexterity already reads
/// (`SystemGestureMap`, read-only). Filled in by the engine when the results are saved.
public struct GestureCheckEnvironment: Codable, Hashable, Sendable {
    public struct Device: Codable, Hashable, Sendable {
        public var kind: String
        public var widthMM: Double?
        public var heightMM: Double?
        public var forceTouch: Bool?
    }

    public var devices: [Device]
    /// Each gesture setting by name; the groups that are not written to config.json as Swift prints them.
    public var gestureSettings: [String: String]
    /// `domain.key` → the stored number, "unknown" for another value, "not set" for a missing key (macOS's
    /// default then applies). Only the keys `SystemGestureMap` reads; a trackpad domain never set up is "absent".
    public var trackpadSettings: [String: String]
    /// The macOS gestures that are on, with the gesture of ours each uses: "missionControl: 3-finger swipe up".
    public var systemGestures: [String]
    /// Tap to click, three-finger drag, dragging: the ones that are on.
    public var clicksWithoutTheButton: [String]
    /// "Force Click and haptic feedback" is off; nil when not known.
    public var forceClickSuppressed: Bool?

    public static func make(devices: [TouchDevice], settings: GestureSettings, preferences: TrackpadPreferences) -> GestureCheckEnvironment {
        Loc.inEnglish {
            var trackpad: [String: String] = [:]
            func add(_ prefix: String, _ domain: [String: PreferenceValue]?, keys: [String]) {
                guard let domain else {
                    trackpad[prefix] = "absent"
                    return
                }
                for key in keys {
                    switch domain[key] {
                    case .number(let value)?: trackpad["\(prefix).\(key)"] = String(value)
                    case .text?, .array?, .dictionary?, .other?: trackpad["\(prefix).\(key)"] = "unknown"
                    case nil: trackpad["\(prefix).\(key)"] = "not set"
                    }
                }
            }
            add("builtIn", preferences.builtIn, keys: SystemGestureMap.trackpadKeys)
            add("bluetooth", preferences.bluetooth, keys: SystemGestureMap.trackpadKeys)
            add("dock", preferences.dock, keys: SystemGestureMap.dockKeys)
            add("global", preferences.global, keys: SystemGestureMap.globalKeys)
            // The numbers in force are the effective ones (the steps of the sensitivity applied, ADR-0047); the steps are listed too.
            let raw = settings
            let settings = raw.effective
            return GestureCheckEnvironment(
                devices: devices.map { Device(kind: $0.kind.rawValue, widthMM: $0.width, heightMM: $0.height, forceTouch: $0.forceTouch) },
                gestureSettings: [
                    "tapMaxDuration": "\(settings.tapMaxDuration)", "tapMaxMovement": "\(settings.tapMaxMovement)",
                    "swipeMinDistance": "\(settings.swipeMinDistance)", "pinchMinRatioChange": "\(settings.pinchMinRatioChange)",
                    "invertY": "\(settings.invertY)", "doubleTapInterval": "\(settings.doubleTapInterval)",
                    "edgeSlide": "\(settings.edgeSlide)", "taps": "\(settings.taps)", "clicks": "\(settings.clicks)",
                    "swipes": "\(settings.swipes)", "rotate": "\(settings.rotate)", "hold": "\(settings.hold)",
                    "tipTap": "\(settings.tipTap)", "continuous": "\(settings.continuous)", "shapes": "\(settings.shapes)",
                    "sensitivity": "\(raw.sensitivity)", "palmRejection": raw.palmRejection.rawValue,
                    "haptics": raw.haptics.rawValue
                ],
                trackpadSettings: trackpad,
                systemGestures: SystemGestureMap.uses(preferences).map { "\($0.gesture.rawValue): \($0.trigger.title)" },
                clicksWithoutTheButton: SystemGestureMap.clicksWithoutTheButton(preferences).map(\.rawValue),
                forceClickSuppressed: SystemGestureMap.forceClickSuppressed(preferences)
            )
        }
    }
}

/// The results file of a run of the gesture check (#79, ADR-0045): `results.json`, and the same as plain text in
/// `results.txt`. English, not translated, like a problem report (rule 10): it is read by whoever tunes the
/// thresholds. It holds no key press and nothing of other apps: the steps, what the check recognized, why not,
/// the user's answers, and his notes, the only free text.
public struct GestureCheckResults: Codable, Hashable, Sendable {
    public static let format = "dexterity-gesture-check"
    public static let currentVersion = 1
    /// The largest results file written, in bytes: a run holds at most a few hundred touches and short notes.
    public static let maxBytes = 2 * 1024 * 1024

    public struct App: Codable, Hashable, Sendable {
        public var version: String
        public var build: String
        public var macOS: String

        public init(version: String, build: String, macOS: String) {
            self.version = version
            self.build = build
            self.macOS = macOS
        }
    }

    /// How the run ended, or that it goes on.
    public enum Ending: String, Codable, Hashable, Sendable {
        case inProgress, finished, stopped, windowClosed, quit
    }

    public struct Step: Codable, Hashable, Sendable {
        public var id: String
        public var group: GestureCheckGroup
        /// "expect", "expectNone", "observe" or "manual".
        public var kind: String
        /// The gesture asked for, or those that must not come, by name.
        public var expected: [String]
        public var expectedTriggers: [Trigger]
        /// What the check armed for the step on top of the user's rules, by name.
        public var armed: [String]
        public var repetitions: Int
        public var status: GestureCheckStepStatus
        public var attempts: [GestureCheckAttempt]
        public var strayTouches: Int
        public var answer: GestureCheckManualAnswer?
        public var note: String?
        /// The file name of the step's touch recording, in the run's folder.
        public var recording: String?
    }

    public var format: String
    public var version: Int
    /// The run's folder name (`GestureCheckRunName`).
    public var run: String
    public var started: Date
    public var saved: Date
    public var ending: Ending
    public var app: App?
    /// Filled in by the engine when it saves the file.
    public var environment: GestureCheckEnvironment?
    public var steps: [Step]

    public init(run: String, started: Date, saved: Date, ending: Ending, app: App?, environment: GestureCheckEnvironment? = nil,
                steps: [Step]) {
        format = Self.format
        version = Self.currentVersion
        self.run = run
        self.started = started
        self.saved = saved
        self.ending = ending
        self.app = app
        self.environment = environment
        self.steps = steps
    }

    /// The results of `progress` so far.
    public static func make(_ progress: GestureCheckRun, run: String, started: Date, saved: Date, ending: Ending,
                            app: App?) -> GestureCheckResults {
        Loc.inEnglish {
            let steps = progress.steps.enumerated().map { offset, step -> Step in
                let record = progress.records[offset]
                let kind: String, expected: [Trigger]
                switch step.kind {
                case .expect(let trigger): (kind, expected) = ("expect", [trigger])
                case .expectNone(let triggers): (kind, expected) = ("expectNone", sorted(triggers))
                case .observe: (kind, expected) = ("observe", [])
                case .manual: (kind, expected) = ("manual", [])
                }
                return Step(id: step.id, group: step.group, kind: kind, expected: expected.map(\.title), expectedTriggers: expected,
                            armed: sorted(step.arm).map(\.title), repetitions: step.repetitions, status: progress.status(of: offset),
                            attempts: record.attempts, strayTouches: record.strayTouches, answer: record.answer, note: record.note,
                            recording: record.recording)
            }
            return GestureCheckResults(run: run, started: started, saved: saved, ending: ending, app: app, steps: steps)
        }
    }

    /// Triggers in an order that does not depend on the language: by their English names.
    private static func sorted(_ triggers: Set<Trigger>) -> [Trigger] {
        Loc.inEnglish { triggers.sorted { $0.title < $1.title } }
    }

    // MARK: - Files

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> GestureCheckResults {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(GestureCheckResults.self, from: data)
    }

    enum CodingKeys: String, CodingKey {
        case format, version, run, started, saved, ending, app, environment, steps
    }

    /// Lenient (ADR-0004): missing keys get defaults; an unreadable part is left out, never the whole file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = (try? c.decodeIfPresent(String.self, forKey: .format)) ?? Self.format
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? Self.currentVersion
        run = (try? c.decodeIfPresent(String.self, forKey: .run)) ?? ""
        started = (try? c.decodeIfPresent(Date.self, forKey: .started)) ?? Date(timeIntervalSince1970: 0)
        saved = (try? c.decodeIfPresent(Date.self, forKey: .saved)) ?? started
        ending = (try? c.decodeIfPresent(Ending.self, forKey: .ending)) ?? .inProgress
        app = try? c.decodeIfPresent(App.self, forKey: .app)
        environment = try? c.decodeIfPresent(GestureCheckEnvironment.self, forKey: .environment)
        steps = (try? c.decodeIfPresent([Step].self, forKey: .steps)) ?? []
    }

    /// The same, as plain text: what the run found, step by step.
    public var text: String {
        var lines: [String] = []
        let formatter = ISO8601DateFormatter()
        lines.append("Dexterity gesture check \(run)")
        lines.append("Started \(formatter.string(from: started)), saved \(formatter.string(from: saved)), \(ending.rawValue)")
        if let app { lines.append("Dexterity \(app.version) (\(app.build)), macOS \(app.macOS)") }
        if let environment {
            for device in environment.devices {
                var line = "Device: \(device.kind)"
                if let width = device.widthMM, let height = device.heightMM {
                    line += String(format: ", %.0f × %.0f mm", width, height)
                }
                if let force = device.forceTouch { line += force ? ", Force Touch" : ", no Force Touch" }
                lines.append(line)
            }
            lines.append("Gesture settings:")
            for key in environment.gestureSettings.keys.sorted() { lines.append("  \(key) = \(environment.gestureSettings[key] ?? "")") }
            lines.append("macOS trackpad settings (as read):")
            for key in environment.trackpadSettings.keys.sorted() { lines.append("  \(key) = \(environment.trackpadSettings[key] ?? "")") }
            lines.append("macOS gestures on: " + (environment.systemGestures.isEmpty ? "none" : environment.systemGestures.joined(separator: "; ")))
            lines.append("Clicks without the button: " + (environment.clicksWithoutTheButton.isEmpty ? "none"
                : environment.clicksWithoutTheButton.joined(separator: ", ")))
            if let suppressed = environment.forceClickSuppressed { lines.append("Force Click and haptic feedback: \(suppressed ? "off" : "on")") }
        }
        var group: GestureCheckGroup?
        for step in steps {
            if step.group != group {
                group = step.group
                lines.append("")
                lines.append("== \(step.group.rawValue) ==")
            }
            let passed = step.attempts.filter { $0.result == .passed }.count
            var head = "\(step.id) [\(step.kind)] \(step.status.rawValue)"
            if step.kind == "expect" || step.kind == "expectNone" {
                head += ", \(passed)/\(step.attempts.count) passed of \(step.repetitions)"
            } else if step.kind == "observe" {
                head += ", \(step.attempts.count) of \(step.repetitions) touches"
            }
            if step.strayTouches > 0 { head += ", \(step.strayTouches) stray" }
            lines.append(head)
            if !step.expected.isEmpty {
                lines.append("  " + (step.kind == "expectNone" ? "none of: " : "expected: ") + step.expected.joined(separator: ", "))
            }
            if let answer = step.answer { lines.append("  answer: \(answer.rawValue)") }
            if let note = step.note { lines.append("  note: \(note)") }
            if let recording = step.recording { lines.append("  recording: \(recording)") }
            for (number, attempt) in step.attempts.enumerated() {
                let what = attempt.recognizedTitle ?? "nothing"
                lines.append("  \(number + 1). \(attempt.result.rawValue): \(what) (\(attempt.fingers) fingers, touch \(attempt.session))")
                for miss in attempt.misses { lines.append("     \(miss.gesture): \(miss.reason)") }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension GestureCheckResults.Step {
    enum CodingKeys: String, CodingKey {
        case id, group, kind, expected, expectedTriggers, armed, repetitions, status, attempts, strayTouches, answer, note, recording
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        group = (try? c.decodeIfPresent(GestureCheckGroup.self, forKey: .group)) ?? .swipes
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "observe"
        expected = (try? c.decodeIfPresent([String].self, forKey: .expected)) ?? []
        expectedTriggers = (try? c.decodeIfPresent([Trigger].self, forKey: .expectedTriggers)) ?? []
        armed = (try? c.decodeIfPresent([String].self, forKey: .armed)) ?? []
        repetitions = (try? c.decodeIfPresent(Int.self, forKey: .repetitions)) ?? 0
        status = (try? c.decodeIfPresent(GestureCheckStepStatus.self, forKey: .status)) ?? .notReached
        attempts = (try? c.decodeIfPresent([GestureCheckAttempt].self, forKey: .attempts)) ?? []
        strayTouches = (try? c.decodeIfPresent(Int.self, forKey: .strayTouches)) ?? 0
        answer = try? c.decodeIfPresent(GestureCheckManualAnswer.self, forKey: .answer)
        note = try? c.decodeIfPresent(String.self, forKey: .note)
        recording = try? c.decodeIfPresent(String.self, forKey: .recording)
    }
}
