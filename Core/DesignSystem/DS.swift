import SwiftUI
import UIKit

enum DS {
    enum Color {
        static let background = adaptive(0xF5F6F8, 0x000000)
        static let surface = adaptive(0xFFFFFF, 0x111113)
        static let raised = adaptive(0xE9EBEF, 0x18181B)
        static let stroke = adaptive(0xDCE0E5, 0x303034)
        static let detail = adaptive(0x515862, 0xB4B4BE)
        static let action = adaptive(0x1C58AF, 0x77A9FF)
        static let onAction = adaptive(0xFFFFFF, 0x101827)
        static let labelPrimary = SwiftUI.Color.primary
        static let labelSecondary = SwiftUI.Color.secondary
        static let labelTertiary = SwiftUI.Color.secondary
        static let accent = SwiftUI.Color("AccentColor")

        private static func adaptive(_ light: UInt32, _ dark: UInt32) -> SwiftUI.Color {
            SwiftUI.Color(uiColor: UIColor { traits in
                let value = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                               green: CGFloat((value >> 8) & 255) / 255,
                               blue: CGFloat(value & 255) / 255, alpha: 1)
            })
        }
    }

    enum Font {
        static let display = SwiftUI.Font.largeTitle.weight(.bold)
        static let title = SwiftUI.Font.title2.weight(.semibold)
        static let headline = SwiftUI.Font.headline
        static let body = SwiftUI.Font.body
        static let label = SwiftUI.Font.subheadline.weight(.medium)
        static let caption = SwiftUI.Font.footnote
        static let number = SwiftUI.Font.title3.weight(.semibold).monospacedDigit()
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
        static let xxxl: CGFloat = 32
    }

    enum Radius {
        static let control: CGFloat = 12
        static let row: CGFloat = 22
    }

    enum Control {
        static let minimum: CGFloat = 44
        static let teamMark: CGFloat = 48
    }
}

struct HubSurface: ViewModifier {
    var raised = false

    func body(content: Content) -> some View {
        content.padding(DS.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(raised ? DS.Color.raised : DS.Color.surface, in: RoundedRectangle(cornerRadius: DS.Radius.row))
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.row).strokeBorder(DS.Color.stroke, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

struct HubPrimaryAction: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: DS.Control.minimum)
            .padding(.horizontal, DS.Spacing.md)
            .foregroundStyle(DS.Color.onAction)
            .background(DS.Color.action.opacity(configuration.isPressed ? 0.82 : 1),
                        in: RoundedRectangle(cornerRadius: DS.Radius.control))
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1 : 0.97)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

struct TeamIdentity: View {
    let name: String
    let number: Int

    var body: some View {
        HStack(spacing: DS.Spacing.md) {
            Group {
                if number == 36611 {
                    Image("TeamHubMark").resizable().scaledToFit()
                } else {
                    Image(systemName: "person.3.fill")
                        .font(.title3)
                        .foregroundStyle(DS.Color.accent)
                }
            }
            .frame(width: DS.Control.teamMark, height: DS.Control.teamMark)
            .background(DS.Color.raised)
            .clipShape(.rect(cornerRadius: DS.Radius.control))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(name).font(.headline)
                Text("FTC #\(String(number))").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct StatusLabel: View {
    let title: String
    let icon: String
    var color: Color = .secondary

    var body: some View {
        Label(title, systemImage: icon)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, DS.Spacing.xs)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct DataNotice: View {
    let title: String
    let detail: String
    let icon: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Label(title, systemImage: icon).font(.headline)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
            if let retry {
                Button("Retry", action: retry).buttonStyle(.bordered)
            }
        }
        .padding(.vertical, DS.Spacing.xs)
    }
}

struct FormSaveError: View {
    let message: String?
    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.red)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
