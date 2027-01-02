import SwiftUI
import DexterityCore
import DexterityEngine

/// Installed packages of Homebrew: upgrade and uninstall, one command at a time (ADR-0075).
@MainActor
final class HomebrewModel: ObservableObject {
    @Published private(set) var packages: [BrewPackage]?
    @Published private(set) var busy = false
    @Published private(set) var failure: String?
    @Published var query = ""
    private let access: BrewAccess

    init(access: BrewAccess = BrewAccess()) { self.access = access }

    var found: [BrewPackage] {
        let all = packages ?? []
        let matching = query.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(query) }
        // What can be upgraded comes first.
        return matching.filter { $0.newer != nil } + matching.filter { $0.newer == nil }
    }

    func load() {
        guard !busy else { return }
        busy = true
        access.list { [weak self] list in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.packages = list
                    self?.busy = false
                }
            }
        }
    }

    func run(_ operation: BrewOperation) {
        guard !busy else { return }
        busy = true
        failure = nil
        access.run(operation) { [weak self] ok, output in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.busy = false
                    self.failure = ok ? nil : output
                    self.load()
                }
            }
        }
    }
}

struct HomebrewView: View {
    @ObservedObject var model: HomebrewModel
    @State private var asked: BrewPackage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(text: $model.query) { Text("Search", comment: "Placeholder of a search field.") }
                    .textFieldStyle(.roundedBorder)
                if model.busy { ProgressView().controlSize(.small) }
            }
            List(model.found) { package in
                HStack {
                    VStack(alignment: .leading) {
                        Text(verbatim: package.name).lineLimit(1).help(Text(verbatim: package.name))
                        Text(verbatim: package.newer.map { "\(package.latest) → \($0)" } ?? package.version)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if package.newer != nil {
                        Button { model.run(.upgrade(package)) } label: { Text("Upgrade", comment: "Button: install the newer version of a package.") }
                            .disabled(model.busy)
                    }
                    Button { asked = package } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .disabled(model.busy)
                        .accessibilityLabel(Text("Uninstall", comment: "Button: remove a Homebrew package."))
                }
            }
            .overlay {
                if model.packages == nil, !model.busy {
                    Text("Homebrew was not found.", comment: "Homebrew window when Homebrew is not installed or does not answer.")
                        .foregroundStyle(.secondary)
                }
            }
            if let failure = model.failure {
                WarningLabel(String(localized: "Homebrew reported an error:", comment: "Homebrew window: warning above what brew said."))
                ScrollView { Text(verbatim: failure).font(.caption.monospaced()).textSelection(.enabled) }
                    .frame(maxHeight: 100)
            }
            HStack {
                Button { model.run(.update) } label: { Text("Check for Updates", comment: "Homebrew window: button that runs brew update.") }
                Spacer()
                Button { model.run(.upgradeAll) } label: { Text("Upgrade All", comment: "Homebrew window: button that runs brew upgrade.") }
                    .disabled(!(model.packages ?? []).contains { $0.newer != nil })
            }
            .disabled(model.busy || model.packages == nil)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.load() }
        .confirmationDialog(
            Text("Uninstall “\(asked?.name ?? "")”?", comment: "Question before a Homebrew package is removed; the value is its name."),
            isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked
        ) { package in
            Button(role: .destructive) { model.run(.uninstall(package)) } label: { Text("Uninstall", comment: "Button: remove a Homebrew package.") }
        }
    }
}
