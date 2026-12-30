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
            Picker(selection: Binding(get: { status.profile }, set: { model.choose($0) })) {
                Text("macOS", comment: "Fan profile: macOS decides how fast the fans turn. A product name.").tag(FanProfile.system)
                Text("Silent", comment: "Fan profile that stays quiet.").tag(FanProfile.silent)
                Text("Adaptive", comment: "Fan profile that follows the temperature.").tag(FanProfile.adaptive)
                Text("Turbo", comment: "Fan profile: the fans at full speed.").tag(FanProfile.turbo)
            } label: {
                Text("Profile", comment: "Section System → Fans: which fan profile is used.")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
