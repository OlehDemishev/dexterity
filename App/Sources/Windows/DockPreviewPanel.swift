import AppKit
import SwiftUI
import DexterityEngine

/// The pictures of an app's windows above its Dock icon (ADR-0066 point 7). It takes no focus.
struct DockPreviewView: View {
    let windows: [DockPreviewWindow]
    let pick: (UInt32) -> Void
    let inside: (Bool) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 200), spacing: 12)], spacing: 0) {
            ForEach(windows) { window in
                Button { pick(window.id) } label: {
                    VStack(spacing: 6) {
                        Group {
                            if let image = window.image {
                                Image(decorative: image, scale: 2).resizable().scaledToFit()
                            } else {
                                Image(systemName: "macwindow").font(.largeTitle).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 200, height: 130)
                        Text(verbatim: window.title).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(width: 200, height: 164)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: window.title))
            }
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .onHover(perform: inside)
    }
}

@MainActor enum DockPreviewPanel {
    private static var panel: NSPanel?

    static func show(_ state: DockPreviewPanelState?, pick: @escaping (UInt32) -> Void, inside: @escaping (Bool) -> Void) {
        guard let state, let primary = NSScreen.screens.first else {
            panel?.orderOut(nil)
            panel = nil
            return
        }
        let panel = Self.panel ?? make()
        Self.panel = panel
        panel.contentView = NSHostingView(rootView: DockPreviewView(windows: state.windows, pick: pick, inside: inside))
        // The state counts from the top left of the main screen, Cocoa from its bottom left.
        let frame = CGRect(x: state.frame.minX, y: primary.frame.maxY - state.frame.maxY, width: state.frame.width, height: state.frame.height)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    private static func make() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return panel
    }
}
