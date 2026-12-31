import SwiftUI
import DexterityCore
import DexterityEngine

/// The `dex` command line (ADR-0069): the app's own binary, run with `dex` as its first argument, and the switch in General
/// that lets the running app answer it. Off until switched on.
struct DexAccess {
    var isOn: () -> Bool = { false }
    var set: @MainActor (Bool, Engine) -> Void = { _, _ in }

    static let defaultsKey = "commandLineTool"

    @MainActor private static var server: DexSocket.Server?

    static var live: DexAccess {
        DexAccess(isOn: { UserDefaults.standard.bool(forKey: defaultsKey) }, set: { on, engine in
            UserDefaults.standard.set(on, forKey: defaultsKey)
            server?.stop()
            server = nil
            guard on else { return }
            let made = DexSocket.Server { [weak engine] request in
                engine?.answer(request) ?? DexReply(ok: false, text: "")
            }
            if made.start() { server = made }
        })
    }

    /// `Dexterity dex …`: asks the running app, prints the answer and exits before anything of this one is made.
    static func runIfRequested(_ arguments: [String] = Swift.CommandLine.arguments) {
        guard arguments.count > 1, arguments[1] == "dex" else { return }
        let reply = DexSocket.ask(Array(arguments.dropFirst(2)))
        if !reply.text.isEmpty { print(reply.text) }
        exit(reply.ok ? 0 : 1)
    }

    /// The line that makes `dex` a command in a shell, for this copy of the app.
    static var alias: String {
        "alias dex='\"\(Bundle.main.executablePath ?? "/Applications/Dexterity.app/Contents/MacOS/Dexterity")\" dex'"
    }
}

/// General → Command line.
struct DexSettingsSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var isOn = false

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { isOn }, set: { on in
                isOn = on
                model.system.dex.set(on, model.engine)
            })) {
                Text("Answer the dex command", comment: "General → Command line: switch. “dex” is the name of the command and stays as it is.")
            }
            if isOn {
                Text(verbatim: DexAccess.alias)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
            }
        } header: {
            Text("Command line", comment: "General: heading of the settings of the dex command.")
        } footer: {
            Text("Scripts can see whether Dexterity is paused, run rules that allow being run from outside and keep the Mac awake. Add the line above to your shell to use it as dex.", comment: "General → Command line: what it does. “dex” is the name of the command.")
        }
        .onAppear { isOn = model.system.dex.isOn() }
    }
}
