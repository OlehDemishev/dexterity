import AppKit
import DexterityCore
import SwiftUI

/// What the windows of the cleaning lock show (#112, ADR-0060).
struct CleaningContent: Equatable {
    var locksPointer: Bool
    var secondsLeft: TimeInterval
    /// 0...1: how long both ⌘ keys have been held alone.
    var commandProgress: Double

    /// Minutes and seconds, rounded up: the last second shows 0:01.
    var timeLeft: String {
        let seconds = Int(max(0, secondsLeft).rounded(.up))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var title: String {
        locksPointer
            ? String(localized: "Keyboard, trackpad and mouse locked for cleaning", bundle: PanelSizing.resources,
                     comment: "Cleaning lock window: heading, when the trackpad and mouse are locked too.")
            : String(localized: "Keyboard locked for cleaning", bundle: PanelSizing.resources,
                     comment: "Cleaning lock window: heading.")
    }

    static var hint: String {
        String(localized: "Hold both ⌘ keys for 3 seconds to finish", bundle: PanelSizing.resources,
               comment: "Cleaning lock window: how to end the lock. Both Command keys, the one left and the one right of the space bar.")
    }
}

/// White on black, small and calm. A fixed width, so a long translation wraps and the height is measured right.
struct CleaningContentView: View {
    static let width: CGFloat = 380

    let content: CleaningContent
    var finish: () -> Void = {}

    var body: some View {
        VStack(spacing: 14) {
            Text(verbatim: content.title)
                .font(.system(size: 16, weight: .semibold))
            Text("\(content.timeLeft) left", bundle: PanelSizing.resources,
                 comment: "Cleaning lock window: the time until the lock ends by itself. The value is minutes and seconds, such as 1:59.")
                .font(.system(size: 30, weight: .light).monospacedDigit())
            VStack(spacing: 8) {
                Text(verbatim: CleaningContent.hint)
                    .font(.system(size: 13))
                bar
            }
            if !content.locksPointer {
                Button(action: finish) {
                    Text("Finish", bundle: PanelSizing.resources, comment: "Cleaning lock window: button that ends the lock.")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                        .overlay(Capsule(style: .circular).strokeBorder(Color.white.opacity(0.6)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Text("The power button, Touch ID, volume, brightness and media keys and trackpad system gestures go on working.",
                 bundle: PanelSizing.resources, comment: "Cleaning lock window: what the lock cannot stop. Use macOS's own words for Touch ID and the power button.")
                .font(.system(size: 11))
                .opacity(0.7)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.white)
        .padding(24)
        .frame(width: Self.width)
    }

    private var bar: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.2))
            Capsule().fill(Color.white).frame(width: 200 * min(max(content.commandProgress, 0), 1))
        }
        .frame(width: 200, height: 5)
        .accessibilityElement()
        .accessibilityLabel(Text("Progress of holding both ⌘ keys", bundle: PanelSizing.resources,
                                 comment: "Cleaning lock window: what VoiceOver calls the progress bar."))
        .accessibilityValue(Text(verbatim: "\(Int((content.commandProgress * 100).rounded())) %"))
    }
}

/// The small sign: the same content on a black card.
struct CleaningSignView: View {
    let content: CleaningContent
    var finish: () -> Void = {}

    var body: some View {
        CleaningContentView(content: content, finish: finish)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black))
    }
}

/// The sign's measuring and placing (`PanelSizing`), also used by the check tool (`PanelCheck`).
enum CleaningSign {
    @MainActor
    static func fit(_ content: CleaningContent, finish: @escaping () -> Void = {}) -> PanelSizing.Fit<CleaningSignView> {
        PanelSizing.fit(CleaningSignView(content: content, finish: finish))
    }

    /// Puts the measured view into the middle of `area` without showing it.
    @MainActor
    static func arrange(_ fitted: PanelSizing.Fit<CleaningSignView>, on panel: NSPanel, area: CGRect) {
        PanelSizing.apply(host: fitted.host, size: fitted.size, to: panel, wrap: { $0 },
                          origin: { NSPoint(x: floor(area.midX - $0.width / 2), y: floor(area.midY - $0.height / 2)) })
    }
}
