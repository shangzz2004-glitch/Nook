import SwiftUI

enum ShelfTheme {
    // Mutated on the main actor by Store; the observed store redraws all consumers.
    static var preferences = AppearanceOptions()
    static var isGlass: Bool { preferences.material == .liquidGlass }
    static var baseCanvas: Color { Color(hex: preferences.palette.canvas) }
    static var canvas: Color { isGlass ? .clear : baseCanvas }
    static var sidebar: Color { isGlass ? .white.opacity(0.16) : Color(hex: preferences.palette.sidebar) }
    static var surface: Color { isGlass ? .white.opacity(0.62) : Color(hex: 0xFFFEFA) }
    static let ink = Color(hex: 0x28342F)
    static let muted = Color(hex: 0x606962)
    static var line: Color { isGlass ? .white.opacity(0.48) : Color(hex: 0xDEDCD3) }
    static var accent: Color { Color(hex: preferences.palette.accent) }
    static var sage: Color { accent.opacity(isGlass ? 0.18 : 0.12) }
    static var hover: Color { isGlass ? .white.opacity(0.2) : accent.opacity(0.06) }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

struct ShelfToolStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(ShelfTheme.ink)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 7))
    }
}

struct ShelfSegments<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String, String?)]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                Button { selection = option.0 } label: {
                    Group {
                        if let symbol = option.2 { Image(systemName: symbol).frame(maxWidth: .infinity) }
                        else { Text(option.1).frame(maxWidth: .infinity) }
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .frame(height: 23)
                    .foregroundStyle(selection == option.0 ? ShelfTheme.surface : ShelfTheme.muted)
                    .background(selection == option.0 ? ShelfTheme.accent : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(option.1).accessibilityLabel(option.1)
                .accessibilityAddTraits(selection == option.0 ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(ShelfTheme.sidebar, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(ShelfTheme.line.opacity(0.7), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
    }
}
