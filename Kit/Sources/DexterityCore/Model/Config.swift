import Foundation

/// Folder layout in ~/Library/Application Support/Dexterity/ (ADR-0004):
///   config.json            — AppSettings
///   modules/<id>.json      — ModuleSettings
///   rules/<profile>.json   — RuleFile
///   backups/               — copies taken before every write
///   recordings/            — touch recordings (ADR-0007)
/// Every file carries `schemaVersion`. Bump it and add a migration in ConfigMigrations when the format changes.
public enum ConfigSchema {
    public static let currentVersion = 1
}

/// Thresholds in normalized trackpad units (0…1) and seconds.
public struct GestureSettings: Codable, Hashable, Sendable {
    public var tapMaxDuration: Double
    public var tapMaxMovement: Double
    public var swipeMinDistance: Double
    public var pinchMinRatioChange: Double
    public var invertY: Bool
    /// The longest pause, in seconds, between the lift of a tap and the landing of the second tap of a
    /// double tap (#55, ADR-0039). A single tap waits this long (and a little more), but only while a
    /// double-tap rule is armed for its finger count and zone. Optional key: files without it get the default.
    public var doubleTapInterval: Double
    /// Where an edge slide starts (#65). Not written to config.json: the first values are tuned on
    /// recordings, in code, until a setting is worth showing.
    public var edgeSlide: EdgeSlideSettings
    /// 1- and 2-finger taps, double taps, corner and edge zones (#55). Not written to config.json, like
    /// `edgeSlide`.
    public var taps: TapSettings
    /// Clicks and Force Clicks (#56). Not written to config.json, like `edgeSlide`.
    public var clicks: ClickSettings
    /// Diagonal swipes and swipes in from an edge (#58). Not written to config.json, like `edgeSlide`.
    public var swipes: SwipeSettings
    /// Rotations (#59). Not written to config.json, like `edgeSlide`.
    public var rotate: RotateSettings
    /// Holds (#57). Not written to config.json, like `edgeSlide`.
    public var hold: HoldSettings
    /// Taps beside resting fingers (#57). Not written to config.json, like `edgeSlide`.
    public var tipTap: TipTapSettings
    /// Slides with 3-5 fingers (#84, ADR-0044). Not written to config.json, like `edgeSlide`.
    public var continuous: ContinuousSettings
    /// Drawn shapes (#61, ADR-0046). Not written to config.json, like `edgeSlide`.
    public var shapes: ShapeSettings
    /// How much effort each kind of gesture takes: five steps from -2 to 2, 0 as always (#62, ADR-0047). Optional key.
    /// Applied in one place, `effective`, before any recognizer is made.
    public var sensitivity: GestureSensitivity
    /// Contacts that are palms are left out (#62, ADR-0047). Optional key; off.
    public var palmRejection: PalmRejection
    /// A tap of the trackpad when a gesture ran a rule (#62, ADR-0047). Optional key; off.
    public var haptics: HapticFeedbackMode
    /// Set only by `effective` (never decoded, never written): the swipe distance before the swipes' step. A pinch and a
    /// rotation give way at this one whatever the step of the swipes (ADR-0047); nil is `swipeMinDistance`.
    public var swipeGiveWayDistance: Double?
    /// Set only by `effective`: the pinch threshold of 3-5 fingers, where the step differs from the one for two fingers.
    /// nil is `pinchMinRatioChange`.
    public var pinchMinRatioChangeManyFingers: Double?

    public init(
        tapMaxDuration: Double = 0.25,
        tapMaxMovement: Double = 0.04,
        swipeMinDistance: Double = 0.12,
        pinchMinRatioChange: Double = 0.35,
        invertY: Bool = false,
        doubleTapInterval: Double = 0.3,
        edgeSlide: EdgeSlideSettings = EdgeSlideSettings(),
        taps: TapSettings = TapSettings(),
        clicks: ClickSettings = ClickSettings(),
        swipes: SwipeSettings = SwipeSettings(),
        rotate: RotateSettings = RotateSettings(),
        hold: HoldSettings = HoldSettings(),
        tipTap: TipTapSettings = TipTapSettings(),
        continuous: ContinuousSettings = ContinuousSettings(),
        shapes: ShapeSettings = ShapeSettings(),
        sensitivity: GestureSensitivity = GestureSensitivity(),
        palmRejection: PalmRejection = .off,
        haptics: HapticFeedbackMode = .off
    ) {
        self.tapMaxDuration = tapMaxDuration
        self.tapMaxMovement = tapMaxMovement
        self.swipeMinDistance = swipeMinDistance
        self.pinchMinRatioChange = pinchMinRatioChange
        self.invertY = invertY
        self.doubleTapInterval = doubleTapInterval
        self.edgeSlide = edgeSlide
        self.taps = taps
        self.clicks = clicks
        self.swipes = swipes
        self.rotate = rotate
        self.hold = hold
        self.tipTap = tipTap
        self.continuous = continuous
        self.shapes = shapes
        self.sensitivity = sensitivity
        self.palmRejection = palmRejection
        self.haptics = haptics
    }

