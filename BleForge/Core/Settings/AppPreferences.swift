import Foundation
import SwiftUI
import UIKit

public enum AppAppearanceMode: String, CaseIterable, Identifiable, Codable {
    case system = "system"
    case dark = "dark"
    case light = "light"

    public var id: String { rawValue }

    public var displayName: String {
        let isZH = LocalizationManager.shared.resolvedLanguageCode.hasPrefix("zh")
        switch self {
        case .system: return isZH ? "跟随系统" : "System"
        case .dark: return isZH ? "深色模式" : "Dark"
        case .light: return isZH ? "浅色模式" : "Light"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

public enum HubMirrorPolicy: String, CaseIterable, Identifiable, Codable {
    case auto = "auto"
    case chinaAccelerated = "china"
    case globalDirect = "global"

    public var id: String { rawValue }

    public var displayName: String {
        let isZH = LocalizationManager.shared.resolvedLanguageCode.hasPrefix("zh")
        switch self {
        case .auto: return isZH ? "自动容灾 (CDN 优先)" : "Auto (CDN First)"
        case .chinaAccelerated: return isZH ? "国内加速优先 (jsDelivr / hf-mirror)" : "Asia Mirror Priority"
        case .globalDirect: return isZH ? "海外直连优先 (GitHub / HF)" : "Global Direct Priority"
        }
    }
}

/// Centralized, persistent global preferences controlling appearance, haptics, screen wake lock,
/// 3D viewport rendering, BLE control TX cadence, WebSocket gateway, and Hub mirror strategy.
@MainActor
public final class AppPreferences: ObservableObject {
    public static let shared = AppPreferences()

    public enum Keys {
        public static let appearance = "eu.w0x7ce.twindeck.pref.appearance"
        public static let haptics = "eu.w0x7ce.twindeck.pref.haptics"
        public static let keepAwake = "eu.w0x7ce.twindeck.pref.keep_awake"
        public static let show3DDefault = "eu.w0x7ce.twindeck.pref.show_3d_default"
        public static let show3DGrid = "eu.w0x7ce.twindeck.pref.show_3d_grid"
        public static let show3DJointRings = "eu.w0x7ce.twindeck.pref.show_3d_joint_rings"
        public static let bleRateHz = "eu.w0x7ce.twindeck.pref.ble_rate_hz"
        public static let wsBridge = "eu.w0x7ce.twindeck.pref.ws_bridge"
        public static let autoSelfDesc = "eu.w0x7ce.twindeck.pref.auto_self_desc"
        public static let mirrorPolicy = "eu.w0x7ce.twindeck.pref.mirror_policy"
    }

    private let defaults: UserDefaults

    @Published public var appearanceMode: AppAppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: Keys.appearance) }
    }

    @Published public var hapticsEnabled: Bool {
        didSet { defaults.set(hapticsEnabled, forKey: Keys.haptics) }
    }

    @Published public var keepScreenAwake: Bool {
        didSet {
            defaults.set(keepScreenAwake, forKey: Keys.keepAwake)
            UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
        }
    }

    @Published public var show3DByDefault: Bool {
        didSet { defaults.set(show3DByDefault, forKey: Keys.show3DDefault) }
    }

    @Published public var show3DFloorGrid: Bool {
        didSet { defaults.set(show3DFloorGrid, forKey: Keys.show3DGrid) }
    }

    @Published public var show3DJointRings: Bool {
        didSet { defaults.set(show3DJointRings, forKey: Keys.show3DJointRings) }
    }

    @Published public var bleCommandRateHz: Int {
        didSet { defaults.set(bleCommandRateHz, forKey: Keys.bleRateHz) }
    }

    @Published public var wsBridgeEnabled: Bool {
        didSet { defaults.set(wsBridgeEnabled, forKey: Keys.wsBridge) }
    }

    @Published public var autoFetchSelfDescribing: Bool {
        didSet { defaults.set(autoFetchSelfDescribing, forKey: Keys.autoSelfDesc) }
    }

    @Published public var hubMirrorPolicy: HubMirrorPolicy {
        didSet { defaults.set(hubMirrorPolicy.rawValue, forKey: Keys.mirrorPolicy) }
    }

    public var bleCommandMinInterval: TimeInterval {
        1.0 / Double(max(5, min(60, bleCommandRateHz)))
    }

    public var preferredColorScheme: ColorScheme? {
        appearanceMode.colorScheme
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.appearanceMode = AppAppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        self.hapticsEnabled = defaults.object(forKey: Keys.haptics) as? Bool ?? true
        self.keepScreenAwake = defaults.object(forKey: Keys.keepAwake) as? Bool ?? false
        self.show3DByDefault = defaults.object(forKey: Keys.show3DDefault) as? Bool ?? true
        self.show3DFloorGrid = defaults.object(forKey: Keys.show3DGrid) as? Bool ?? true
        self.show3DJointRings = defaults.object(forKey: Keys.show3DJointRings) as? Bool ?? false
        let savedRate = defaults.integer(forKey: Keys.bleRateHz)
        self.bleCommandRateHz = [10, 20, 30].contains(savedRate) ? savedRate : 20
        self.wsBridgeEnabled = defaults.object(forKey: Keys.wsBridge) as? Bool ?? true
        self.autoFetchSelfDescribing = defaults.object(forKey: Keys.autoSelfDesc) as? Bool ?? true
        self.hubMirrorPolicy = HubMirrorPolicy(rawValue: defaults.string(forKey: Keys.mirrorPolicy) ?? "") ?? .auto

        UIApplication.shared.isIdleTimerDisabled = self.keepScreenAwake
    }

    public func resetToDefaults() {
        appearanceMode = .system
        hapticsEnabled = true
        keepScreenAwake = false
        show3DByDefault = true
        show3DFloorGrid = true
        show3DJointRings = false
        bleCommandRateHz = 20
        wsBridgeEnabled = true
        autoFetchSelfDescribing = true
        hubMirrorPolicy = .auto
    }
}
