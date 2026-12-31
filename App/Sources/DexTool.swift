import SwiftUI
import DexterityCore
import DexterityEngine

/// The doors for other programs (ADR-0069, ADR-0073): the `dex` command, AI agents through `Dexterity mcp`, and HTTP on this
/// Mac. Each is the app's own binary or server, each off until switched on in General.
struct DexAccess {
    enum Door: String, CaseIterable {
        case commandLine = "commandLineTool"
        case agents = "agentAccess"
        case http = "httpAccess"
    }

    var isOn: (Door) -> Bool = { _ in false }
    var set: @MainActor (Door, Bool, Engine) -> Void = { _, _, _ in }
    /// Opens the doors that are on, at launch.
    var open: @MainActor (Engine) -> Void = { _ in }
    /// The token every HTTP request carries, to paste where it is needed.
    var copyToken: () -> Void = {}

    @MainActor private static var socket: DexSocket.Server?
    @MainActor private static var web: DexHTTPServer?
    @MainActor private static let question = AgentQuestion()

    static var live: DexAccess {
        DexAccess(isOn: { UserDefaults.standard.bool(forKey: $0.rawValue) }, set: { door, on, engine in
            UserDefaults.standard.set(on, forKey: door.rawValue)
            if door == .http { openWeb(engine) } else { openSocket(engine) }
        }, open: { engine in
            openSocket(engine)
            openWeb(engine)
        }, copyToken: {
            guard let token = DexToken.load() else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(token, forType: .string)
        })
    }

    private static func on(_ door: Door) -> Bool { UserDefaults.standard.bool(forKey: door.rawValue) }

    /// One socket for `dex` and for agents: there while either is on.
    @MainActor private static func openSocket(_ engine: Engine) {
        socket?.stop()
        socket = nil
        guard on(.commandLine) || on(.agents) else { return }
        let commandLine = on(.commandLine)
        let answer: @MainActor (DexRequest) -> DexReply = { [weak engine] request in
            guard commandLine else { return DexReply(ok: false, text: "The dex command is switched off (General).") }
            return engine?.answer(request) ?? DexReply(ok: false, text: "")
        }
        var agentAnswer: (@MainActor (DexRequest, @escaping (DexReply) -> Void) -> Void)?
        if on(.agents) {
            agentAnswer = { [weak engine] request, done in answerAgent(request, engine, done) }
        }
        let made = DexSocket.Server(answer: answer, agentAnswer: agentAnswer)
        if made.start() { socket = made }
    }

    /// Reading is free; whatever runs or changes is asked of the user first.
    @MainActor private static func answerAgent(_ request: DexRequest, _ engine: Engine?, _ done: @escaping (DexReply) -> Void) {
        guard let engine else { return done(DexReply(ok: false, text: "")) }
        switch request {
        case .status, .list:
            done(engine.answer(request))
        case .run, .awake, .sleep:
            question.ask(request) { [weak engine] allowed in
                guard allowed, let engine, on(.agents) else { return done(DexReply(ok: false, text: "The user did not allow it.")) }
                done(engine.answer(request))
            }
        }
    }

    @MainActor private static func openWeb(_ engine: Engine) {
        web?.stop()
        web = nil
        guard on(.http), let token = DexToken.load() else { return }
        let made = DexHTTPServer(token: token) { [weak engine] request in
            engine?.answer(request, from: .http) ?? DexReply(ok: false, text: "")
        }
        if made.start() { web = made }
    }

    /// `Dexterity dex …` asks the running app, prints the answer and exits; `Dexterity mcp` does the same for an AI agent
    /// over stdin and stdout until they close. Both before anything of this app is made.
    static func runIfRequested(_ arguments: [String] = Swift.CommandLine.arguments) {
        guard arguments.count > 1 else { return }
        if arguments[1] == "mcp" {
            let server = MCPServer { DexSocket.ask($0, asAgent: true) }
            while let line = readLine() {
                guard let reply = server.answer(line) else { continue }
                print(reply)
                fflush(stdout)
            }
            exit(0)
        }
        guard arguments[1] == "dex" else { return }
        let reply = DexSocket.ask(Array(arguments.dropFirst(2)))
        if !reply.text.isEmpty { print(reply.text) }
        exit(reply.ok ? 0 : 1)
    }

    private static var executable: String {
        Bundle.main.executablePath ?? "/Applications/Dexterity.app/Contents/MacOS/Dexterity"
    }

    /// The line that makes `dex` a command in a shell, for this copy of the app.
    static var alias: String { "alias dex='\"\(executable)\" dex'" }

    /// The line that adds Dexterity to Claude Code; other agents take the same program and argument.
    static var agentCommand: String { "claude mcp add dexterity -- \"\(executable)\" mcp" }

    static var address: String { "http://127.0.0.1:\(DexHTTP.defaultPort)/dex" }
}

/// General → Command line and other programs.
struct DexSettingsSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var isOn: Set<DexAccess.Door> = []

    var body: some View {
        Section {
            toggle(.commandLine) {
                Text("Answer the dex command", comment: "General → Command line: switch. “dex” is the name of the command and stays as it is.")
            }
            if isOn.contains(.commandLine) { code(DexAccess.alias) }
            toggle(.agents) {
                Text("Answer AI agents (MCP)", comment: "General → Command line: switch. MCP is the name of a protocol and stays as it is.")
            }
            if isOn.contains(.agents) {
                code(DexAccess.agentCommand)
                Text("Dexterity asks you before an agent runs a rule or changes anything.", comment: "Note under the switch for AI agents.")
                    .font(Look.noteFont)
                    .foregroundStyle(.secondary)
            }
            toggle(.http) {
                Text("Answer HTTP requests on this Mac", comment: "General → Command line: switch.")
            }
            if isOn.contains(.http) {
                code(DexAccess.address)
                Button("Copy Token") { model.system.dex.copyToken() }
            }
        } header: {
            Text("Command line and other programs", comment: "General: heading of the settings of the dex command, AI agents and HTTP.")
        } footer: {
            Text("They can see whether Dexterity is paused, run rules that allow being run from outside and keep the Mac awake, and no more. Rules that run code never run over HTTP.", comment: "General → Command line: what they can do.")
        }
        .onAppear { isOn = Set(DexAccess.Door.allCases.filter(model.system.dex.isOn)) }
    }

    private func toggle(_ door: DexAccess.Door, @ViewBuilder label: () -> Text) -> some View {
        Toggle(isOn: Binding(get: { isOn.contains(door) }, set: { on in
            if on { isOn.insert(door) } else { isOn.remove(door) }
            model.system.dex.set(door, on, model.engine)
        }), label: label)
    }

    private func code(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 12, design: .monospaced))
            .textSelection(.enabled)
    }
}
