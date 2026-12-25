import SwiftUI

public enum ForgeTheme {
    public static let accent = Color(hex: "#0EA5E9")
    public static let success = Color(hex: "#10B981")
    public static let warning = Color(hex: "#F59E0B")
    public static let danger = Color(hex: "#EF4444")
    public static let luaBadge = Color(hex: "#6366F1")
    public static let jsBadge = Color(hex: "#EAB308")
    public static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
    public static let surfaceBackground = Color(uiColor: .systemGroupedBackground)
}

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: Double
        switch cleaned.count {
        case 6:
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        default:
            r = 0.05; g = 0.65; b = 0.91
        }
        self.init(red: r, green: g, blue: b)
    }
}

public struct ForgeCard<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ForgeTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}
