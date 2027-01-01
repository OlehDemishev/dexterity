import AppKit
import SwiftUI
import DexterityCore

/// An app the Command Bar can open.
struct CommandBarApp: Equatable {
    var name: String
    var url: URL
}

/// The apps of this Mac as the Command Bar sees them. The default finds and opens nothing.
struct CommandBarAccess {
    var apps: () -> [CommandBarApp] = { [] }
    var open: (URL) -> Void = { _ in }

    static var live: CommandBarAccess {
        CommandBarAccess(apps: {
            let home = FileManager.default.homeDirectoryForCurrentUser
            return ["/Applications", "/System/Applications", "/System/Applications/Utilities", home.appendingPathComponent("Applications").path]
                .flatMap { folder -> [CommandBarApp] in
                    let entries = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder),
                                                                                includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
                    return entries.filter { $0.pathExtension == "app" }
                        .map { CommandBarApp(name: FileManager.default.displayName(atPath: $0.path), url: $0) }
                }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }, open: { NSWorkspace.shared.openApplication(at: $0, configuration: NSWorkspace.OpenConfiguration()) })
    }
}

/// One thing the Command Bar offers.
struct CommandBarEntry: Identifiable {
    enum Kind: Equatable {
        case rule(String)
        case utility(Utility)
        case app(URL)
    }

    var id: String
    var title: String
    var kind: Kind
}

/// One field for saved rules, utilities and apps (ADR-0075).
@MainActor
final class CommandBarModel: ObservableObject {
    @Published var query = "" { didSet { selection = 0 } }
    @Published private(set) var entries: [CommandBarEntry] = []
    @Published var selection = 0
    private let access: CommandBarAccess

    init(access: CommandBarAccess = CommandBarAccess()) { self.access = access }

    var found: [CommandBarEntry] { CommandBarSearch.found(entries, query: query, name: \.title) }

    /// A new opening: rules as they are now, the field empty.
    func open(rules: [Rule]) {
        var seen = Set<String>()
        // A rule is run by its name: of two with one name only the first is offered.
        let runnable = rules.filter { $0.enabled && !$0.name.isEmpty && !$0.trigger.isContinuous && seen.insert($0.name).inserted }
        entries = runnable.map { CommandBarEntry(id: "rule:" + $0.name, title: $0.name, kind: .rule($0.name)) }
            + Utility.allCases.filter { $0 != .commandBar }.map { CommandBarEntry(id: "utility:" + $0.rawValue, title: $0.name, kind: .utility($0)) }
            + access.apps().map { CommandBarEntry(id: "app:" + $0.url.path, title: $0.name, kind: .app($0.url)) }
        query = ""
    }

    func move(by step: Int) {
        let count = found.count
        if count > 0 { selection = min(max(selection + step, 0), count - 1) }
    }

    var selected: CommandBarEntry? {
        let found = self.found
        return found.indices.contains(selection) ? found[selection] : nil
    }

    func openApp(_ url: URL) { access.open(url) }
}

struct CommandBarView: View {
    @ObservedObject var model: CommandBarModel
    var choose: (CommandBarEntry) -> Void
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 10) {
            TextField(text: $model.query) { Text("Search rules, tools and apps", comment: "Command Bar: placeholder of its field.") }
                .textFieldStyle(.roundedBorder)
                .focused($typing)
                .onSubmit { if let entry = model.selected { choose(entry) } }
                .onKeyPress(.downArrow) { model.move(by: 1); return .handled }
                .onKeyPress(.upArrow) { model.move(by: -1); return .handled }
            ScrollViewReader { scroll in
                List(Array(model.found.enumerated()), id: \.element.id) { index, entry in
                    Button { choose(entry) } label: {
                        HStack {
                            icon(entry.kind).frame(width: 20, height: 20)
                            Text(verbatim: VisibleText.make(entry.title).text).lineLimit(1)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(index == model.selection ? Color.accentColor.opacity(0.25) : Color.clear)
                    .accessibilityAddTraits(index == model.selection ? .isSelected : [])
                }
                .onChange(of: model.selection) { if let entry = model.selected { scroll.scrollTo(entry.id) } }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { typing = true }
    }

    @ViewBuilder private func icon(_ kind: CommandBarEntry.Kind) -> some View {
        switch kind {
        case .rule: Image(systemName: "bolt")
        case .utility: Image(systemName: "wrench.and.screwdriver")
        case .app(let url): Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        }
    }
}
