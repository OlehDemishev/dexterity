import SwiftUI
import DexterityCore

/// The section Keyboard of the main window (#180, ADR-0064): the head with a chip for each page, and the chosen page.
struct KeyboardSectionView: View {
    @ObservedObject var section: KeyboardSectionModel
    @ObservedObject var keys: KeyboardWindowModel
    let app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            head
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(Look.accentFill)
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: MainSection.keyboard.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Look.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                // The shape of the drawing, up here so that the drawing and the chosen key have the room.
                if section.page == .keys { KeyboardShapeControls(model: keys) }
            }
            .frame(minHeight: 28)
            ChipsLayout(spacing: 6) {
                ForEach(KeyboardPage.allCases, id: \.self) { page in
                    LookChip(title: page.title, selected: section.page == page) { section.choose(page) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Pages", comment: "Keyboard section: VoiceOver name of the row of buttons that choose a page of the section."))
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WindowDragArea())
    }

    @ViewBuilder private var page: some View {
        switch section.page {
        case .keys:
            KeyboardKeysPage()
                .environmentObject(keys)
                .environmentObject(keys.editor)
                .environmentObject(keys.editor.apps)
        case .hyper:
            HyperSuperPage(model: app.hyperSuper, layers: app.layers)
                .environmentObject(section.apps)
        case .timing:
            KeyTimingPage(keyPresses: app.keyPresses, layers: app.layers)
                .environmentObject(section.apps)
        case .layouts:
            LayoutsPage(model: app.layoutSettings)
                .environmentObject(section.apps)
        case .protection:
            ProtectionPage(quitProtection: app.quitProtection, cleaning: app.cleaning)
                .environmentObject(section.apps)
        }
    }
}
