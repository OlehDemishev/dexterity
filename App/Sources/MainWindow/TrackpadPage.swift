import Foundation

/// The pages of the section Trackpad (#180, ADR-0064), in the order of their chips. Pure: AppCheck tests it.
enum TrackpadPage: CaseIterable, Hashable {
    case edges, sensitivity, palm

    var title: String {
        switch self {
        case .edges: return String(localized: "Edges and Check", comment: "Trackpad section: the page with the trackpad's edges (sliding along one changes the volume or the brightness) and with the ways to check gestures.")
        case .sensitivity: return String(localized: "Sensitivity", comment: "Trackpad section: the page with how easy each kind of gesture is to make; also the heading over those rows.")
        case .palm: return String(localized: "Palm and Haptics", comment: "Trackpad section: the page with palm rejection, haptic feedback and three-finger drag.")
        }
    }
}
