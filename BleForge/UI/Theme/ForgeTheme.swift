import SwiftUI
import UIKit

public enum ForgeTheme {
    public static let accent = Color(hex: "#0EA5E9")
    public static let success = Color(hex: "#10B981")
    public static let warning = Color(hex: "#F59E0B")
    public static let danger = Color(hex: "#EF4444")
    public static let luaBadge = Color(hex: "#6366F1")
    public static let jsBadge = Color(hex: "#EAB308")
    public static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
    public static let surfaceBackground = Color(uiColor: .systemGroupedBackground)

    public static let heroGradientOnline = LinearGradient(
        colors: [Color(hex: "#0EA5E9").opacity(0.18), Color(hex: "#10B981").opacity(0.10)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    public static let heroGradientIdle = LinearGradient(
        colors: [Color(hex: "#0EA5E9").opacity(0.08), Color.primary.opacity(0.02)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

public enum ForgeHaptics {
    private static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "eu.w0x7ce.twindeck.pref.haptics") as? Bool ?? true
    }

    public static func light() {
        guard isEnabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    public static func medium() {
        guard isEnabled else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    public static func heavy() {
        guard isEnabled else { return }
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }

    public static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard isEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }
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
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}
