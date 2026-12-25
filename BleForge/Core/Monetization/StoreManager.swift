import Foundation
import StoreKit
import SwiftUI

public enum TwinDeckProductID: String, CaseIterable, Identifiable, Sendable {
    case proYearly = "eu.w0x7ce.twindeck.pro.yearly"
    case proMonthly = "eu.w0x7ce.twindeck.pro.monthly"
    case proLifetime = "eu.w0x7ce.twindeck.pro.lifetime"

    public var id: String { rawValue }

    public var fallbackTitle: String {
        switch self {
        case .proYearly: return "TwinDeck Pro · Yearly"
        case .proMonthly: return "TwinDeck Pro · Monthly"
        case .proLifetime: return "TwinDeck Pro · Lifetime"
        }
    }

    public var fallbackPrice: String {
        switch self {
        case .proYearly: return "¥128 / yr"
        case .proMonthly: return "¥18 / mo"
        case .proLifetime: return "¥198"
        }
    }

    public var isRecommended: Bool {
        self == .proYearly
    }
}

public enum StorePurchaseError: LocalizedError {
    case failedVerification
    case productUnavailable

    public var errorDescription: String? {
        switch self {
        case .failedVerification:
            return "App Store transaction signature verification failed."
        case .productUnavailable:
            return "Product is not yet available from App Store Connect. Test with TwinDeck.storekit in Xcode or Sandbox."
        }
    }
}

@MainActor
public final class StoreManager: ObservableObject {
    public static let shared = StoreManager()

    @Published public private(set) var products: [Product] = []
    @Published public private(set) var purchasedProductIDs: Set<String> = []
    @Published public private(set) var isLoadingProducts: Bool = false
    @Published public private(set) var isPurchasing: Bool = false
    @Published public var lastMessage: String?

    private var updatesTask: Task<Void, Never>?

    public var isPro: Bool {
        !purchasedProductIDs.isEmpty
    }

    public var activePlanSummary: String {
        if purchasedProductIDs.contains(TwinDeckProductID.proLifetime.rawValue) {
            return "Lifetime Pro"
        }
        if purchasedProductIDs.contains(TwinDeckProductID.proYearly.rawValue) {
            return "Yearly Pro"
        }
        if purchasedProductIDs.contains(TwinDeckProductID.proMonthly.rawValue) {
            return "Monthly Pro"
        }
        return "Free"
    }

    public init() {
        updatesTask = listenForTransactions()
        Task {
            await loadProducts()
            await refreshEntitlements()
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    public func product(for id: TwinDeckProductID) -> Product? {
        products.first(where: { $0.id == id.rawValue })
    }

    public func loadProducts() async {
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        do {
            let ids = TwinDeckProductID.allCases.map(\.rawValue)
            let loaded = try await Product.products(for: ids)
            let order = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
            self.products = loaded.sorted { (order[$0.id] ?? 99) < (order[$1.id] ?? 99) }
        } catch {
            self.lastMessage = error.localizedDescription
        }
    }

    public func purchase(_ productID: TwinDeckProductID) async {
        guard let product = product(for: productID) else {
            await loadProducts()
            guard let retried = product(for: productID) else {
                lastMessage = StorePurchaseError.productUnavailable.localizedDescription
                return
            }
            await purchase(product: retried)
            return
        }
        await purchase(product: product)
    }

    public func purchase(product: Product) async {
        isPurchasing = true
        lastMessage = nil
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                await transaction.finish()
                await refreshEntitlements()
                ForgeHaptics.notify(.success)
                lastMessage = L10n.t("paywall.unlocked_banner")
            case .userCancelled:
                break
            case .pending:
                lastMessage = "Purchase pending approval."
            @unknown default:
                break
            }
        } catch {
            ForgeHaptics.notify(.error)
            lastMessage = error.localizedDescription
        }
    }

    public func restorePurchases() async {
        isPurchasing = true
        lastMessage = nil
        defer { isPurchasing = false }

        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if isPro {
                ForgeHaptics.notify(.success)
                lastMessage = L10n.t("paywall.unlocked_banner")
            } else {
                lastMessage = "No active purchases found for this Apple ID."
            }
        } catch {
            ForgeHaptics.notify(.error)
            lastMessage = error.localizedDescription
        }
    }

    public func refreshEntitlements() async {
        var active: Set<String> = []
        let validIDs = Set(TwinDeckProductID.allCases.map(\.rawValue))

        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result,
               validIDs.contains(tx.productID),
               tx.revocationDate == nil {
                if let exp = tx.expirationDate, exp < Date() {
                    continue
                }
                active.insert(tx.productID)
            }
        }
        self.purchasedProductIDs = active
    }

    private func listenForTransactions() -> Task<Void, Never> {
        Task.detached(priority: .background) { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                if case .verified(let tx) = result {
                    await tx.finish()
                    await self.refreshEntitlements()
                }
            }
        }
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified:
            throw StorePurchaseError.failedVerification
        case .verified(let safe):
            return safe
        }
    }
}
