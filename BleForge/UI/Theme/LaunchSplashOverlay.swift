import SwiftUI

/// Ultra-clean, Apple-grade launch reveal that transitions seamlessly from the native
/// `LaunchBackground` (#060D1A) frame into the pre-rendered 3D Workbench with zero jarring snap.
public struct LaunchSplashOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onFinished: () -> Void

    @State private var appeared = false
    @State private var ringExpanded = false
    @State private var dismissing = false

    public init(onFinished: @escaping () -> Void) {
        self.onFinished = onFinished
    }

    public var body: some View {
        ZStack {
            // Exact match to LaunchBackground.colorset (#060D1A) for pixel-seamless cold-start handoff
            Color(hex: "#060D1A")
                .ignoresSafeArea()

            // Subtle atmospheric studio radial glow
            RadialGradient(
                colors: [
                    Color(hex: "#0EA5E9").opacity(appeared ? 0.22 : 0.0),
                    Color(hex: "#84CC16").opacity(appeared ? 0.07 : 0.0),
                    Color.clear
                ],
                center: .center,
                startRadius: 12,
                endRadius: 230
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                ZStack {
                    // Expanding telemetry pulse ring
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color(hex: "#38BDF8").opacity(0.55), Color(hex: "#84CC16").opacity(0.45)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.5
                        )
                        .frame(width: 118, height: 118)
                        .scaleEffect(ringExpanded ? 1.38 : 0.92)
                        .opacity(ringExpanded ? 0.0 : (appeared ? 0.85 : 0.0))

                    // Crisp squircle TwinDeck 3D emblem
                    Image("TwinDeckLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        )
                        .shadow(color: Color(hex: "#38BDF8").opacity(appeared ? 0.35 : 0.0), radius: 22, y: 8)
                        .scaleEffect(dismissing ? 1.08 : (appeared ? 1.0 : 0.88))
                        .opacity(appeared ? 1.0 : 0.0)
                }

                VStack(spacing: 5) {
                    Text("TwinDeck")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(.white)

                    Text(L10n.bi("3D 数字孪生 · 蓝牙硬件工作台", "3D Digital Twin · BLE Workbench"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .offset(y: appeared ? 0 : 8)
                .opacity(appeared ? 1.0 : 0.0)
            }
            .scaleEffect(dismissing ? 1.04 : 1.0)
        }
        .opacity(dismissing ? 0.0 : 1.0)
        .allowsHitTesting(!dismissing)
        .onAppear {
            if reduceMotion {
                appeared = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    withAnimation(.easeOut(duration: 0.22)) { dismissing = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { onFinished() }
                }
                return
            }

            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                appeared = true
            }
            withAnimation(.easeOut(duration: 0.72).delay(0.08)) {
                ringExpanded = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) {
                withAnimation(.easeInOut(duration: 0.28)) {
                    dismissing = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                    onFinished()
                }
            }
        }
    }
}