    enum CodingKeys: String, CodingKey {
        case tapMaxDuration, tapMaxMovement, swipeMinDistance, pinchMinRatioChange, invertY, doubleTapInterval
        case sensitivity, palmRejection, haptics
    }

    /// The optional keys of #62 are written only when they are not the default: a file of someone who changes nothing
    /// stays as it was.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tapMaxDuration, forKey: .tapMaxDuration)
        try c.encode(tapMaxMovement, forKey: .tapMaxMovement)
        try c.encode(swipeMinDistance, forKey: .swipeMinDistance)
        try c.encode(pinchMinRatioChange, forKey: .pinchMinRatioChange)
        try c.encode(invertY, forKey: .invertY)
        try c.encode(doubleTapInterval, forKey: .doubleTapInterval)
        if !sensitivity.isNormal { try c.encode(sensitivity, forKey: .sensitivity) }
        if palmRejection != .off { try c.encode(palmRejection, forKey: .palmRejection) }
        if haptics != .off { try c.encode(haptics, forKey: .haptics) }
    }

    /// The distance at which a pinch, a spread, a rotation and a turn give way to a swipe: the swipe distance as it was
    /// before any step (ADR-0047). The swipes, edge swipes and slides use `swipeMinDistance`, the stepped one.
    public var giveWayDistance: Double { swipeGiveWayDistance ?? swipeMinDistance }

    /// The change of the spread a pinch or a spread of `fingers` fingers needs (and that a swipe of that many fingers
    /// fails at): the same for every count unless a step set another one for 3-5 fingers (ADR-0047).
    public func pinchChange(fingers: Int) -> Double {
        fingers >= 3 ? (pinchMinRatioChangeManyFingers ?? pinchMinRatioChange) : pinchMinRatioChange
    }

    public init(from decoder: Decoder) throws {
        let d = GestureSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tapMaxDuration = try c.decodeIfPresent(Double.self, forKey: .tapMaxDuration) ?? d.tapMaxDuration
        tapMaxMovement = try c.decodeIfPresent(Double.self, forKey: .tapMaxMovement) ?? d.tapMaxMovement
        swipeMinDistance = try c.decodeIfPresent(Double.self, forKey: .swipeMinDistance) ?? d.swipeMinDistance
        pinchMinRatioChange = try c.decodeIfPresent(Double.self, forKey: .pinchMinRatioChange) ?? d.pinchMinRatioChange
        invertY = try c.decodeIfPresent(Bool.self, forKey: .invertY) ?? d.invertY
        // Added after schema version 1 as an optional key (#55).
        doubleTapInterval = try c.decodeIfPresent(Double.self, forKey: .doubleTapInterval) ?? d.doubleTapInterval
        edgeSlide = d.edgeSlide
        taps = d.taps
        clicks = d.clicks
        swipes = d.swipes
        rotate = d.rotate
        hold = d.hold
        tipTap = d.tipTap
        continuous = d.continuous
        shapes = d.shapes
        // Lenient: a missing, unreadable or unknown value is the default (#62).
        sensitivity = (try? c.decodeIfPresent(GestureSensitivity.self, forKey: .sensitivity)) ?? d.sensitivity
        palmRejection = (try? c.decodeIfPresent(PalmRejection.self, forKey: .palmRejection)) ?? d.palmRejection
        haptics = (try? c.decodeIfPresent(HapticFeedbackMode.self, forKey: .haptics)) ?? d.haptics
    }
}

