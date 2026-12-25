import SwiftUI

public struct RootTabView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared
    @ObservedObject private var prefs = AppPreferences.shared
    @State private var selectedTab: Int = 0
    @State private var libraryInitialSegment: ProfileLibraryView.LibrarySegment = .installed
    @State private var libraryInitialProvider: HubSearchProvider = .featured
    @State private var showDebugPaywall: Bool = false
    @State private var showDebugSettings: Bool = false

    public var body: some View {
        TabView(selection: $selectedTab) {
            DashboardView(coordinator: coordinator)
                .tag(0)
                .tabItem {
                    Label(L10n.t("tab.dashboard"), systemImage: "gauge.with.dots.needle.67percent")
                }

            ProfileLibraryView(
                coordinator: coordinator,
                initialSegment: libraryInitialSegment,
                initialHubProvider: libraryInitialProvider
            ) {
                selectedTab = 0
            }
            .id("\(libraryInitialSegment.rawValue)-\(libraryInitialProvider.rawValue)")
            .tag(1)
            .tabItem {
                Label(L10n.t("tab.library"), systemImage: "cube.transparent.fill")
            }

            DataMonitorView(coordinator: coordinator)
                .tag(2)
                .tabItem {
                    Label(L10n.t("tab.monitor"), systemImage: "waveform.and.magnifyingglass")
                }

            DevicesAndChannelsView(coordinator: coordinator)
                .tag(3)
                .tabItem {
                    Label(L10n.t("tab.devices"), systemImage: "dot.radiowaves.left.and.right")
                }
        }
        .tint(ForgeTheme.accent)
        .environment(\.locale, l10n.effectiveLocale)
        .preferredColorScheme(prefs.preferredColorScheme)
        #if DEBUG
        .sheet(isPresented: $showDebugPaywall) {
            ProPaywallSheet()
        }
        .sheet(isPresented: $showDebugSettings) {
            SettingsAndGuideSheet(coordinator: coordinator)
        }
        .onAppear {
            applyDebugScreenshotSceneIfRequested()
        }
        #endif
    }

    #if DEBUG
    private func applyDebugScreenshotSceneIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-screenshot-scene"), idx + 1 < args.count else { return }
        let scene = args[idx + 1]

        // Pure English + sleek dark studio appearance for App Store & GitHub showcase
        LocalizationManager.shared.selectedLanguage = .en
        AppPreferences.shared.appearanceMode = .dark
        AppPreferences.shared.show3DFloorGrid = true

        switch scene {
        case "franka":
            selectedTab = 0
            var pkg = NvidiaRobotTemplates.ur10Collaborator()
            pkg.manifest.name = "Universal Robots UR10e (6-DOF)"
            if pkg.manifest.pages.indices.contains(0) { pkg.manifest.pages[0].title = "6-DOF Arm" }
            if pkg.manifest.pages.indices.contains(1) { pkg.manifest.pages[1].title = "Telemetry" }
            _ = coordinator.applyHotReload(pkg, silentBanner: true, persist: false)
            coordinator.activeBanner = nil
            coordinator.liveJointAngles = ["j1": 18, "j2": -32, "j3": 58, "j4": -25, "j5": 24, "j6": 15]

        case "px4":
            selectedTab = 0
            var pkg = RoboticsAndPX4Templates.px4VTOLAndTiltrotor()
            pkg.manifest.name = "PX4 Tiltrotor VTOL (MAVLink v2)"
            pkg.manifest.pages[0].title = "VTOL Flight"
            pkg.manifest.pages[1].title = "MAVLink"
            _ = coordinator.applyHotReload(pkg, silentBanner: true, persist: false)
            coordinator.activeBanner = nil
            coordinator.setVehicleAttitudeLive(pitchDeg: 10, rollDeg: -14, yawDeg: 35, altitudeM: 8.5, groundspeed: 14.5, vtolState: "MC", sendRC: false)
            coordinator.telemetryValues["armed"] = .bool(true)
            coordinator.telemetryValues["battery"] = .double(23.8)
            coordinator.telemetryValues["flightMode"] = .string("POSCTL")

        case "hub":
            libraryInitialSegment = .discover
            libraryInitialProvider = .nvidiaIsaac
            selectedTab = 1

        case "monitor":
            selectedTab = 2
            var pkg = RoboticsAndPX4Templates.px4Multicopter()
            pkg.manifest.name = "PX4 Multicopter (MAVLink v2)"
            _ = coordinator.applyHotReload(pkg, silentBanner: true, persist: false)
            coordinator.switchTransportMode(to: .mock)
            coordinator.connect(device: BLEDeviceSummary(id: MockBLETransport.mockPX4ID, name: "TD-PX4-FMU", rssi: -38, supportsSelfDescribing: false, isSimulated: true))

        case "devices":
            selectedTab = 3
            coordinator.relayStatusText = "Standby"
            coordinator.mqttStatusText = "Standby"
            coordinator.bluetoothStatusText = "Hardware Simulator Ready"
            coordinator.switchTransportMode(to: .mock)
            coordinator.connect(device: BLEDeviceSummary(id: MockBLETransport.mockRobotID, name: "TD-Robot-X1 (Self-Describing)", rssi: -42, supportsSelfDescribing: true, isSimulated: true))

        case "paywall":
            selectedTab = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                showDebugPaywall = true
            }

        default:
            break
        }
    }
    #endif
}
