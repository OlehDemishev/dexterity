import SwiftUI
import DexterityCore

/// The fans in the menu (ADR-0065 point 7): the profile and Boost, there only while the fans can be controlled.
struct FanCard: View {
    let status: FanStatus
    let model: FansModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "fanblades").accessibilityHidden(true)
                Text("Fans", comment: "Menu: heading of the card with the fan profile.").fontWeight(.semibold)
                Spacer(minLength: 0)
                Button { model.toggleBoost() } label: {
                    Text("Boost", comment: "The fans at full speed for five minutes.")
                        .font(MenuLook.small)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
                .buttonStyle(MenuButtonStyle(fill: status.boost ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08)))
                .accessibilityAddTraits(status.boost ? .isSelected : [])
            }
            FanProfilePicker(profile: status.profile, presets: status.presets) { model.choose($0) }
            .labelsHidden()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
