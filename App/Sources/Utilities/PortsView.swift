import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// The listening ports of this Mac, read when the window comes and when asked (ADR-0075).
@MainActor
final class PortsModel: ObservableObject {
    @Published private(set) var ports: [RunningPort] = []
    @Published private(set) var reading = false
    @Published private(set) var failed = false
    @Published private(set) var notStopped = false
    @Published var query = ""
    private let access: PortAccess

    init(access: PortAccess = PortAccess()) { self.access = access }

    var found: [RunningPort] {
        let ids = Set(PortList.found(ports.map(\.entry), query: query).map(\.id))
        return ports.filter { ids.contains($0.id) }
    }

    func refresh() {
        guard !reading else { return }
        reading = true
        access.list { [weak self] list in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.reading = false
                    self.failed = list == nil
                    if let list { self.ports = list }
                }
            }
        }
    }

    func stop(_ port: RunningPort) {
        notStopped = !access.stop(port)
        // A moment for the process to end before the list is read again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
    }
}

struct PortsView: View {
    @ObservedObject var model: PortsModel
    @State private var asked: RunningPort?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(text: $model.query) { Text("Search", comment: "Placeholder of a search field.") }
                    .textFieldStyle(.roundedBorder)
                Button { model.refresh() } label: { Text("Refresh", comment: "Button: read the list again.") }
                    .disabled(model.reading)
            }
            List(model.found) { port in
                HStack {
                    Text(verbatim: String(port.entry.port)).monospacedDigit().frame(width: 60, alignment: .leading)
                    VStack(alignment: .leading) {
                        Text(verbatim: VisibleText.make(port.entry.processName).text).lineLimit(1)
                        Text(verbatim: "\(port.entry.protocolName) · \(port.entry.address) · \(port.entry.pid)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if port.entry.listensOnAllInterfaces {
                        Image(systemName: "network")
                            .help(Text("Other computers on the network can reach this port.", comment: "Ports window: tooltip of a sign."))
                            .accessibilityLabel(Text("Other computers on the network can reach this port.", comment: "Ports window: tooltip of a sign."))
                    }
                    if let url = port.entry.browserURL {
                        Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "safari") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("Open in Browser", comment: "Button: open a local address in the web browser."))
                    }
                    Button { asked = port } label: { Image(systemName: "stop.circle") }
                        .buttonStyle(.borderless)
                        .disabled(port.startedAt == nil)
                        .accessibilityLabel(Text("Stop the program", comment: "Button: end the program that holds a port."))
                }
            }
            .overlay {
                if model.found.isEmpty, !model.reading {
                    Text("No listening ports", comment: "Ports window while its list is empty.").foregroundStyle(.secondary)
                }
            }
            if model.failed {
                WarningLabel(String(localized: "The ports could not be read.", comment: "Ports window: warning."))
            } else if model.notStopped {
                WarningLabel(String(localized: "The program could not be stopped.", comment: "Ports window: warning."))
            }
            Text("Only your own programs are listed.", comment: "Ports window: note at the bottom.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.refresh() }
        .confirmationDialog(
            Text("Stop “\(VisibleText.make(asked?.entry.processName ?? "").text)”?", comment: "Question before a program is ended; the value is its name."),
            isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked
        ) { port in
            Button(role: .destructive) { model.stop(port) } label: { Text("Stop the program", comment: "Button: end the program that holds a port.") }
        } message: { _ in
            Text("It is asked to quit. Work it has not saved may be lost.", comment: "Question before a program is ended: what happens.")
        }
    }
}
