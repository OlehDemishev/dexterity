import AppKit
import SwiftUI

/// A strip at the top of the main window, which has no title bar of its own (#180): dragging it moves the window, a double
/// click does what the title bar's does. Put it in a `background`.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) {}

    final class Area: NSView {
        override func mouseDown(with event: NSEvent) {
            guard event.clickCount < 2 else {
                window?.performZoom(nil)
                return
            }
            window?.performDrag(with: event)
        }
    }
}
