import StoreKit
import SwiftUI

public struct ProPaywallSheet: View {
    @ObservedObject private var store = StoreManager.shared
    @ObservedObject private var l10n = LocalizationManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPlan: TwinDeckProductID = .proYearly
    @State private var showManageSubscriptions = false
    @State private var showLegalSheet = false

    private var isChinese: Bool {
        l10n.resolvedLanguageCode.hasPrefix("zh")
    }

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                // Deep studio ambient canvas
                LinearGradient(
                    colors: [
                        Color(hex: "#060D1A"),
                        Color(hex: "#0B172A"),
                        Color(hex: "#07101F")
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                // Subtle top cyan/lime radial aura
                RadialGradient(
                    colors: [
                        Color(hex: "#0EA5E9").opacity(0.24),
                        Color(hex: "#84CC16").opacity(0.08),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.06),
                    startRadius: 10,
                    endRadius: 320
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        heroSection

                        if store.isPro {
                            unlockedBanner
                        }

                        planSelectionSection

                        comparisonMatrixCard

                        highlightsGrid

                        Text(L10n.t("paywall.legal"))
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.45))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 16)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                }
            }
            .preferredColorScheme(.dark)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                stickyCheckoutDock
            }
            .manageSubscriptionsSheet(isPresented: $showManageSubscriptions)
            .sheet(isPresented: $showLegalSheet) {
                legalComplianceSheet
            }
            .task {
                if store.products.isEmpty {
                    await store.loadProducts()
                }
                await store.refreshEntitlements()
            }
        }
    }

    // MARK: - 1. Hero Header

    private var heroSection: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(hex: "#38BDF8").opacity(0.38), Color.clear],
                            center: .center,
                            startRadius: 8,
                            endRadius: 68
                        )
                    )
                    .frame(width: 132, height: 132)

                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color(hex: "#38BDF8").opacity(0.65), Color(hex: "#84CC16").opacity(0.55), Color.white.opacity(0.1)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.5
                    )
                    .frame(width: 98, height: 98)

                Image("TwinDeckLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 82, height: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: Color(hex: "#38BDF8").opacity(0.42), radius: 16, y: 6)

                Text("PRO")
                    .font(.system(size: 10, weight: .black, design: .rounded))
                    .tracking(0.8)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        LinearGradient(
                            colors: [Color(hex: "#38BDF8"), Color(hex: "#84CC16")],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .foregroundStyle(Color(hex: "#06101F"))
                    .clipShape(Capsule())
                    .shadow(color: Color(hex: "#84CC16").opacity(0.4), radius: 6, y: 2)
                    .offset(x: 34, y: 34)
            }

            VStack(spacing: 6) {
                Text(L10n.t("paywall.headline"))
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                Text(L10n.t("paywall.subheadline"))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.68))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
            }

            HStack(spacing: 8) {
                metricPill(icon: "cube.transparent.fill", text: isChinese ? "120+ URDF" : "120+ URDFs", color: Color(hex: "#38BDF8"))
                metricPill(icon: "hand.draw.fill", text: "60fps 3D IK", color: Color(hex: "#84CC16"))
                metricPill(icon: "bolt.horizontal.fill", text: isChinese ? "WS 蓝牙网关" : "WS BLE Bridge", color: Color(hex: "#F59E0B"))
            }
        }
        .padding(.top, 2)
    }

    private func metricPill(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.9))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.07))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.32), lineWidth: 0.8))
    }

    private var unlockedBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.title2)
                .foregroundStyle(Color(hex: "#84CC16"))
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("settings.pro_active"))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text("\(store.activePlanSummary) · \(L10n.t("paywall.unlocked_banner"))")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
        }
        .padding(14)
        .background(Color(hex: "#84CC16").opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(hex: "#84CC16").opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - 2. Refined 3-Tier Pricing Cards

    private var planSelectionSection: some View {
        VStack(spacing: 10) {
            ForEach(TwinDeckProductID.allCases) { plan in
                planCard(plan)
            }
        }
    }

    private func planCard(_ plan: TwinDeckProductID) -> some View {
        let liveProduct = store.product(for: plan)
        let isSelected = selectedPlan == plan
        let isOwned = store.purchasedProductIDs.contains(plan.rawValue)
        let priceDisplay = liveProduct?.displayPrice ?? plan.fallbackPrice

        let accentGradient: LinearGradient = plan == .proYearly
            ? LinearGradient(colors: [Color(hex: "#38BDF8"), Color(hex: "#84CC16")], startPoint: .topLeading, endPoint: .bottomTrailing)
            : (plan == .proLifetime
               ? LinearGradient(colors: [Color(hex: "#F59E0B"), Color(hex: "#FBBF24")], startPoint: .topLeading, endPoint: .bottomTrailing)
               : LinearGradient(colors: [Color(hex: "#38BDF8"), Color(hex: "#6366F1")], startPoint: .topLeading, endPoint: .bottomTrailing))

        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                selectedPlan = plan
            }
            ForgeHaptics.light()
        } label: {
            HStack(spacing: 12) {
                // Radio selector
                ZStack {
                    Circle()
                        .strokeBorder(isSelected ? Color(hex: "#38BDF8") : Color.white.opacity(0.28), lineWidth: 2)
                        .frame(width: 22, height: 22)
                    if isSelected {
                        Circle()
                            .fill(accentGradient)
                            .frame(width: 12, height: 12)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(plan.fallbackTitle)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)

                        if let badge = plan.badgeText {
                            Text(badge)
                                .font(.system(size: 10, weight: .heavy, design: .rounded))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(accentGradient)
                                .foregroundStyle(Color(hex: "#06101F"))
                                .clipShape(Capsule())
                        }
                    }

                    Text(plan.fallbackSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.66))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(priceDisplay)
                            .font(.system(size: 19, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(isSelected ? Color(hex: "#38BDF8") : .white)
                        Text(plan.periodSuffix)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.58))
                    }
                    if isOwned {
                        Label(isChinese ? "已拥有" : "Owned", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color(hex: "#84CC16"))
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? Color.white.opacity(0.11) : Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isSelected ? AnyShapeStyle(accentGradient) : AnyShapeStyle(Color.white.opacity(0.12)),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .shadow(color: isSelected ? Color(hex: "#38BDF8").opacity(0.20) : .clear, radius: 12, y: 4)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 3. Free vs Pro Transparent Comparison Matrix

    private var comparisonMatrixCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isChinese ? "版本权益对比" : "Free vs Pro")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text(isChinese ? "免费版" : "Free")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 48, alignment: .center)
                Text("PRO")
                    .font(.caption2.weight(.black))
                    .foregroundStyle(Color(hex: "#84CC16"))
                    .frame(width: 48, alignment: .center)
            }

            Divider().overlay(Color.white.opacity(0.1))

            comparisonRow(isChinese ? "BLE 扫描 / GATT 读写 / Lua 沙盒" : "BLE GATT & Lua/JS Sandbox", free: true, pro: true)
            comparisonRow(isChinese ? "18 套内置 3D 机器人 & PX4 载具" : "18 Built-in 3D Robots & PX4", free: true, pro: true)
            comparisonRow(isChinese ? "局域网 HTTP 实时热重载" : "LAN HTTP Hot-Reload", free: true, pro: true)
            comparisonRow(isChinese ? "120+ 社区离线 URDF & 自定义导入" : "120+ Offline URDFs & Custom Import", free: false, pro: true)
            comparisonRow(isChinese ? "双向 WebSocket BLE 自动化网关" : "Bidirectional WS BLE CI Bridge", free: false, pro: true)
            comparisonRow(isChinese ? "跨网段 Relay / MQTT 3.1.1 团队同步" : "Cloud Relay & MQTT 3.1.1 Sync", free: false, pro: true)
            comparisonRow(isChinese ? "硬件自描述固件头 & .tdpkg 分享" : "Self-Describing Header & .tdpkg", free: false, pro: true)
        }
        .padding(14)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        )
    }

    private func comparisonRow(_ title: String, free: Bool, pro: Bool) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
            Spacer()
            Image(systemName: free ? "checkmark" : "minus")
                .font(.caption2.weight(.bold))
                .foregroundStyle(free ? .white.opacity(0.65) : .white.opacity(0.22))
                .frame(width: 48)
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(Color(hex: "#84CC16"))
                .frame(width: 48)
        }
    }

    // MARK: - 4. Core Pro Value Cards

    private var highlightsGrid: some View {
        VStack(spacing: 10) {
            proHighlightTile(icon: "cube.transparent.fill", color: Color(hex: "#38BDF8"), title: L10n.t("paywall.feat1.title"), desc: L10n.t("paywall.feat1.desc"))
            proHighlightTile(icon: "arrow.left.arrow.right.circle.fill", color: Color(hex: "#84CC16"), title: L10n.t("paywall.feat3.title"), desc: L10n.t("paywall.feat3.desc"))
            proHighlightTile(icon: "antenna.radiowaves.left.and.right", color: Color(hex: "#A855F7"), title: L10n.t("paywall.feat2.title"), desc: L10n.t("paywall.feat2.desc"))
            proHighlightTile(icon: "cpu.fill", color: Color(hex: "#F59E0B"), title: L10n.t("paywall.feat4.title"), desc: L10n.t("paywall.feat4.desc"))
        }
    }

    private func proHighlightTile(icon: String, color: Color, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(color.opacity(0.16))
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                Text(desc)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.white.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - 5. Sticky Frosted-Glass Checkout Dock

    private var ctaButtonLabel: String {
        let price = store.product(for: selectedPlan)?.displayPrice ?? selectedPlan.fallbackPrice
        if isChinese {
            switch selectedPlan {
            case .proYearly: return "开启 7 天免费试用 · 之后 \(price)/年"
            case .proLifetime: return "\(price) 一次性解锁永久 Pro"
            case .proMonthly: return "立即开通 · \(price)/月"
            }
        }
        switch selectedPlan {
        case .proYearly: return "Start 7-Day Free Trial · \(price)/yr"
        case .proLifetime: return "Unlock Lifetime Pro · \(price)"
        case .proMonthly: return "Subscribe Monthly · \(price)/mo"
        }
    }

    private var stickyCheckoutDock: some View {
        VStack(spacing: 10) {
            if let msg = store.lastMessage {
                Text(msg)
                    .font(.caption2)
                    .foregroundStyle(store.isPro ? Color(hex: "#84CC16") : Color(hex: "#F59E0B"))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }

            Button {
                ForgeHaptics.medium()
                Task { await store.purchase(selectedPlan) }
            } label: {
                HStack(spacing: 8) {
                    if store.isPurchasing {
                        ProgressView().tint(Color(hex: "#06101F"))
                    } else {
                        Image(systemName: "crown.fill")
                            .font(.subheadline.weight(.bold))
                    }
                    Text(ctaButtonLabel)
                        .font(.subheadline.weight(.heavy))
                }
                .foregroundStyle(Color(hex: "#06101F"))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(
                    LinearGradient(
                        colors: [Color(hex: "#38BDF8"), Color(hex: "#84CC16")],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .shadow(color: Color(hex: "#38BDF8").opacity(0.35), radius: 12, y: 4)
            }
            .disabled(store.isPurchasing)

            HStack(spacing: 18) {
                Button(L10n.t("paywall.restore")) {
                    Task { await store.restorePurchases() }
                }
                .disabled(store.isPurchasing)

                Text("·").foregroundStyle(.white.opacity(0.25))

                Button(L10n.t("paywall.manage")) {
                    showManageSubscriptions = true
                }

                Text("·").foregroundStyle(.white.opacity(0.25))

                Button(isChinese ? "条款与隐私" : "Terms & Privacy") {
                    showLegalSheet = true
                }
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white.opacity(0.68))
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.10)).frame(height: 0.6)
        }
    }

    private var legalComplianceSheet: some View {
        NavigationStack {
            List {
                Section(isChinese ? "订阅与买断说明" : "Subscription & Purchase Terms") {
                    Text(L10n.t("paywall.legal"))
                        .font(.caption)
                    let yearlyPrice = store.product(for: .proYearly)?.displayPrice ?? TwinDeckProductID.proYearly.fallbackPrice
                    let monthlyPrice = store.product(for: .proMonthly)?.displayPrice ?? TwinDeckProductID.proMonthly.fallbackPrice
                    let lifetimePrice = store.product(for: .proLifetime)?.displayPrice ?? TwinDeckProductID.proLifetime.fallbackPrice
                    Text(isChinese
                         ? "• 年度专业版（\(yearlyPrice)/年）含 7 天免费试用与家庭共享，试用结束前 24 小时可随时取消不扣费。\n• 月度灵活版（\(monthlyPrice)/月）按月自动续费，适合短期项目联调。\n• 永久买断版（\(lifetimePrice)）一次付费、支持家人共享、无任何后续订阅扣费。"
                         : "• Yearly Pro (\(yearlyPrice)/yr) includes a 7-day free trial and Family Sharing.\n• Monthly Pro (\(monthlyPrice)/mo) renews monthly and can be canceled anytime.\n• Lifetime Pro (\(lifetimePrice)) is a one-time non-consumable purchase with Family Sharing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section(isChinese ? "隐私保护承诺" : "Privacy Commitment") {
                    Text(isChinese
                         ? "TwinDeck 严格坚持本地优先原则：不收集用户蓝牙设备数据、不强制注册账号、不上传任何私密协议脚本或 URDF 模型。购买凭证由 Apple StoreKit 2 端到端加密校验。"
                         : "TwinDeck is strictly local-first: zero telemetry tracking, zero account login required, and your BLE frames, Lua/JS scripts, and URDF meshes never leave your device unless you explicitly push to your own server.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section(isChinese ? "在线法律文档" : "Online Legal Documents") {
                    Link(destination: URL(string: "https://github.com/tianrking/twindeck/blob/main/PRIVACY.md")!) {
                        Label(isChinese ? "隐私政策 (Privacy Policy)" : "Privacy Policy", systemImage: "hand.raised.fill")
                    }
                    Link(destination: URL(string: "https://github.com/tianrking/twindeck/blob/main/TERMS.md")!) {
                        Label(isChinese ? "使用条款 (Terms of Use / EULA)" : "Terms of Use (EULA)", systemImage: "doc.text.fill")
                    }
                }
            }
            .navigationTitle(isChinese ? "条款与隐私" : "Terms & Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("settings.done")) { showLegalSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
