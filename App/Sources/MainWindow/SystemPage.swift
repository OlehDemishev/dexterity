/// The pages of the section System (#180, ADR-0064), in the order of their chips: one for each feature. Pure: AppCheck tests it.
enum SystemPage: CaseIterable, Hashable {
    case keepAwake, macLoad, fans, quickActions, sound, radialMenu

    var title: String {
        switch self {
        case .keepAwake: return String(localized: "Keep Awake", comment: "The name of the feature that stops the Mac from going to sleep by itself: heading in the menu and in the section System.")
        case .macLoad: return String(localized: "Mac load", comment: "Section System: the feature that shows how busy the Mac is.")
        case .fans: return String(localized: "Fans", comment: "Section System: the page with the Mac's fan speeds and temperatures.")
        case .sound: return String(localized: "Sound", comment: "Section System: the page with each app's volume.")
        case .radialMenu: return String(localized: "Radial menu", comment: "Section System: the page of the circle of rules around the pointer.")
        case .quickActions: return String(localized: "Quick actions", comment: "Heading of the card in the menu with buttons for Dark Mode, locking the screen, turning the display off, ejecting disks and emptying the Trash.")
        }
    }
}
