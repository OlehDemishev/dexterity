import SwiftUI
import DexterityCore

/// The trackpad: how many there are, the Touch Visualizer and recording touches.
struct TouchesSection: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            MenuHeader(title: MenuSection.touches.title) { EmptyView() }
            MenuScroll {
                TouchDevicesText()
                .fixedSize(horizontal: false, vertical: true)
                .menuCard()
                MenuRow(symbol: "hand.point.up.left",
                        subtitle: Text("See your fingers and what Dexterity recognizes, or why a gesture did not work", comment: "Help tag of the Touch Visualizer link in the menu."),
                        action: { openWindow.front(TouchVisualizerWindow.id, closing: dismiss) }) {
                    Text("Touch Visualizer…")
                }
                MenuRow(symbol: model.status.recordingTouches ? "stop.circle" : "record.circle",
                        subtitle: Text("Saves finger positions to a file, for a problem report", comment: "Menu, Touches section: what recording touches is for."),
                        action: { model.toggleRecording() }) {
                    model.status.recordingTouches ? Text("Stop recording") : Text("Record touches")
                }
            }
        }
    }
}

/// How many multitouch devices there are: in the menu and in the section Trackpad of the main window.
struct TouchDevicesText: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        // Trackpads and Magic Mice: both are multitouch devices.
        if model.status.trackpadDevices == 0 {
            Text("No trackpad or Magic Mouse is connected.", comment: "Menu, Touches section: no multitouch device is found.")
        } else {
            Text("\(model.status.trackpadDevices) multitouch devices connected",
                 comment: "Menu, Touches section: how many trackpads and Magic Mice are found. Plural.")
        }
    }
}
