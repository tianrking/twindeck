import StoreKit
import SwiftUI

public struct ProPaywallSheet: View {
    @ObservedObject private var store = StoreManager.shared
    @ObservedObject private var l10n = LocalizationManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPlan: TwinDeckProductID = .proYearly
    @State private var showManageSubscriptions = false

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    heroHeader

                    if store.isPro {
                        unlockedBanner
                    }

                    featureListCard

                    planSelectionStack

                    if let msg = store.lastMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(store.isPro ? ForgeTheme.success : ForgeTheme.warning)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }

                    actionButtons

                    Text(L10n.t("paywall.legal"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .background(ForgeTheme.surfaceBackground)
            .navigationTitle(L10n.t("paywall.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("settings.done")) { dismiss() }
                }
            }
            .manageSubscriptionsSheet(isPresented: $showManageSubscriptions)
            .task {
                if store.products.isEmpty {
                    await store.loadProducts()
                }
                await store.refreshEntitlements()
            }
        }
    }

    private var heroHeader: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Image("TwinDeckLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 82, height: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: ForgeTheme.accent.opacity(0.35), radius: 14, y: 6)

                Text("PRO")
                    .font(.system(size: 10, weight: .black, design: .rounded))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        LinearGradient(colors: [Color(hex: "#38BDF8"), Color(hex: "#84CC16")], startPoint: .leading, endPoint: .trailing)
                    )
                    .foregroundStyle(.black)
                    .clipShape(Capsule())
                    .offset(x: 6, y: 4)
            }

            Text(L10n.t("paywall.headline"))
                .font(.title3.weight(.bold))
                .multilineTextAlignment(.center)

            Text(L10n.t("paywall.subheadline"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
        }
        .padding(.vertical, 6)
    }

    private var unlockedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.title3)
                .foregroundStyle(ForgeTheme.success)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("settings.pro_active"))
                    .font(.subheadline.weight(.bold))
                Text("\(store.activePlanSummary) · \(L10n.t("paywall.unlocked_banner"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(ForgeTheme.success.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var featureListCard: some View {
        ForgeCard {
            VStack(alignment: .leading, spacing: 14) {
                featureRow(icon: "cube.transparent.fill", tint: ForgeTheme.accent, title: L10n.t("paywall.feat1.title"), desc: L10n.t("paywall.feat1.desc"))
                Divider()
                featureRow(icon: "antenna.radiowaves.left.and.right", tint: ForgeTheme.luaBadge, title: L10n.t("paywall.feat2.title"), desc: L10n.t("paywall.feat2.desc"))
                Divider()
                featureRow(icon: "arrow.left.arrow.right.circle.fill", tint: ForgeTheme.success, title: L10n.t("paywall.feat3.title"), desc: L10n.t("paywall.feat3.desc"))
                Divider()
                featureRow(icon: "cpu.fill", tint: ForgeTheme.warning, title: L10n.t("paywall.feat4.title"), desc: L10n.t("paywall.feat4.desc"))
            }
        }
    }

    private func featureRow(icon: String, tint: Color, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var planSelectionStack: some View {
        VStack(spacing: 10) {
            ForEach(TwinDeckProductID.allCases) { plan in
                let liveProduct = store.product(for: plan)
                let isSelected = selectedPlan == plan
                let isOwned = store.purchasedProductIDs.contains(plan.rawValue)

                Button {
                    selectedPlan = plan
                    ForgeHaptics.light()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(liveProduct?.displayName ?? plan.fallbackTitle)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                if plan.isRecommended {
                                    Text(L10n.t("paywall.best_value"))
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(ForgeTheme.success.opacity(0.2))
                                        .foregroundStyle(ForgeTheme.success)
                                        .clipShape(Capsule())
                                }
                            }
                            Text(liveProduct?.description ?? plan.rawValue)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(liveProduct?.displayPrice ?? plan.fallbackPrice)
                                .font(.headline.monospacedDigit().weight(.bold))
                                .foregroundStyle(isSelected ? ForgeTheme.accent : .primary)
                            if isOwned {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(ForgeTheme.success)
                            }
                        }
                    }
                    .padding(14)
                    .background(isSelected ? ForgeTheme.accent.opacity(0.12) : ForgeTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(isSelected ? ForgeTheme.accent : Color.primary.opacity(0.12), lineWidth: isSelected ? 2 : 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                Task { await store.purchase(selectedPlan) }
            } label: {
                HStack {
                    if store.isPurchasing {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "crown.fill")
                    }
                    Text(L10n.t("paywall.purchase_btn"))
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(ForgeTheme.accent)
            .disabled(store.isPurchasing)

            HStack(spacing: 20) {
                Button(L10n.t("paywall.restore")) {
                    Task { await store.restorePurchases() }
                }
                .font(.caption.weight(.semibold))
                .disabled(store.isPurchasing)

                if store.isPro {
                    Button(L10n.t("paywall.manage")) {
                        showManageSubscriptions = true
                    }
                    .font(.caption.weight(.semibold))
                }
            }
            .padding(.top, 4)
        }
    }
}