/// config.json
public struct AppSettings: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var activeProfile: String
    public var showHUD: Bool
    /// Bundle IDs where Dexterity does nothing at all (games, remote desktop).
    public var excludedApps: [String]
    public var gestures: GestureSettings
    /// True once launch at login was turned on by default after the first successful setup
    /// (LaunchAtLoginDefault), or once the user chose for themselves. Never auto-enabled again after that.
    /// The on/off state itself is not stored here: the system owns it.
    public var launchAtLoginDefaultApplied: Bool
    /// Crash logs written up to this moment were already offered as a report, sent or not (#10).
    /// Missing (an older file, or the first launch with crash reports) means "now": crashes from
    /// before are never brought up.
    public var crashReportsShownUntil: Timestamp?

    public init(
        schemaVersion: Int = ConfigSchema.currentVersion,
        activeProfile: String = "default",
        showHUD: Bool = true,
        excludedApps: [String] = [],
        gestures: GestureSettings = GestureSettings(),
        launchAtLoginDefaultApplied: Bool = false,
        crashReportsShownUntil: Timestamp? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.activeProfile = activeProfile
        self.showHUD = showHUD
        self.excludedApps = excludedApps
        self.gestures = gestures
        self.launchAtLoginDefaultApplied = launchAtLoginDefaultApplied
        self.crashReportsShownUntil = crashReportsShownUntil
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, activeProfile, showHUD, excludedApps, gestures, launchAtLoginDefaultApplied
        case crashReportsShownUntil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? ConfigSchema.currentVersion
        activeProfile = try c.decodeIfPresent(String.self, forKey: .activeProfile) ?? "default"
        showHUD = try c.decodeIfPresent(Bool.self, forKey: .showHUD) ?? true
        excludedApps = try c.decodeIfPresent([String].self, forKey: .excludedApps) ?? []
        gestures = try c.decodeIfPresent(GestureSettings.self, forKey: .gestures) ?? GestureSettings()
        // Added after schema version 1 as an optional key: a missing key means "not yet applied".
        launchAtLoginDefaultApplied = try c.decodeIfPresent(Bool.self, forKey: .launchAtLoginDefaultApplied) ?? false
        // Added after schema version 1 as an optional key. A value that cannot be read counts as missing.
        crashReportsShownUntil = (try? c.decodeIfPresent(Timestamp.self, forKey: .crashReportsShownUntil)) ?? nil
    }
}

/// A moment in time, written as readable ISO 8601 text ("2026-12-17T00:07:15Z") instead of
/// JSONEncoder's default number of seconds, so config files stay readable (ADR-0004).
public struct Timestamp: Codable, Hashable, Comparable, Sendable {
    public var date: Date

    public init(_ date: Date) {
        self.date = date
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let date = Self.formatter().date(from: text) ?? Self.plainFormatter().date(from: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an ISO 8601 date"))
        }
        self.date = date
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(Self.formatter().string(from: date))
    }

    public static func < (lhs: Timestamp, rhs: Timestamp) -> Bool { lhs.date < rhs.date }

    /// With fractions of a second, so a crash a moment after the mark is still newer.
    private static func formatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    /// Hand-written dates without fractions.
    private static func plainFormatter() -> ISO8601DateFormatter {
        ISO8601DateFormatter()
    }
}

/// modules/<id>.json
public struct ModuleSettings: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var enabled: Bool
    /// Module-specific options. Typed decoding is the module's job.
    public var options: [String: String]

    public init(schemaVersion: Int = ConfigSchema.currentVersion, enabled: Bool = true, options: [String: String] = [:]) {
        self.schemaVersion = schemaVersion
        self.enabled = enabled
        self.options = options
    }

    enum CodingKeys: String, CodingKey { case schemaVersion, enabled, options }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? ConfigSchema.currentVersion
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        options = try c.decodeIfPresent([String: String].self, forKey: .options) ?? [:]
    }
}

