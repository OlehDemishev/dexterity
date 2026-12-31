import SwiftUI
import DexterityCore

/// How large the whole interface is drawn (General → Appearance). 100 % is the size the views are written in; the others
/// enlarge text, symbols, rows, controls and spacing together.
enum InterfaceScale: Int, CaseIterable, Hashable {
    case standard = 100, larger = 110, large = 125, largest = 150

    var factor: CGFloat { CGFloat(rawValue) / 100 }

    var title: String { Double(factor).formatted(.percent.locale(Loc.locale)) }
}

extension View {
    /// Drawn at the chosen scale. For the root of a window or of the menu; sheets and popovers use the two below.
    func interfaceScaled() -> some View { ChosenScale(content: self) }

    func scaledPopover<Content: View>(isPresented: Binding<Bool>, arrowEdge: Edge = .top,
                                      @ViewBuilder content: @escaping () -> Content) -> some View {
        popover(isPresented: isPresented, arrowEdge: arrowEdge) { content().interfaceScaled() }
    }

    func scaledPopover<Item: Identifiable, Content: View>(item: Binding<Item?>,
                                                          @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        popover(item: item) { content($0).interfaceScaled() }
    }

    func scaledSheet<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        sheet(isPresented: isPresented) { content().interfaceScaled() }
    }

    func scaledSheet<Item: Identifiable, Content: View>(item: Binding<Item?>,
                                                        @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        sheet(item: item) { content($0).interfaceScaled() }
    }
}

private struct ChosenScale<Content: View>: View {
    var content: Content

    var body: some View { InterfaceZoom(scale: LookStore.shared.scale.factor, content: content) }
}
