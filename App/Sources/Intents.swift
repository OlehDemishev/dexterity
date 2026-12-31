import AppIntents
import DexterityCore
import DexterityEngine

/// Actions for the Shortcuts app (step 5). They ask the engine exactly what the `dex` command line asks (ADR-0069), so a
/// shortcut can run only rules that allow being run from outside.
enum DexterityIntents {
    /// Set as the app starts. nil in checks and tools: the actions then do nothing.
    @MainActor static weak var engine: Engine?

    struct Refused: Error, CustomLocalizedStringResourceConvertible {
        var reason: String
        // Already in the user's language: not a key of the catalog.
        var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: reason) }
    }

    @MainActor static func ask(_ request: DexRequest) throws {
        let reply = engine?.answer(request) ?? DexReply(ok: false, text: "")
        if !reply.ok { throw Refused(reason: reply.text) }
    }
}

enum AwakeChoice: String, AppEnum {
    case quarterHour, hour, twoHours, untilOff

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Duration")
    static let caseDisplayRepresentations: [AwakeChoice: DisplayRepresentation] = [
        .quarterHour: "15 minutes",
        .hour: "1 hour",
        .twoHours: "2 hours",
        .untilOff: "Until switched off"
    ]
}

struct RunRuleIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Rule"
    static let description = IntentDescription("Runs a rule that allows being run from outside.")

    @Parameter(title: "Rule Name") var name: String

    @MainActor func perform() async throws -> some IntentResult {
        try DexterityIntents.ask(.run(name: name))
        return .result()
    }
}

struct KeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Keep Mac Awake"
    static let description = IntentDescription("Keeps the Mac awake with Keep Awake.")

    @Parameter(title: "Duration", default: .untilOff) var duration: AwakeChoice

    @MainActor func perform() async throws -> some IntentResult {
        try DexterityIntents.ask(.awake(KeepAwakeDuration(rawValue: duration.rawValue) ?? .untilOff))
        return .result()
    }
}

struct LetSleepIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Keeping Mac Awake"
    static let description = IntentDescription("Ends what Keep Mac Awake started.")

    @MainActor func perform() async throws -> some IntentResult {
        try DexterityIntents.ask(.sleep)
        return .result()
    }
}