/// rules/<profile>.json
///
/// Rules are read one by one (#21, ADR-0030): a rule this version cannot read goes to `unreadableRules`
/// instead of making the whole file broken, and is written back unchanged when the file is saved.
/// A file that is not JSON, not an object, or whose `rules` is not an array still fails as a whole.
public struct RuleFile: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var profile: String
    /// The rules that can run. Unreadable ones are never here.
    public var rules: [Rule]
    /// Rules from the file that could not be read. Never run; kept and saved back as they were.
    public var unreadableRules: [UnreadableRule]

    public init(
        schemaVersion: Int = ConfigSchema.currentVersion,
        profile: String,
        rules: [Rule],
        unreadableRules: [UnreadableRule] = []
    ) {
        self.schemaVersion = schemaVersion
        self.profile = profile
        self.rules = rules
        self.unreadableRules = unreadableRules
    }

    enum CodingKeys: String, CodingKey { case schemaVersion, profile, rules }

    /// The profile used when config.json names one that cannot be a file name.
    public static let defaultProfile = "default"
    /// In UTF-8 bytes: "<name>.json" must fit the 255 bytes a file name may have.
    public static let maxProfileNameBytes = 250

    /// Whether `name` can name `rules/<name>.json` and nothing outside `rules/`: not empty, no spaces at
    /// either end, not starting with a dot (`..`, hidden files), no `/`, `\`, `:` or control characters, at
    /// most `maxProfileNameBytes` UTF-8 bytes. The name comes from config.json, which any program can edit.
    public static func isValidProfileName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= maxProfileNameBytes, !name.hasPrefix("."),
              name.trimmingCharacters(in: .whitespacesAndNewlines) == name else { return false }
        return !name.unicodeScalars.contains { scalar in
            scalar == "/" || scalar == "\\" || scalar == ":"
                || CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? ConfigSchema.currentVersion
        profile = try c.decodeIfPresent(String.self, forKey: .profile) ?? "default"
        rules = []
        unreadableRules = []
        guard c.contains(.rules), try !c.decodeNil(forKey: .rules) else { return }
        var list = try c.nestedUnkeyedContainer(forKey: .rules)
        var failed: [(position: Int, slot: UnreadableRule.Slot, error: Error, path: [CodingKey])] = []
        while !list.isAtEnd {
            let position = list.currentIndex
            let slotPath = list.codingPath + [IndexKey(intValue: position)]
            let slot = try list.decode(UnreadableRule.Slot.self)
            switch slot.result {
            case .success(let rule):
                rules.append(rule)
            case .failure(let error):
                failed.append((position, slot, error, slotPath))
            }
        }
        // Rules that have no value to be written back from keep their text (#137), if the file's bytes are at hand and
        // as many elements are found in them as were read.
        var texts: [String] = []
        if failed.contains(where: { $0.slot.json == nil }), let source = decoder.userInfo[.ruleFileSource] as? Data,
           let found = RuleElementTexts.read(source), found.count == list.currentIndex {
            texts = found
        }
        unreadableRules = failed.map { item in
            UnreadableRule(position: item.position, slot: item.slot, error: item.error, slotPath: item.path,
                           text: item.slot.json == nil && !texts.isEmpty ? texts[item.position] : nil)
        }
        rules = Rule.withUniqueIDs(rules)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(profile, forKey: .profile)
        var list = c.nestedUnkeyedContainer(forKey: .rules)
        for element in mergedRules {
            switch element {
            case .rule(let rule): try list.encode(rule)
            case .raw(let json): try list.encode(json)
            case .text(let text):
                // Only `fileData` can put it back; anything else must fail rather than lose the rule.
                guard let placeholders = encoder.userInfo[.ruleTextPlaceholders] as? RuleTextPlaceholders else {
                    throw EncodingError.invalidValue(text, .init(codingPath: list.codingPath, debugDescription: "use fileData"))
                }
                try list.encode(placeholders.add(text))
            }
        }
    }

    /// The bytes of the rules file: `encoder`'s output, with each rule that is kept as text put back as it was.
    public func fileData(using encoder: JSONEncoder) throws -> Data {
        let placeholders = RuleTextPlaceholders()
        encoder.userInfo[.ruleTextPlaceholders] = placeholders
        let data = try encoder.encode(self)
        guard !placeholders.texts.isEmpty else { return data }
        // The tokens stand in `data` in the order they were added: one pass.
        var file = Data(), from = data.startIndex
        for (token, text) in placeholders.texts {
            guard let range = data.range(of: Data("\"\(token)\"".utf8), in: from..<data.endIndex) else {
                throw EncodingError.invalidValue(token, .init(codingPath: [], debugDescription: "a kept rule was lost"))
            }
            file.append(data[from..<range.lowerBound])
            file.append(Data(text.utf8))
            from = range.upperBound
        }
        file.append(data[from...])
        return file
    }

    private enum Element {
        case rule(Rule)
        case raw(RawJSON)
        case text(String)
    }

    /// Readable rules in their order, with each unreadable rule put back at its index (or after the last
    /// rule, if fewer are left). Without edits this is exactly the order of the file. Unreadable rules
    /// keep their order among themselves, also when several land at the same index.
    private var mergedRules: [Element] {
        mergedLayout.map { $0.element }
    }

    /// The merged list, and for each saved unreadable rule its index in `unreadableRules`.
    private var mergedLayout: [(element: Element, unreadable: Int?)] {
        var result: [(element: Element, unreadable: Int?)] = rules.map { (.rule($0), nil) }
        let ordered = unreadableRules.enumerated().sorted {
            ($0.element.position, $0.offset) < ($1.element.position, $1.offset)
        }
        var lastInsert = -1
        for (offset, unreadable) in ordered {
            // Rules with nothing to write (see `UnreadableRule.text`) are left out.
            guard let element = unreadable.json.map(Element.raw) ?? unreadable.text.map(Element.text) else { continue }
            let index = max(min(max(unreadable.position, 0), result.count), lastInsert + 1)
            result.insert((element, offset), at: index)
            lastInsert = index
        }
        return result
    }

    /// Removes the unreadable rule `id` names (#26), so the next save leaves it out of the file. Every
    /// other rule, readable or not, keeps its place. Returns false, changing nothing, if no unreadable
    /// rule is at that position with that content: the caller's list is out of date.
    ///
    /// Positions must be those of the file as last read or saved, as the engine keeps them
    /// (`unreadableRulesAsSaved`).
    @discardableResult
    public mutating func removeUnreadableRule(_ id: UnreadableRuleID) -> Bool {
        guard let index = unreadableRules.firstIndex(where: { $0.id == id }) else { return false }
        let removed = unreadableRules.remove(at: index)
        // The rules after it move up one place in the file.
        for i in unreadableRules.indices where unreadableRules[i].position > removed.position {
            unreadableRules[i].position -= 1
        }
        return true
    }

    /// The unreadable rules as `encode` writes them: with the index each has in the saved file, in file
    /// order, without those that cannot be written back. Reading the saved file gives exactly these.
    public var unreadableRulesAsSaved: [UnreadableRule] {
        mergedLayout.enumerated().compactMap { index, item in
            guard let offset = item.unreadable else { return nil }
            var rule = unreadableRules[offset]
            rule.position = index
            return rule
        }
    }

    private struct IndexKey: CodingKey {
        let intValue: Int?
        var stringValue: String { "Index \(intValue ?? 0)" }
        init(intValue: Int) { self.intValue = intValue }
        init?(stringValue: String) { nil }
    }

    /// Rules on first launch. Their names are written into the user's file once, in the app's language
    /// at that moment (#41); from then on they are the user's names and never translated again. Users whose
    /// file was written before a rule was added here find it under Add Ready-Made Rule (`readyMadeRules`): the
    /// file is never changed behind their back (#56, ADR-0040).
    public static var defaultRules: RuleFile {
        RuleFile(profile: "default", rules: [
            Rule(
                name: Action.quitFrontApp.title,
                // Off: four fingers resting or tapping by accident would quit a new user's app (#11).
                enabled: false,
                trigger: .trackpadTap(fingers: 4),
                exceptApps: ["com.apple.finder"],
                actions: [.quitFrontApp]
            ),
            Rule(
                name: Action.closeFrontWindow.title,
                // Off: a 4-finger swipe down is often taken by App Exposé.
                enabled: false,
                trigger: .trackpadSwipe(fingers: 4, direction: .down),
                actions: [.closeFrontWindow]
            ),
            // Edge sliders (#65): off, so nothing is armed and no pointer or level is touched until switched on.
            Rule(
                name: Action.adjustLevel(level: .brightness).title,
                enabled: false,
                trigger: .trackpadEdgeSlide(edge: SystemLevel.brightness.defaultEdge),
                actions: [.adjustLevel(level: .brightness)]
            ),
            Rule(
                name: Action.adjustLevel(level: .volume).title,
                enabled: false,
                trigger: .trackpadEdgeSlide(edge: SystemLevel.volume.defaultEdge),
                actions: [.adjustLevel(level: .volume)]
            ),
            // A turn with three fingers changes the volume like a knob (#86, ADR-0044): off, so no rotation is taken
            // from a user's rules and no level is touched until it is switched on.
            Rule(
                name: Loc.string("Adjust volume with a 3-finger turn", comment: "Name of a ready-made rule: three fingers turn on the trackpad like a knob and the volume follows, clockwise is louder. Written once into the user's rules file."),
                enabled: false,
                trigger: .trackpadTurn(fingers: 3),
                actions: [.adjustLevel(level: .volume)]
            ),
            // Window switching (#88, ADR-0044): off, so no slide is taken from a user's rules and no list of windows is
            // made until it is switched on. Five fingers: macOS has no five-finger swipe in its settings.
            Rule(
                name: Loc.string("Switch windows with a 5-finger slide left and right", comment: "Name of a ready-made rule: five fingers slide left and right on the trackpad and a list of the open windows follows them; lifting the fingers brings the selected window to the front. Written once into the user's rules file."),
                enabled: false,
                trigger: .trackpadSlide(fingers: 5, axis: .horizontal),
                actions: [.switchWindows(style: .windows, pick: .lift)]
            ),
            // Middle click (#56, ADR-0040): off, so no click is ever kept back until the user turns it on.
            Rule(
                name: Loc.string("Middle click with a 3-finger tap", comment: "Name of a ready-made rule: a tap with three fingers makes a middle click. Written once into the user's rules file."),
                enabled: false,
                trigger: .trackpadTap(fingers: 3),
                actions: [.middleClick]
            ),
            Rule(
                name: Loc.string("Middle click with a 3-finger click", comment: "Name of a ready-made rule: clicking the trackpad with three fingers makes a middle click instead of the normal click. Written once into the user's rules file."),
                enabled: false,
                trigger: .trackpadClick(fingers: 3),
                actions: [.middleClick],
                suppressClick: true
            ),
            Rule(
                name: SnapPosition.leftHalf.actionTitle,
                trigger: .keyboardShortcut(combo: KeyCombo(key: "left", modifiers: [.ctrl, .opt])),
                actions: [.snapWindow(position: .leftHalf)]
            ),
            Rule(
                name: SnapPosition.rightHalf.actionTitle,
                trigger: .keyboardShortcut(combo: KeyCombo(key: "right", modifiers: [.ctrl, .opt])),
                actions: [.snapWindow(position: .rightHalf)]
            ),
            Rule(
                name: SnapPosition.maximize.actionTitle,
                trigger: .keyboardShortcut(combo: KeyCombo(key: "return", modifiers: [.ctrl, .opt])),
                actions: [.snapWindow(position: .maximize)]
            ),
            Rule(
                name: SnapPosition.center.actionTitle,
                trigger: .keyboardShortcut(combo: KeyCombo(key: "c", modifiers: [.ctrl, .opt])),
                actions: [.snapWindow(position: .center)]
            )
        ])
    }
}

extension RuleFile {
    /// The ready-made rules (`defaultRules`) that `rules` does not have yet: none of its rules does the same
    /// (same fingerprint: trigger, apps, actions, and for a click whether it keeps back the normal click). The
    /// Rules window offers them; adding one saves a copy with a new id, off, as the user's own rule (#56).
    public static func readyMadeRules(missingFrom rules: [Rule]) -> [Rule] {
        let present = Set(rules.map(\.fingerprint))
        return defaultRules.rules.filter { !present.contains($0.fingerprint) }
    }
}

/// Upgrades older files. Each step takes raw JSON of version N and returns version N+1.
public enum ConfigMigrations {
    public typealias Step = (_ json: [String: Any]) -> [String: Any]

    /// steps[n] migrates version n -> n+1. Empty while we are at version 1.
    public static let steps: [Int: Step] = [:]

    public static func migrate(_ json: [String: Any]) -> [String: Any] {
        var current = json
        var version = current["schemaVersion"] as? Int ?? 1
        while version < ConfigSchema.currentVersion, let step = steps[version] {
            current = step(current)
            version += 1
            current["schemaVersion"] = version
        }
        return current
    }
}
