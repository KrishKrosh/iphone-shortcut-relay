import SwiftUI

/// The whole screen is one flat colour, so the phone can be read from across the room.
enum Field {
    case plain, on, trouble

    var paper: Color {
        switch self {
        case .plain: Color(.systemBackground)
        case .on: Product.colour
        case .trouble: Color(red: 1, green: 0.77, blue: 0)
        }
    }
    var ink: Color {
        switch self {
        case .plain: Color(.label)
        case .on: .white
        case .trouble: .black
        }
    }
    /// Keeps the status bar readable on the coloured fields.
    var scheme: ColorScheme? {
        switch self {
        case .plain: nil
        case .on: .dark
        case .trouble: .light
        }
    }
}

extension Font {
    static func sign(_ size: CGFloat) -> Font { .system(size: size, weight: .bold).width(.expanded) }
}

struct SolidButton: ButtonStyle {
    let field: Field
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 58)
            .foregroundStyle(field.paper)
            .background(field.ink, in: .rect(cornerRadius: 8))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.3)
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .frame(minHeight: 44)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// Every screen: something at the top, the point of it in the middle, what to press at the bottom.
/// Scrolls only when large text or a short screen needs it.
struct Screen<Top: View, Middle: View, Bottom: View>: View {
    let field: Field
    @ViewBuilder let top: Top
    @ViewBuilder let middle: Middle
    @ViewBuilder let bottom: Bottom

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    top
                    Spacer(minLength: 28)
                    middle
                    Spacer(minLength: 28)
                    bottom
                }
                .padding(.horizontal, 24).padding(.vertical, 12)
                .frame(maxWidth: 560, minHeight: geo.size.height, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(field.ink)
        .tint(field.ink)
        .background(field.paper.ignoresSafeArea())
    }
}
