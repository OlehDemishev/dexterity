import AppKit
import SwiftUI
import DexterityCore

/// The radial menu (roadmap step 6): its settings on System → Radial menu, and the circle itself. Commands only.
final class RadialMenuModel: ObservableObject {
    @Published private(set) var state = RadialMenuState()

    private unowned let app: AppModel

    init(app: AppModel) { self.app = app }

    func load() {
        guard case .radialMenu(let next) = app.engine.execute(.getRadialMenu, from: .ui), next != state else { return }
        state = next
    }

    func setEnabled(_ enabled: Bool) {
        app.run(.setModuleEnabled(moduleID: "radialmenu", enabled: enabled))
        load()
    }

    /// The rule at place `index`; nil takes it off.
    func choose(_ id: UUID?, at index: Int) {
        var places = state.settings.rules.map { Optional($0) }
        while places.count <= index { places.append(nil) }
        places[index] = id
        app.run(.saveRadialMenu(RadialMenuSettings(rules: places.compactMap { $0 })))
        load()
    }
}

struct RadialMenuSettingsSections: View {
    @ObservedObject var model: RadialMenuModel

    private var state: RadialMenuState { model.state }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { state.enabled }, set: { model.setEnabled($0) })) {
                Text("Radial menu", comment: "Section System: the page of the circle of rules around the pointer.")
                Text("Open it with a rule whose action is “Show the radial menu”.", comment: "Section System, page Radial menu: under the switch. The quoted words are the action's name.")
            }
        }
        if state.enabled {
            Section {
                ForEach(0..<min(state.settings.rules.count + 1, RadialMenuSettings.most), id: \.self) { index in
                    Picker(selection: Binding(get: { index < state.settings.rules.count ? state.settings.rules[index] : nil },
                                              set: { model.choose($0, at: index) })) {
                        Text("Nothing", comment: "Section System, page Radial menu: an empty place.").tag(UUID?.none)
                        ForEach(state.choices) { rule in Text(verbatim: rule.name).tag(UUID?.some(rule.id)) }
                    } label: {
                        Text(verbatim: "\(index + 1)")
                    }
                }
            } header: {
                Text("Rules, clockwise from the top", comment: "Section System, page Radial menu: heading of the places.")
            }
        }
    }
}

/// The circle around the pointer. It takes the keyboard (for Escape) without bringing Dexterity to the front, so the rule
/// still acts on the app it was opened over. A click outside, Escape or a choice closes it.
@MainActor
enum RadialMenuPanel {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { RadialMenuPanel.close() }
        override func resignKey() {
            super.resignKey()
            RadialMenuPanel.close()
        }
    }

    private static var panel: Panel?
    static let side: CGFloat = 404
    /// Far enough from the centre that eight neighbours of this size do not overlap.
    static let radius: CGFloat = 150
    static let place = CGSize(width: 104, height: 56)

    static func show(_ items: [RadialMenuItem], choose: @escaping (UUID) -> Void) {
        close()
        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: RadialMenuView(items: items) { id in
            close()
            choose(id)
        })
        let pointer = NSEvent.mouseLocation
        var frame = NSRect(x: pointer.x - side / 2, y: pointer.y - side / 2, width: side, height: side)
        if let area = NSScreen.screens.first(where: { $0.frame.contains(pointer) })?.visibleFrame {
            frame.origin.x = min(max(frame.minX, area.minX), area.maxX - side)
            frame.origin.y = min(max(frame.minY, area.minY), area.maxY - side)
        }
        panel.setFrame(frame, display: true)
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    static func close() {
        guard let open = panel else { return }
        panel = nil
        open.orderOut(nil)
    }
}

struct RadialMenuView: View {
    let items: [RadialMenuItem]
    let choose: (UUID) -> Void

    var body: some View {
        ZStack {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let angle = Double(index) / Double(items.count) * 2 * .pi
                Button { choose(item.id) } label: {
                    Text(verbatim: item.name)
                        .font(.callout)
                        .lineLimit(3)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 4)
                        .frame(width: RadialMenuPanel.place.width, height: RadialMenuPanel.place.height)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: item.name))
                .offset(x: CGFloat(sin(angle)) * RadialMenuPanel.radius, y: CGFloat(-cos(angle)) * RadialMenuPanel.radius)
            }
        }
        .frame(width: RadialMenuPanel.side, height: RadialMenuPanel.side)
    }
}
