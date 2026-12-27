import SceneKit
import SwiftUI

public enum Scene3DInteractionMode: String, CaseIterable, Identifiable {
    case orbit = "视角"
    case dragJoint = "拖关节"
    case dragIK = "末端 IK"
    case dragVehicle = "操控载具"

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .orbit: return L10n.t("scene3d.mode.orbit")
        case .dragJoint: return L10n.t("scene3d.mode.drag_joint")
        case .dragIK: return L10n.t("scene3d.mode.drag_ik")
        case .dragVehicle: return L10n.t("scene3d.mode.drag_vehicle")
        }
    }
}

public enum IKSolverKind: String, CaseIterable, Identifiable, Sendable {
    case jacobianDLS = "dls"
    case analytical = "analytical"
    case ccd = "ccd"

    public var id: String { rawValue }

    public var localizedLabel: String {
        switch self {
        case .jacobianDLS: return L10n.bi("6-DOF 雅可比", "6-DOF DLS")
        case .analytical: return L10n.bi("解析多解", "Analytical")
        case .ccd: return L10n.bi("CCD 快速", "CCD")
        }
    }
}

public struct Interactive3DViewportView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared
    @ObservedObject private var prefs = AppPreferences.shared
    @StateObject private var playbackController = TrajectoryPlaybackController()
    let modelType: Model3DType
    let customRig: CustomRigSpec?
    let assets: [String: Data]
    let rigSignature: String
    let jointSpecs: [JointAxisSpec]
    let jointAction: String
    let jointTarget: String

    public init(
        coordinator: AppCoordinator,
        modelType: Model3DType,
        customRig: CustomRigSpec? = nil,
        assets: [String: Data] = [:],
        rigSignature: String = "",
        jointSpecs: [JointAxisSpec],
        jointAction: String,
        jointTarget: String
    ) {
        self.coordinator = coordinator
        self.modelType = modelType
        self.customRig = customRig
        self.assets = assets
        self.rigSignature = rigSignature
        self.jointSpecs = jointSpecs
        self.jointAction = jointAction
        self.jointTarget = jointTarget
    }

    @State private var interactionMode: Scene3DInteractionMode = .orbit
    @State private var selectedJointID: String?
    @State private var lockedJointIDs: Set<String> = []
    @State private var localJointAngles: [String: Double] = [:]
    @State private var tuningMap: [String: JointTuningParams] = [:]
    @State private var showJointParamsSheet: Bool = false
    @State private var resetCameraToken: Int = 0
    @State private var isExpandedFullscreen: Bool = false

    // v1.2 ROS / MoveIt workbench states
    @State private var ikSolverKind: IKSolverKind = .jacobianDLS
    @State private var gizmoFrame: GizmoReferenceFrame = .world
    @State private var lastManipulability: Float = 0
    @State private var lastAnalyticalSolutions: [AnalyticalIKSolution] = []
    @State private var selectedBranchIndex: Int = 0
    @State private var nullSpaceGain: Double = 0.18
    @State private var collisionReport: CollisionReport = .clear
    @State private var collisionCheckEnabled: Bool = true
    @State private var cachedTrajectory: PlannedTrajectory?
    @State private var waypoints: [JointWaypoint] = []
    @State private var trajectoryProfile: TrajectoryProfile = .quinticPolynomial
    @State private var showTrajectoryPanel: Bool = false
    @State private var showTFOverlay: Bool = false
    @State private var showConfigEditor: Bool = false
    @State private var missingMeshes: [String] = []
    @State private var loadedMeshesCount: Int = 0
    @State private var trajectoryTrailPoints: [SIMD3<Float>] = []
    @State private var planning = false
    @State private var rrtStatusMessage: String?

    // Morphology-specific kinematic control states
    @State private var quadBodyHeightCm: Double = 30
    @State private var quadPitchDeg: Double = 0
    @State private var quadRollDeg: Double = 0
    @State private var humanoidSquatRatio: Double = 0.15

    private var isVehicleModel: Bool {
        if customRig?.vehicleControl == true { return true }
        switch modelType {
        case .multicopter, .fixedWing, .vtol, .helicopter, .rover, .usv, .uuv:
            return true
        default:
            return false
        }
    }

    private var supportsArmIK: Bool {
        if let rig = customRig {
            return rig.primaryIKChain().jointIDs.count >= 2
        }
        return modelType == .arm6 || modelType == .arm7
    }

    private var availableModes: [Scene3DInteractionMode] {
        var modes: [Scene3DInteractionMode] = [.orbit]
        if !jointSpecs.isEmpty {
            modes.append(.dragJoint)
        }
        if supportsArmIK {
            modes.append(.dragIK)
        }
        if isVehicleModel {
            modes.append(.dragVehicle)
        }
        return modes
    }

    private var selectedSpec: JointAxisSpec? {
        guard let id = selectedJointID else { return nil }
        return jointSpecs.first(where: { $0.id == id })
    }

    public var body: some View {
        ForgeCard {
            VStack(alignment: .leading, spacing: 10) {
                headerRow
                viewportCanvas(height: 270)

                // Clicking any joint in 3D immediately reveals its precision teach-pendant control card
                if let spec = selectedSpec {
                    selectedJointInspectorCard(spec: spec)
                }

                // Morphology-specific kinematic / vehicle simulation controls
                morphologyKinematicsPanel

                if !jointSpecs.isEmpty {
                    waypointTrajectoryPanel
                    jointLockBar
                }
            }
        }
        .onAppear {
            if isVehicleModel {
                interactionMode = .dragVehicle
            }
            if !availableIKSolvers.contains(ikSolverKind) {
                ikSolverKind = .jacobianDLS
            }
            seedInitialAngles()
            evaluateCollisions()
        }
        .onChange(of: waypoints) { _, _ in rebuildTrajectory() }
        .onChange(of: trajectoryProfile) { _, _ in rebuildTrajectory() }
        .onChange(of: lockedJointIDs) { _, _ in
            playbackController.stop()
            lastAnalyticalSolutions = []
            trajectoryTrailPoints = []
        }
        .onChange(of: coordinator.liveJointAngles) { _, _ in evaluateCollisions() }
        .onDisappear {
            playbackController.stop()
        }
        .onChange(of: coordinator.activePackage.manifest.id) { _, _ in
            playbackController.stop()
            waypoints.removeAll()
            trajectoryTrailPoints.removeAll()
            rrtStatusMessage = nil
            lastAnalyticalSolutions.removeAll()
            selectedBranchIndex = 0
            collisionReport = .clear
            lockedJointIDs.removeAll()
            tuningMap.removeAll()
            selectedJointID = nil
            if isVehicleModel {
                interactionMode = .dragVehicle
            } else if !availableModes.contains(interactionMode) {
                interactionMode = .orbit
            }
            if !availableIKSolvers.contains(ikSolverKind) {
                ikSolverKind = .jacobianDLS
            }
            seedInitialAngles()
            evaluateCollisions()
        }
        .sheet(isPresented: $showJointParamsSheet) {
            if let spec = selectedSpec {
                jointParameterEditorSheet(spec: spec)
            }
        }
        .sheet(isPresented: $showConfigEditor) {
            ProfileEditorView(coordinator: coordinator, originalPackage: coordinator.activePackage)
        }
        .fullScreenCover(isPresented: $isExpandedFullscreen) {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 12) {
                        headerRow
                        viewportCanvas(height: 390)
                        if let spec = selectedSpec {
                            selectedJointInspectorCard(spec: spec)
                        }
                        morphologyKinematicsPanel
                        if !jointSpecs.isEmpty {
                            waypointTrajectoryPanel
                            jointLockBar
                        }
                    }
                    .padding(14)
                }
                .background(ForgeTheme.surfaceBackground)
                .navigationTitle("3D 数字孪生示教器 · \(modelType.displayName)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.t("scene3d.fullscreen_done")) { isExpandedFullscreen = false }
                    }
                }
            }
        }
    }

    // MARK: - Top Header & Mode Switcher

    private var headerRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Label(customRig?.name ?? modelType.displayName, systemImage: modelType.symbolName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                if !jointSpecs.isEmpty {
                    Text("\(jointSpecs.count) DOF")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if loadedMeshesCount > 0 && missingMeshes.isEmpty {
                    Label("\(loadedMeshesCount)", systemImage: "cube.transparent")
                        .font(.caption.bold())
                        .foregroundStyle(ForgeTheme.success)
                }
            }
            HStack(spacing: 6) {
                Text(L10n.bi("视图", "View"))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                if collisionCheckEnabled && collisionReport.hasCollision {
                    Text(L10n.bi("碰撞警告", "COLLISION"))
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(ForgeTheme.danger.opacity(0.22))
                        .foregroundStyle(ForgeTheme.danger)
                        .clipShape(Capsule())
                }
                Text(
                    coordinator.wifiConnectionState.isConnected
                        ? coordinator.wifiConfig.kind.shortBadge
                        : (coordinator.connectionState.isConnected ? L10n.bi("实物同步", "LIVE BLE") : L10n.bi("3D 仿真", "3D SIM"))
                )
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((coordinator.isAnyHardwareConnected ? ForgeTheme.success : ForgeTheme.accent).opacity(0.18))
                    .foregroundStyle(coordinator.isAnyHardwareConnected ? ForgeTheme.success : ForgeTheme.accent)
                    .clipShape(Capsule())

                Button {
                    showTFOverlay.toggle()
                    ForgeHaptics.light()
                } label: {
                    Text("TF")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(showTFOverlay ? ForgeTheme.accent : .secondary)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if !jointSpecs.isEmpty {
                    Button {
                        prefs.show3DJointRings.toggle()
                        ForgeHaptics.light()
                    } label: {
                        Image(systemName: prefs.show3DJointRings ? "circle.circle.fill" : "circle.dashed")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(prefs.show3DJointRings ? ForgeTheme.accent : .secondary)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button {
                    showConfigEditor = true
                    ForgeHaptics.light()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    resetCameraToken += 1
                    ForgeHaptics.light()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if !isExpandedFullscreen {
                    Button { isExpandedFullscreen = true } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            if !missingMeshes.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(ForgeTheme.warning)
                    Text(L10n.bi("缺少 \(missingMeshes.count) 个网格: \(missingMeshes.prefix(2).joined(separator: ", "))", "Missing \(missingMeshes.count) mesh(es): \(missingMeshes.prefix(2).joined(separator: ", "))"))
                        .font(.caption2)
                        .lineLimit(1)
                    Spacer()
                    Button(L10n.bi("查看配置", "Inspect")) {
                        showConfigEditor = true
                    }
                    .font(.caption2.weight(.semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(ForgeTheme.warning.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if availableModes.count > 1 {
                Picker("交互模式", selection: $interactionMode) {
                    ForEach(availableModes) { m in
                        Text(m.localizedTitle).tag(m)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    // MARK: - Inline Selected Joint Precision Teach Pendant

    private func selectedJointInspectorCard(spec: JointAxisSpec) -> some View {
        let tuning = tuningFor(spec)
        let isLocked = lockedJointIDs.contains(spec.id)
        let current = mergedJointAngles()[spec.id] ?? spec.defaultValue ?? 0
        let unit = spec.unit ?? "°"
        let isFineRange = (tuning.maxLimit - tuning.minLimit) <= 2.0
        let valFmt = isFineRange ? "%.3f%@" : "%.1f%@"
        let sliderStep = isFineRange ? 0.002 : max(0.5, tuning.stepDeg)
        let hwFeedback = spec.bindKey.flatMap { coordinator.telemetryValues[$0]?.doubleValue }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isLocked ? ForgeTheme.warning : ForgeTheme.success)
                    .frame(width: 8, height: 8)
                Text(spec.label)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Spacer()
                if coordinator.connectionState.isConnected, let fb = hwFeedback {
                    Text(String(format: L10n.bi("实物 ", "ACT ") + valFmt, fb, unit))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(String(format: valFmt, current, unit))
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(isLocked ? ForgeTheme.warning : ForgeTheme.accent)

                Button {
                    if isLocked { lockedJointIDs.remove(spec.id) } else { lockedJointIDs.insert(spec.id) }
                    ForgeHaptics.medium()
                } label: {
                    Image(systemName: isLocked ? "lock.fill" : "lock.open")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isLocked ? ForgeTheme.warning : .secondary)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    showJointParamsSheet = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selectedJointID = nil
                        if interactionMode == .dragJoint {
                            interactionMode = .orbit
                        }
                    }
                    ForgeHaptics.light()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityLabel(L10n.bi("取消选中关节", "Deselect Joint"))
            }

            let lo = min(tuning.minLimit, tuning.maxLimit)
            let hi = max(lo + 1e-4, max(tuning.minLimit, tuning.maxLimit))
            let safeStep = (sliderStep > 0 && sliderStep <= (hi - lo)) ? sliderStep : max(1e-4, (hi - lo) / 100.0)
            let safeCurrent = max(lo, min(hi, current.isFinite ? current : lo))

            Slider(
                value: Binding(
                    get: { safeCurrent },
                    set: { newVal in
                        guard !isLocked else { return }
                        applyJointUpdate(spec: spec, newDisplayAngle: newVal, forceSend: false)
                    }
                ),
                in: lo...hi,
                step: safeStep,
                onEditingChanged: { editing in
                    if !editing && !isLocked {
                        let cur = mergedJointAngles()[spec.id] ?? spec.defaultValue ?? lo
                        applyJointUpdate(spec: spec, newDisplayAngle: max(lo, min(hi, cur)), forceSend: true)
                    }
                }
            )
            .tint(isLocked ? ForgeTheme.warning : ForgeTheme.accent)
            .disabled(isLocked)

            HStack(spacing: 6) {
                if isFineRange {
                    stepButton("-0.01", delta: -0.01, spec: spec, disabled: isLocked)
                    stepButton("-0.002", delta: -0.002, spec: spec, disabled: isLocked)
                } else {
                    stepButton("-10", delta: -10, spec: spec, disabled: isLocked)
                    stepButton("-1", delta: -1, spec: spec, disabled: isLocked)
                }
                Button(L10n.bi("归零", "Zero")) {
                    guard !isLocked else { return }
                    ForgeHaptics.light()
                    applyJointUpdate(spec: spec, newDisplayAngle: spec.defaultValue ?? 0, forceSend: true)
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isLocked)
                if isFineRange {
                    stepButton("+0.002", delta: 0.002, spec: spec, disabled: isLocked)
                    stepButton("+0.01", delta: 0.01, spec: spec, disabled: isLocked)
                } else {
                    stepButton("+1", delta: 1, spec: spec, disabled: isLocked)
                    stepButton("+10", delta: 10, spec: spec, disabled: isLocked)
                }
                Spacer()
                Text(String(format: isFineRange ? "[%.2f..%.2f]" : "[%.0f..%.0f]", tuning.minLimit, tuning.maxLimit))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder((isLocked ? ForgeTheme.warning : ForgeTheme.accent).opacity(0.30), lineWidth: 1)
        )
    }

    private func stepButton(_ title: String, delta: Double, spec: JointAxisSpec, disabled: Bool) -> some View {
        Button(title) {
            guard !disabled else { return }
            let cur = mergedJointAngles()[spec.id] ?? spec.defaultValue ?? 0
            ForgeHaptics.light()
            applyJointUpdate(spec: spec, newDisplayAngle: cur + delta, forceSend: true)
        }
        .font(.caption2.monospacedDigit().weight(.semibold))
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .disabled(disabled)
    }

    // MARK: - Morphology-Specific Kinematics Panel

    @ViewBuilder
    private var morphologyKinematicsPanel: some View {
        if supportsArmIK {
            armCartesianIKBar
        } else if modelType == .quadruped {
            quadrupedIKBar
        } else if modelType == .humanoid {
            humanoidKinematicsBar
        } else if isVehicleModel {
            vehicleSimulationPanel
        }
    }

    private var vehicleSimulationPanel: some View {
        let pitch = coordinator.telemetryValues["pitch"]?.doubleValue ?? 0
        let roll = coordinator.telemetryValues["roll"]?.doubleValue ?? 0
        let yaw = coordinator.telemetryValues["yaw"]?.doubleValue ?? 0
        let alt = coordinator.telemetryValues["altitude"]?.doubleValue ?? 0
        let isSurface = (modelType == .rover || modelType == .usv)
        let isUUV = (modelType == .uuv)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L10n.t("scene3d.vehicle_sim_title"), systemImage: modelType.symbolName)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(ForgeTheme.accent)
                Spacer()
                Button(L10n.t("scene3d.reset_level")) {
                    ForgeHaptics.light()
                    coordinator.setVehicleAttitudeLive(pitchDeg: 0, rollDeg: 0, yawDeg: 0, altitudeM: 0, groundspeed: 0, sendRC: true)
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: L10n.bi("俯仰 Pitch %+.0f°", "Pitch %+.0f°"), pitch))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { max(-45, min(45, pitch)) },
                            set: { coordinator.setVehicleAttitudeLive(pitchDeg: $0, sendRC: true) }
                        ),
                        in: -45...45
                    )
                    .tint(ForgeTheme.accent)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: L10n.bi("横滚 Roll %+.0f°", "Roll %+.0f°"), roll))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { max(-45, min(45, roll)) },
                            set: { coordinator.setVehicleAttitudeLive(rollDeg: $0, sendRC: true) }
                        ),
                        in: -45...45
                    )
                    .tint(ForgeTheme.warning)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: L10n.bi("航向 Yaw %.0f°", "Yaw %.0f°"), yaw))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { max(0, min(360, yaw)) },
                            set: { coordinator.setVehicleAttitudeLive(yawDeg: $0, sendRC: false) }
                        ),
                        in: 0...360
                    )
                    .tint(ForgeTheme.luaBadge)
                }

                if !isSurface {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: isUUV ? L10n.bi("潜深 %.1fm", "Depth %.1fm") : L10n.bi("高度 %.1fm", "Alt %.1fm"), alt))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Slider(
                            value: Binding(
                                get: { max(isUUV ? -10 : 0, min(15, alt)) },
                                set: { coordinator.setVehicleAttitudeLive(altitudeM: $0, sendRC: false) }
                            ),
                            in: (isUUV ? -10 : 0)...15
                        )
                        .tint(ForgeTheme.success)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        let spd = coordinator.telemetryValues["groundspeed"]?.doubleValue ?? 0
                        Text(String(format: L10n.bi("航速 %.1f m/s", "Speed %.1f m/s"), spd))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Slider(
                            value: Binding(
                                get: { max(0, min(10, spd)) },
                                set: { coordinator.setVehicleAttitudeLive(groundspeed: $0, sendRC: false) }
                            ),
                            in: 0...10
                        )
                        .tint(ForgeTheme.success)
                    }
                }
            }

            if modelType == .vtol {
                HStack(spacing: 8) {
                    Text(L10n.bi("VTOL 倾转吊舱:", "VTOL Tilt Pods:"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button(L10n.bi("MC 悬停 (0°)", "MC Hover (0°)")) {
                        ForgeHaptics.medium()
                        coordinator.setVehicleAttitudeLive(vtolState: "MC")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Button(L10n.bi("FW 巡航 (90°)", "FW Cruise (90°)")) {
                        ForgeHaptics.medium()
                        coordinator.setVehicleAttitudeLive(vtolState: "FW")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ForgeTheme.success)
                    .controlSize(.mini)
                }
            }
        }
        .padding(10)
        .background(ForgeTheme.accent.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var availableIKSolvers: [IKSolverKind] {
        if customRig?.joints.contains(where: { $0.type == .prismatic }) == true { return [.jacobianDLS] }
        if modelType == .arm6 && customRig == nil {
            return [.jacobianDLS, .analytical, .ccd]
        }
        return [.jacobianDLS, .ccd]
    }

    private func toolPosition(_ angles: [String: Double]) -> SIMD3<Float>? {
        if let rig = customRig {
            guard let built = JacobianIKSolver.buildGeneralChain(from: rig, currentValues: angles, specs: jointSpecs, lockedIDs: lockedJointIDs) else { return nil }
            return JacobianIKSolver.forwardKinematicsGeneral(
                chain: built.chain, tipLocalPosition: built.tipLocalPosition,
                tipLocalOrientation: built.tipLocalOrientation, baseOrientation: built.rootOrientation
            ).endEffectorPose.position
        }
        let seven = modelType == .arm7
        let chain = IKSolver.defaultArmChain(isSevenDOF: seven, specs: jointSpecs, currentValues: angles, lockedIDs: lockedJointIDs)
        return IKSolver.forwardKinematics(joints: chain, basePosition: IKSolver.armBase(seven)).endEffectorPosition
    }

    private func axisReadout(_ axis: String, _ value: Float, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(axis).foregroundStyle(color).bold()
            Text(String(format: "%.1f", value * 1000)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
    }

    private var armCartesianIKBar: some View {
        let isSeven = (modelType == .arm7)
        let ee = toolPosition(mergedJointAngles()) ?? .zero
        let zUp = (customRig?.upAxis ?? "z").lowercased() != "y"
        let xyz = zUp ? SIMD3(ee.x, -ee.z, ee.y) : ee

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(L10n.bi("末端位置", "Tool position"), systemImage: "move.3d")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(L10n.bi("基座坐标系 · mm", "Base frame · mm"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                axisReadout("X", xyz.x, .red)
                axisReadout("Y", xyz.y, .green)
                axisReadout("Z", xyz.z, .blue)
            }

            HStack(spacing: 6) {
                Picker(L10n.bi("求解器", "Solver"), selection: $ikSolverKind) {
                    ForEach(availableIKSolvers) { kind in
                        Text(kind.localizedLabel).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                Button {
                    gizmoFrame = (gizmoFrame == .world) ? .local : .world
                    ForgeHaptics.light()
                } label: {
                    Text(gizmoFrame.localizedLabel)
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            if ikSolverKind == .analytical && modelType == .arm6 && customRig == nil {
                HStack(spacing: 6) {
                    if let sol = lastAnalyticalSolutions.indices.contains(selectedBranchIndex) ? lastAnalyticalSolutions[selectedBranchIndex] : nil {
                        Text(L10n.bi("分支 \(selectedBranchIndex + 1)/\(lastAnalyticalSolutions.count): \(sol.branch.shortLabel)", "Branch \(selectedBranchIndex + 1)/\(lastAnalyticalSolutions.count): \(sol.branch.shortLabel)"))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(L10n.bi("点按 ±XYZ 或拖动 Gizmo 解算多解", "Jog ±XYZ or drag Gizmo to solve branches"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.bi("切换分支", "Cycle Branch")) {
                        cycleAnalyticalBranch()
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(lastAnalyticalSolutions.count < 2)
                }
            }

            if isSeven && ikSolverKind == .jacobianDLS {
                HStack(spacing: 8) {
                    Text(L10n.bi("零空间姿态", "Null-Space"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Slider(value: $nullSpaceGain, in: 0...0.5, step: 0.02)
                        .tint(ForgeTheme.luaBadge)
                    Text(String(format: "%.2f", nullSpaceGain))
                        .font(.caption2.monospacedDigit())
                        .frame(width: 30, alignment: .trailing)
                }
            }

            HStack(spacing: 6) {
                jogBtn("-X", SIMD3<Float>(-0.04, 0, 0))
                jogBtn("+X", SIMD3<Float>(0.04, 0, 0))
                jogBtn("-Y", -(zUp ? SIMD3<Float>(0, 0, -0.04) : SIMD3<Float>(0, 0.04, 0)))
                jogBtn("+Y", (zUp ? SIMD3<Float>(0, 0, -0.04) : SIMD3<Float>(0, 0.04, 0)))
                jogBtn("-Z", -(zUp ? SIMD3<Float>(0, 0.04, 0) : SIMD3<Float>(0, 0, 0.04)))
                jogBtn("+Z", (zUp ? SIMD3<Float>(0, 0.04, 0) : SIMD3<Float>(0, 0, 0.04)))
            }

            HStack(spacing: 6) {
                Button {
                    collisionCheckEnabled.toggle()
                    evaluateCollisions()
                    ForgeHaptics.light()
                } label: {
                    Label(
                        collisionCheckEnabled
                            ? (collisionReport.hasCollision
                                ? (collisionReport.pairs.first.map { "\($0.linkA) ↔ \($0.linkB == CollisionReport.floorLinkID ? L10n.bi("地面", "Floor") : $0.linkB)" } ?? L10n.bi("碰撞", "Collision"))
                                : L10n.bi("近似检测未见碰撞", "No overlap detected"))
                            : L10n.bi("碰撞检测: 关", "Collision: Off"),
                        systemImage: collisionCheckEnabled
                            ? (collisionReport.hasCollision ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                            : "shield.slash"
                    )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(
                        collisionCheckEnabled
                            ? (collisionReport.hasCollision ? ForgeTheme.danger : ForgeTheme.success)
                            : .secondary
                    )
                }
                .buttonStyle(.plain)

                Spacer()
                if lastManipulability > 0 {
                    Text(String(format: "w=%.3f", lastManipulability))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(8)
        .background(ForgeTheme.accent.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func jogBtn(_ label: String, _ delta: SIMD3<Float>) -> some View {
        Button(label) {
            ForgeHaptics.light()
            if let rig = customRig {
                let angles = mergedJointAngles()
                if let built = JacobianIKSolver.buildGeneralChain(from: rig, currentValues: angles, specs: jointSpecs, lockedIDs: lockedJointIDs) {
                    let fk = JacobianIKSolver.forwardKinematicsGeneral(
                        chain: built.chain,
                        tipLocalPosition: built.tipLocalPosition,
                        tipLocalOrientation: built.tipLocalOrientation,
                        baseOrientation: built.rootOrientation
                    )
                    let target = KinematicPose(position: fk.endEffectorPose.position + delta, orientation: fk.endEffectorPose.orientation)
                    var opts = JacobianIKOptions(positionOnly: ikSolverKind == .ccd)
                    opts.baseOrientation = built.rootOrientation
                    if let solved = JacobianIKSolver.solveCustomRig(rig: rig, target: target, currentValues: angles, specs: jointSpecs, lockedIDs: lockedJointIDs, options: opts) {
                        lastManipulability = solved.result.manipulability
                        for (jID, val) in solved.angles where !lockedJointIDs.contains(jID) {
                            if let spec = jointSpecs.first(where: { $0.id == jID }) {
                                applyJointUpdate(spec: spec, newDisplayAngle: val, forceSend: true)
                            }
                        }
                    }
                }
                return
            }

            let isSeven = (modelType == .arm7)
            let basePos = IKSolver.armBase(isSeven)
            let chain = IKSolver.defaultArmChain(isSevenDOF: isSeven, specs: jointSpecs, currentValues: mergedJointAngles(), lockedIDs: lockedJointIDs)
            let fkBefore = JacobianIKSolver.forwardKinematicsPose(joints: chain, basePosition: basePos)
            let target = KinematicPose(position: fkBefore.position + delta, orientation: fkBefore.orientation)

            switch ikSolverKind {
            case .jacobianDLS:
                let opts = JacobianIKOptions(nullSpaceGain: Float(nullSpaceGain), basePosition: basePos)
                let res = JacobianIKSolver.solve(joints: chain, target: target, options: opts)
                lastManipulability = res.manipulability
                for j in res.joints where !j.isLocked {
                    if let spec = jointSpecs.first(where: { $0.id == j.id }) {
                        applyJointUpdate(spec: spec, newDisplayAngle: Double(j.angleDeg), forceSend: true)
                    }
                }
            case .analytical:
                let sols = AnalyticalArmIK.solveWorkbenchUR10e(target: target, chain: chain)
                lastAnalyticalSolutions = sols
                if let best = AnalyticalArmIK.selectClosestSolution(from: sols) {
                    selectedBranchIndex = sols.firstIndex(of: best) ?? 0
                    for (jID, deg) in best.jointMap where !lockedJointIDs.contains(jID) {
                        if let spec = jointSpecs.first(where: { $0.id == jID }) {
                            applyJointUpdate(spec: spec, newDisplayAngle: deg, forceSend: true)
                        }
                    }
                }
            case .ccd:
                let solved = IKSolver.solveCCD(joints: chain, targetWorld: target.position, basePosition: basePos)
                for j in solved where !j.isLocked {
                    if let spec = jointSpecs.first(where: { $0.id == j.id }) {
                        applyJointUpdate(spec: spec, newDisplayAngle: Double(j.angleDeg), forceSend: true)
                    }
                }
            }
        }
        .font(.caption2.monospaced().weight(.bold))
        .frame(maxWidth: .infinity)
        .buttonStyle(.bordered)
        .controlSize(.mini)
    }

    private func cycleAnalyticalBranch() {
        guard let next = AnalyticalArmIK.cycleBranch(solutions: lastAnalyticalSolutions, currentIndex: selectedBranchIndex) else { return }
        selectedBranchIndex = next.index
        ForgeHaptics.medium()
        for (jID, deg) in next.solution.jointMap where !lockedJointIDs.contains(jID) {
            if let spec = jointSpecs.first(where: { $0.id == jID }) {
                applyJointUpdate(spec: spec, newDisplayAngle: deg, forceSend: true)
            }
        }
    }

    private var quadrupedIKBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("四足 12 轴解析腿部 IK (足端踩地 · 机身联动)", systemImage: "pawprint.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color(hex: "#76B900"))
                Spacer()
                Text(String(format: "H %.0fcm · P %.0f° · R %.0f°", quadBodyHeightCm, quadPitchDeg, quadRollDeg))
                    .font(.caption2.monospacedDigit())
            }
            HStack(spacing: 8) {
                Text("身高").font(.caption2).foregroundStyle(.secondary)
                Slider(value: $quadBodyHeightCm, in: 18...38, step: 1) { _ in }
                    .onChange(of: quadBodyHeightCm) { _, _ in applyQuadrupedBodyIK() }
                Text("俯仰").font(.caption2).foregroundStyle(.secondary)
                Slider(value: $quadPitchDeg, in: -20...20, step: 1) { _ in }
                    .onChange(of: quadPitchDeg) { _, _ in applyQuadrupedBodyIK() }
            }
            .tint(Color(hex: "#76B900"))
        }
        .padding(8)
        .background(Color(hex: "#76B900").opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func applyQuadrupedBodyIK() {
        let solved = QuadrupedKinematics.solveWholeBodyPose(
            bodyHeightMeters: quadBodyHeightCm / 100.0,
            pitchDeg: quadPitchDeg,
            rollDeg: quadRollDeg,
            lockedJoints: lockedJointIDs,
            currentAngles: mergedJointAngles()
        )
        for (jID, deg) in solved where !lockedJointIDs.contains(jID) {
            if let spec = jointSpecs.first(where: { $0.id == jID }) {
                applyJointUpdate(spec: spec, newDisplayAngle: deg, forceSend: false)
            }
        }
    }

    private var humanoidKinematicsBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("人形双腿闭链蹲起运动学 (Hip/Knee/Ankle 协同)", systemImage: "figure.stand")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color(hex: "#76B900"))
                Spacer()
                Text(String(format: "下蹲 %.0f%%", humanoidSquatRatio * 100))
                    .font(.caption2.monospacedDigit())
            }
            Slider(value: $humanoidSquatRatio, in: 0...1, step: 0.02)
                .tint(Color(hex: "#76B900"))
                .onChange(of: humanoidSquatRatio) { _, newRatio in
                    let solved = HumanoidKinematics.solveSquat(
                        squatRatio: newRatio,
                        lockedJoints: lockedJointIDs,
                        currentAngles: mergedJointAngles()
                    )
                    for (jID, deg) in solved where !lockedJointIDs.contains(jID) {
                        if let spec = jointSpecs.first(where: { $0.id == jID }) {
                            applyJointUpdate(spec: spec, newDisplayAngle: deg, forceSend: false)
                        }
                    }
                }
        }
        .padding(8)
        .background(Color(hex: "#76B900").opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Per-Joint Soft-Limit / Offset / Inversion Parameter Sheet

    private func jointParameterEditorSheet(spec: JointAxisSpec) -> some View {
        let binding = Binding<JointTuningParams>(
            get: { tuningFor(spec) },
            set: { tuningMap[spec.id] = $0 }
        )
        let isFine = (spec.max - spec.min) <= 2.0
        let unit = spec.unit ?? "°"
        let limitStep = isFine ? 0.01 : 5.0
        let minUpper = max(isFine ? -10.0 : -355.0, binding.wrappedValue.maxLimit - limitStep)
        let maxLower = min(isFine ? 10.0 : 355.0, binding.wrappedValue.minLimit + limitStep)
        return NavigationStack {
            Form {
                Section(L10n.bi("关节标识", "Joint Identity")) {
                    LabeledContent("ID", value: spec.id)
                    LabeledContent(L10n.bi("名称", "Name"), value: spec.label)
                }
                Section(L10n.bi("运动学限位与标定参数", "Kinematic Limits & Calibration")) {
                    Stepper(
                        String(format: L10n.bi("最小软限位: %.2f%@", "Min Soft Limit: %.2f%@"), binding.wrappedValue.minLimit, unit),
                        value: binding.minLimit,
                        in: (isFine ? -10.0 : -360.0)...minUpper,
                        step: limitStep
                    )
                    Stepper(
                        String(format: L10n.bi("最大软限位: %.2f%@", "Max Soft Limit: %.2f%@"), binding.wrappedValue.maxLimit, unit),
                        value: binding.maxLimit,
                        in: maxLower...(isFine ? 10.0 : 360.0),
                        step: limitStep
                    )
                    Stepper(
                        String(format: L10n.bi("零点标定偏置: %+.2f%@", "Zero Offset: %+.2f%@"), binding.wrappedValue.zeroOffsetDeg, unit),
                        value: binding.zeroOffsetDeg,
                        in: (isFine ? -1.0 : -45.0)...(isFine ? 1.0 : 45.0),
                        step: isFine ? 0.005 : 0.5
                    )
                    Stepper(
                        String(format: L10n.bi("滑块步进精度: %.3f%@", "Step Size: %.3f%@"), binding.wrappedValue.stepDeg, unit),
                        value: binding.stepDeg,
                        in: (isFine ? 0.001 : 0.5)...(isFine ? 0.1 : 10.0),
                        step: isFine ? 0.001 : 0.5
                    )
                    Toggle(L10n.bi("硬件旋转方向反转 (Invert)", "Invert Direction"), isOn: binding.inverted)
                }
                Section {
                    Button(L10n.bi("恢复出厂默认限位", "Reset Default Limits"), role: .destructive) {
                        tuningMap.removeValue(forKey: spec.id)
                    }
                }
            }
            .navigationTitle(L10n.bi("关节参数设定", "Joint Parameters"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.bi("完成", "Done")) { showJointParamsSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - 3D SceneKit Viewport

    @ViewBuilder
    private func viewportCanvas(height: CGFloat?) -> some View {
        ZStack(alignment: .bottomLeading) {
            SceneKitRepresentable(
                modelType: modelType,
                customRig: customRig,
                assets: assets,
                rigSignature: rigSignature,
                interactionMode: interactionMode,
                ikSolverKind: ikSolverKind,
                gizmoFrame: gizmoFrame,
                nullSpaceGain: Float(nullSpaceGain),
                collidingLinks: collisionCheckEnabled ? collisionReport.collidingLinks : [],
                jointSpecs: jointSpecs,
                jointAngles: mergedJointAngles(),
                telemetry: coordinator.telemetryValues,
                selectedJointID: selectedJointID,
                lockedJointIDs: lockedJointIDs,
                resetCameraToken: resetCameraToken,
                showFloorGrid: prefs.show3DFloorGrid,
                showAllJointRings: prefs.show3DJointRings,
                showTFOverlay: showTFOverlay,
                trajectoryTrailPoints: trajectoryTrailPoints,
                onMeshDiagnostics: { loaded, missing in
                    if loadedMeshesCount != loaded || missingMeshes != missing {
                        DispatchQueue.main.async {
                            loadedMeshesCount = loaded
                            missingMeshes = missing
                        }
                    }
                },
                onSelectJoint: { jID in
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if let jID {
                            if selectedJointID == jID {
                                selectedJointID = nil
                                if interactionMode == .dragJoint {
                                    interactionMode = .orbit
                                }
                            } else {
                                selectedJointID = jID
                                if interactionMode == .orbit {
                                    interactionMode = .dragJoint
                                }
                            }
                        } else {
                            selectedJointID = nil
                            if interactionMode == .dragJoint {
                                interactionMode = .orbit
                            }
                        }
                    }
                    ForgeHaptics.light()
                },
                onJointAngleChanged: { jID, newDeg, isFinal in
                    guard !lockedJointIDs.contains(jID),
                          let spec = jointSpecs.first(where: { $0.id == jID }) else { return }
                    applyJointUpdate(spec: spec, newDisplayAngle: newDeg, forceSend: isFinal)
                },
                onIKSolved: { updatedJoints, manip, isFinal in
                    lastManipulability = manip
                    var pose = [String: Double]()
                    for j in updatedJoints where !j.isLocked { pose[j.id] = Double(j.angleDeg) }
                    applyPose(pose, forceSend: isFinal)
                },
                onAnalyticalSolved: { solutions, bestIndex, isFinal in
                    lastAnalyticalSolutions = solutions
                    selectedBranchIndex = bestIndex
                    guard solutions.indices.contains(bestIndex) else { return }
                    applyPose(solutions[bestIndex].jointMap, forceSend: isFinal)
                },
                onDynamicIKSolved: { solvedMap, manip, isFinal in
                    lastManipulability = manip
                    applyPose(solvedMap, forceSend: isFinal)
                },
                onVehicleDragged: { pitchDeg, rollDeg, yawDeg, speed in
                    coordinator.setVehicleAttitudeLive(
                        pitchDeg: pitchDeg,
                        rollDeg: rollDeg,
                        yawDeg: yawDeg,
                        groundspeed: speed,
                        sendRC: true
                    )
                }
            )
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(ForgeTheme.accent.opacity(interactionMode == .orbit ? 0.18 : 0.60), lineWidth: interactionMode == .orbit ? 1 : 2)
            )

            Text(hudHintText)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.66))
                .clipShape(Capsule())
                .padding(8)
        }
    }

    private var hudHintText: String {
        switch interactionMode {
        case .orbit:
            return isVehicleModel
                ? L10n.bi("官方 STL 3D 模型 · 切「操控载具」可直接拖动仿真", "Official STL · Switch to Drive/Fly to drag live")
                : L10n.bi("点击 3D 任意关节即弹出精密调控面板", "Tap any 3D joint for precision teach-pendant")
        case .dragJoint:
            if let sel = selectedJointID {
                let locked = lockedJointIDs.contains(sel)
                let val = mergedJointAngles()[sel] ?? 0
                return locked
                    ? L10n.bi("🔒 \(sel.uppercased()) 已锁定", "🔒 \(sel.uppercased()) Locked")
                    : L10n.bi("拖动调节 \(sel.uppercased()): \(String(format: selectedSpec?.unit == "m" ? "%.3f m" : "%.1f°", val))", "Drag \(sel.uppercased()): \(String(format: selectedSpec?.unit == "m" ? "%.3f m" : "%.1f°", val))")
            }
            return L10n.bi("点选 3D 关节开始直接拖拽", "Tap a 3D joint to drag")
        case .dragIK:
            return lockedJointIDs.isEmpty
                ? L10n.bi("拖动 RGB 箭头平移 / 圆环旋转（\(gizmoFrame.localizedLabel) · \(ikSolverKind.localizedLabel)）", "Drag RGB arrows to move / rings to rotate (\(gizmoFrame.localizedLabel) · \(ikSolverKind.localizedLabel))")
                : L10n.bi("约束 IK · 已锁定 \(lockedJointIDs.count) 个 🔒 关节", "Constrained IK · \(lockedJointIDs.count) 🔒 locked")
        case .dragVehicle:
            let p = coordinator.telemetryValues["pitch"]?.doubleValue ?? 0
            let r = coordinator.telemetryValues["roll"]?.doubleValue ?? 0
            let y = coordinator.telemetryValues["yaw"]?.doubleValue ?? 0
            return (modelType == .rover || modelType == .usv)
                ? String(format: L10n.bi("拖动 3D 转向/推进 · HDG %.0f°", "Drag to Steer/Drive · HDG %.0f°"), y)
                : String(format: L10n.bi("拖动 3D 控姿 · P %+.0f° R %+.0f°", "Drag Attitude · P %+.0f° R %+.0f°"), p, r)
        }
    }

    // MARK: - Joint Lock & Quick Selection Strip

    private var jointLockBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.bi("全部关节（点选调参 · 点 🔒 锁定不受 IK 带动）", "Joints (Tap to select · 🔒 Lock from IK)"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if !lockedJointIDs.isEmpty {
                    Button(L10n.bi("全部解锁", "Unlock All")) {
                        lockedJointIDs.removeAll()
                        ForgeHaptics.light()
                    }
                    .font(.caption2.weight(.semibold))
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(jointSpecs) { spec in
                        let isSelected = selectedJointID == spec.id
                        let isLocked = lockedJointIDs.contains(spec.id)
                        let deg = mergedJointAngles()[spec.id] ?? spec.defaultValue ?? 0

                        HStack(spacing: 4) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    if selectedJointID == spec.id {
                                        selectedJointID = nil
                                        if interactionMode == .dragJoint {
                                            interactionMode = .orbit
                                        }
                                    } else {
                                        selectedJointID = spec.id
                                    }
                                }
                                ForgeHaptics.light()
                            } label: {
                                Text("\(spec.id.uppercased()) \(String(format: spec.unit == "m" ? "%.3f m" : "%.0f°", deg))")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                            }
                            .buttonStyle(.plain)

                            Button {
                                if isLocked { lockedJointIDs.remove(spec.id) } else { lockedJointIDs.insert(spec.id) }
                                ForgeHaptics.medium()
                            } label: {
                                Image(systemName: isLocked ? "lock.fill" : "lock.open")
                                    .font(.caption2)
                                    .foregroundStyle(isLocked ? ForgeTheme.warning : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            isLocked
                                ? ForgeTheme.warning.opacity(0.18)
                                : (isSelected ? ForgeTheme.success.opacity(0.22) : Color.primary.opacity(0.06))
                        )
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().strokeBorder(
                                isLocked ? ForgeTheme.warning.opacity(0.65) : (isSelected ? ForgeTheme.success.opacity(0.75) : Color.clear),
                                lineWidth: 1
                            )
                        )
                    }
                }
            }
        }
    }

    // MARK: - Mini-MoveIt Waypoint Trajectory Planner & Playback Panel

    private var waypointTrajectoryPanel: some View {
        let planned = cachedTrajectory

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showTrajectoryPanel.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showTrajectoryPanel ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.bold))
                        Label(
                            L10n.bi("轨迹规划器 (\(waypoints.count) 路点)", "Trajectory Planner (\(waypoints.count) WPs)"),
                            systemImage: "point.topleft.down.curvedto.point.bottomright.up"
                        )
                        .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(ForgeTheme.luaBadge)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    recordCurrentWaypoint()
                } label: {
                    Label(L10n.bi("记录", "+WP"), systemImage: "plus.circle.fill")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if let planned {
                    Button {
                        toggleTrajectoryPlayback(planned)
                    } label: {
                        Image(systemName: playbackController.isPlaying ? "pause.fill" : "play.fill")
                            .font(.caption2.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(playbackController.isPlaying ? ForgeTheme.warning : ForgeTheme.success)
                    .controlSize(.mini)
                }
            }

            if showTrajectoryPanel {
                HStack(spacing: 8) {
                    Picker(L10n.bi("插值", "Profile"), selection: $trajectoryProfile) {
                        ForEach(TrajectoryProfile.allCases) { p in
                            Text(p.localizedLabel).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)

                    Button {
                        playbackController.setLoop(!playbackController.loopEnabled)
                        ForgeHaptics.light()
                    } label: {
                        Image(systemName: "repeat")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(playbackController.loopEnabled ? ForgeTheme.accent : .secondary)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    if let planned, lockedJointIDs.isEmpty, coordinator.wifiConnectionState.isConnected && coordinator.wifiConfig.kind == .rosBridgeWS {
                        Button {
                            coordinator.publishTrajectoryOverWiFi(planned)
                            ForgeHaptics.medium()
                        } label: {
                            Text("ROS2")
                                .font(.caption2.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ForgeTheme.accent)
                        .controlSize(.mini)
                    }
                }

                if let planned {
                    VStack(spacing: 3) {
                        Slider(
                            value: Binding(
                                get: { playbackController.progress },
                                set: { newProg in
                                    playbackController.seek(to: newProg, trajectory: planned) { sample, isFinal in
                                        applyTrajectorySample(sample, forceSend: isFinal)
                                    }
                                }
                            ),
                            in: 0...1
                        )
                        .tint(ForgeTheme.luaBadge)
                        HStack {
                            Text(String(format: "%.2fs / %.2fs", playbackController.currentTime, planned.totalDuration))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(L10n.bi("停止", "Stop")) {
                                playbackController.stop()
                                ForgeHaptics.light()
                            }
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let planned, supportsArmIK && waypoints.count >= 2 {
                    HStack(spacing: 6) {
                        Button {
                            runRRTConnectPlanning()
                        } label: {
                            Label(L10n.bi("RRT-Connect 避障规划", "RRT-Connect Plan"), systemImage: "point.3.connected.trianglepath.dotted")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(planning || playbackController.isPlaying)

                        Button {
                            updateTrajectoryTrailPreview(from: planned)
                            ForgeHaptics.light()
                        } label: {
                            Label(L10n.bi("显示轨迹线", "3D Trail"), systemImage: "scribble.variable")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Spacer()
                    }
                }
                if let msg = rrtStatusMessage {
                    Text(msg)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if waypoints.isEmpty {
                    Text(L10n.bi("调整姿态后点「记录」添加路点，≥2 个路点即可生成平滑轨迹预览与真机回放。", "Pose the robot and tap +WP. Add 2+ waypoints to preview and replay smooth trajectories."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 4) {
                        ForEach(Array(waypoints.enumerated()), id: \.element.id) { idx, wp in
                            HStack(spacing: 6) {
                                Button {
                                    jumpToWaypoint(wp)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("#\(idx + 1)")
                                            .font(.caption2.monospacedDigit().weight(.bold))
                                            .foregroundStyle(ForgeTheme.luaBadge)
                                        Text(wp.name)
                                            .font(.caption2.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                Text(String(format: "%.1fs", wp.durationSeconds))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Button {
                                    waypoints = TrajectoryPlanner.moveUp(waypoints, id: wp.id)
                                    ForgeHaptics.light()
                                } label: {
                                    Image(systemName: "arrow.up").font(.caption2)
                                }
                                .buttonStyle(.plain)
                                .disabled(idx == 0)
                                Button {
                                    waypoints = TrajectoryPlanner.moveDown(waypoints, id: wp.id)
                                    ForgeHaptics.light()
                                } label: {
                                    Image(systemName: "arrow.down").font(.caption2)
                                }
                                .buttonStyle(.plain)
                                .disabled(idx + 1 >= waypoints.count)
                                Button(role: .destructive) {
                                    playbackController.stop()
                                    waypoints = TrajectoryPlanner.delete(waypoints, id: wp.id)
                                    ForgeHaptics.light()
                                } label: {
                                    Image(systemName: "trash").font(.caption2).foregroundStyle(ForgeTheme.danger)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }
            }
        }
        .padding(8)
        .background(ForgeTheme.luaBadge.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func rebuildTrajectory() {
        playbackController.stop()
        cachedTrajectory = TrajectoryPlanner.plan(waypoints: waypoints, profile: trajectoryProfile,
                                                  sampleRateHz: 60, jointIDs: jointSpecs.map(\.id))
        if let planned = cachedTrajectory, !trajectoryTrailPoints.isEmpty {
            updateTrajectoryTrailPreview(from: planned)
        } else {
            trajectoryTrailPoints = []
        }
    }

    private func recordCurrentWaypoint() {
        let angles = mergedJointAngles()
        var eePos: [Double]? = nil
        if supportsArmIK, let p = toolPosition(angles) {
            eePos = [Double(p.x), Double(p.y), Double(p.z)]
        }
        let wp = JointWaypoint(
            name: L10n.bi("路点 \(waypoints.count + 1)", "Pose \(waypoints.count + 1)"),
            jointAnglesDeg: angles,
            endEffectorPosition: eePos,
            durationSeconds: 1.5
        )
        waypoints.append(wp)
        showTrajectoryPanel = true
        ForgeHaptics.medium()
    }

    private func jumpToWaypoint(_ wp: JointWaypoint) {
        ForgeHaptics.light()
        playbackController.stop()
        applyPose(wp.jointAnglesDeg, forceSend: true)
    }

    private func toggleTrajectoryPlayback(_ planned: PlannedTrajectory) {
        if playbackController.isPlaying {
            playbackController.pause()
        } else {
            playbackController.play(trajectory: planned) { sample, isFinal in
                applyTrajectorySample(sample, forceSend: isFinal)
            }
        }
        ForgeHaptics.medium()
    }

    private func applyTrajectorySample(_ sample: TrajectorySample, forceSend: Bool) {
        applyPose(sample.positions, forceSend: forceSend)
    }

    private func applyPose(_ values: [String: Double], forceSend: Bool) {
        guard coordinator.activePackage.rigSignature == rigSignature else { return }
        var frame: [(String, String?, Double, Double)] = []
        for spec in jointSpecs where !lockedJointIDs.contains(spec.id) {
            guard let value = values[spec.id], value.isFinite else { continue }
            let tuning = tuningFor(spec)
            let q = max(tuning.minLimit, min(tuning.maxLimit, value))
            frame.append((spec.id, spec.bindKey, q, tuning.toHardwareAngle(displayAngle: q)))
        }
        coordinator.setJointFrame(frame, action: jointAction, target: jointTarget, forceSend: forceSend)
    }

    private func runRRTConnectPlanning() {
        guard !planning, waypoints.count >= 2, let first = waypoints.first, let last = waypoints.last else { return }
        let request = waypoints
        let generation = coordinator.sceneGeneration
        let locks = lockedJointIDs
        var start = first.jointAnglesDeg
        for id in locks { start[id] = mergedJointAngles()[id] }
        let rig = customRig
        let seven = modelType == .arm7
        let specs = jointSpecs
        let ids = rig == nil ? (1...(seven ? 7 : 6)).map { "j\($0)" } : specs.map(\.id)
        planning = true
        rrtStatusMessage = L10n.bi("正在检查路径…", "Checking path…")
        Task { @MainActor in
            defer { planning = false }
            let result = await Task.detached(priority: .userInitiated) { [start] in
                let options = RRTConnectOptions(maxIterations: 500, stepSizeDeg: 18, edgeCheckStepDeg: 3, smoothingIterations: 35)
                if let rig {
                    return RRTConnectPlanner.planRig(rig, specs: specs, start: start, goal: last.jointAnglesDeg,
                                                     lockedIDs: locks, options: options)
                }
                let joints = IKSolver.defaultArmChain(isSevenDOF: seven, specs: specs, currentValues: start, lockedIDs: locks)
                return RRTConnectPlanner.planArmChain(joints: joints, goalAnglesDeg: last.jointAnglesDeg,
                    lockedIDs: locks, basePosition: IKSolver.armBase(seven), options: options)
            }.value
            guard generation == coordinator.sceneGeneration, request == waypoints, locks == lockedJointIDs,
                  !playbackController.isPlaying else { rrtStatusMessage = nil; return }
            finishPlanning(result, ids: ids)
        }
    }

    private func finishPlanning(_ res: RRTConnectResult, ids: [String]) {
        if res.success {
            let newWPs = res.toWaypoints(jointIDs: ids, segmentDurationSeconds: 0.8)
            waypoints = newWPs
            rrtStatusMessage = L10n.bi(
                "RRT-Connect：\(newWPs.count) 个路点通过近似碰撞检查（\(res.iterations) 次迭代）",
                "RRT-Connect: \(newWPs.count) WPs passed approximate checks (\(res.iterations) iters)"
            )
            if let planned = TrajectoryPlanner.plan(waypoints: newWPs, profile: trajectoryProfile, sampleRateHz: 30, jointIDs: ids) {
                updateTrajectoryTrailPreview(from: planned)
            }
            ForgeHaptics.notify(.success)
        } else {
            rrtStatusMessage = L10n.bi("RRT-Connect 失败：\(res.failureReason ?? "未找到无碰撞路径")", "RRT-Connect failed: \(res.failureReason ?? "no path")")
            ForgeHaptics.notify(.error)
        }
    }

    private func updateTrajectoryTrailPreview(from planned: PlannedTrajectory) {
        let step = max(1, planned.samples.count / 60)
        var points = stride(from: 0, to: planned.samples.count, by: step).compactMap {
            toolPosition(planned.samples[$0].positions)
        }
        if let last = planned.samples.last, let point = toolPosition(last.positions), point != points.last {
            points.append(point)
        }
        trajectoryTrailPoints = points
    }

    // MARK: - Helpers

    private func tuningFor(_ spec: JointAxisSpec) -> JointTuningParams {
        tuningMap[spec.id] ?? JointTuningParams(spec: spec)
    }

    private func seedInitialAngles() {
        for j in jointSpecs {
            if coordinator.liveJointAngles[j.id] == nil {
                coordinator.liveJointAngles[j.id] = j.defaultValue ?? 0
            }
        }
    }

    private func mergedJointAngles() -> [String: Double] {
        var result = coordinator.liveJointAngles
        for j in jointSpecs {
            if result[j.id] == nil {
                let key = j.bindKey ?? j.id
                result[j.id] = coordinator.telemetryValues[key]?.doubleValue ?? j.defaultValue ?? 0
            }
        }
        return result
    }

    private func evaluateCollisions() {
        guard collisionCheckEnabled else {
            collisionReport = .clear
            return
        }
        let angles = mergedJointAngles()
        if let rig = customRig {
            collisionReport = CollisionChecker.checkCustomRig(rig, jointValues: angles, floorY: 0.0)
        } else if modelType == .arm6 || modelType == .arm7 {
            let chain = IKSolver.defaultArmChain(isSevenDOF: modelType == .arm7, specs: jointSpecs, currentValues: angles, lockedIDs: lockedJointIDs)
            collisionReport = CollisionChecker.checkArmChain(joints: chain, basePosition: IKSolver.armBase(modelType == .arm7), floorY: 0.0)
        } else {
            collisionReport = .clear
        }
    }

    private func applyJointUpdate(spec: JointAxisSpec, newDisplayAngle: Double, forceSend: Bool) {
        guard coordinator.activePackage.rigSignature == rigSignature else { return }
        let tuning = tuningFor(spec)
        let clamped = max(tuning.minLimit, min(tuning.maxLimit, newDisplayAngle))
        let hwAngle = tuning.toHardwareAngle(displayAngle: clamped)
        coordinator.setJointAngleLive(
            id: spec.id,
            bindKey: spec.bindKey,
            displayAngle: clamped,
            hardwareAngle: hwAngle,
            action: jointAction,
            target: jointTarget,
            forceSend: forceSend
        )
    }
}

// MARK: - SceneKit UIViewRepresentable

private struct SceneKitRepresentable: UIViewRepresentable {
    let modelType: Model3DType
    let customRig: CustomRigSpec?
    let assets: [String: Data]
    let rigSignature: String
    let interactionMode: Scene3DInteractionMode
    let ikSolverKind: IKSolverKind
    let gizmoFrame: GizmoReferenceFrame
    let nullSpaceGain: Float
    let collidingLinks: Set<String>
    let jointSpecs: [JointAxisSpec]
    let jointAngles: [String: Double]
    let telemetry: [String: AnyValue]
    let selectedJointID: String?
    let lockedJointIDs: Set<String>
    let resetCameraToken: Int
    let showFloorGrid: Bool
    let showAllJointRings: Bool
    let showTFOverlay: Bool
    let trajectoryTrailPoints: [SIMD3<Float>]
    let onMeshDiagnostics: (Int, [String]) -> Void
    let onSelectJoint: (String?) -> Void
    let onJointAngleChanged: (String, Double, Bool) -> Void
    let onIKSolved: ([KinematicJoint], Float, Bool) -> Void
    let onAnalyticalSolved: ([AnalyticalIKSolution], Int, Bool) -> Void
    let onDynamicIKSolved: ([String: Double], Float, Bool) -> Void
    let onVehicleDragged: (Double?, Double?, Double?, Double?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.backgroundColor = UIColor(red: 0.055, green: 0.078, blue: 0.125, alpha: 1.0)

        let rig = Robot3DSceneRig(modelType: modelType, customRig: customRig, assets: assets, rigSignature: rigSignature, initialAngles: jointAngles)
        context.coordinator.rig = rig
        context.coordinator.scnView = view
        view.scene = rig.scene
        view.pointOfView = rig.cameraNode
        onMeshDiagnostics(rig.loadedMeshCount, rig.missingMeshNames)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.isEnabled = (interactionMode != .orbit)
        view.addGestureRecognizer(pan)
        context.coordinator.panRecognizer = pan

        return view
    }

    static func dismantleUIView(_ uiView: SCNView, coordinator: Coordinator) {
        uiView.isPlaying = false
        uiView.allowsCameraControl = false
        uiView.pointOfView = nil
        coordinator.panRecognizer?.isEnabled = false
        coordinator.rig?.teardown()
        coordinator.rig = nil
        uiView.scene = nil
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        let coord = context.coordinator
        coord.parent = self

        if coord.rig?.modelType != modelType || coord.rig?.rigSignature != rigSignature {
            coord.rig?.teardown()
            let newRig = Robot3DSceneRig(modelType: modelType, customRig: customRig, assets: assets, rigSignature: rigSignature, initialAngles: jointAngles)
            coord.rig = newRig
            coord.lastTrail = []
            uiView.scene = newRig.scene
            uiView.pointOfView = newRig.cameraNode
            onMeshDiagnostics(newRig.loadedMeshCount, newRig.missingMeshNames)
        }

        if coord.lastResetToken != resetCameraToken {
            coord.lastResetToken = resetCameraToken
            coord.rig?.resetCamera()
            uiView.pointOfView = coord.rig?.cameraNode
        }

        let allowOrbit = (interactionMode == .orbit)
        uiView.allowsCameraControl = allowOrbit
        coord.panRecognizer?.isEnabled = !allowOrbit

        coord.rig?.setFloorGridVisible(showFloorGrid)
        coord.rig?.setTFOverlayVisible(showTFOverlay)
        if coord.lastTrail != trajectoryTrailPoints, let rig = coord.rig {
            coord.lastTrail = trajectoryTrailPoints
            rig.setTrajectoryPath(trajectoryTrailPoints.map { rig.rootBodyNode.simdConvertPosition($0, to: nil) })
        }
        coord.rig?.applyTelemetryAndJoints(
            jointAngles: jointAngles,
            telemetry: telemetry,
            selectedJointID: selectedJointID,
            lockedJointIDs: lockedJointIDs,
            showAllJointRings: showAllJointRings,
            showActiveJointRing: selectedJointID != nil
        )
        coord.rig?.applyCollisionHighlights(collidingLinks: collidingLinks)

        // Show RViz-style 6-axis RGB Interactive Marker Gizmo when in End IK mode
        let showGizmo = (interactionMode == .dragIK)
        if !showGizmo {
            coord.rig?.updateGizmo(visible: false, pose: KinematicPose(), frame: gizmoFrame)
            return
        }
        if let rig = coord.rig {
            let eePose: KinematicPose
            if customRig != nil {
                eePose = rig.currentEndEffectorWorldPose(
                    isSevenDOF: false,
                    specs: jointSpecs,
                    currentValues: jointAngles,
                    lockedIDs: lockedJointIDs
                )
            } else {
                let chain = IKSolver.defaultArmChain(
                    isSevenDOF: modelType == .arm7,
                    specs: jointSpecs,
                    currentValues: jointAngles,
                    lockedIDs: lockedJointIDs
                )
                eePose = JacobianIKSolver.forwardKinematicsPose(joints: chain, basePosition: IKSolver.armBase(modelType == .arm7))
            }
            rig.updateGizmo(visible: showGizmo, pose: eePose, frame: gizmoFrame)
        }
    }

    final class Coordinator: NSObject {
        var parent: SceneKitRepresentable
        var rig: Robot3DSceneRig?
        weak var scnView: SCNView?
        var panRecognizer: UIPanGestureRecognizer?
        var lastResetToken: Int = 0
        var lastTrail: [SIMD3<Float>] = []
        private var dragStartAngle: Double = 0
        private var dragStartIKPose = KinematicPose()
        private var activeGizmoHandle: GizmoHandle?
        private var dragStartAxisT: Float = 0
        private var dragStartAxisDir: SIMD3<Float> = SIMD3<Float>(1, 0, 0)
        private var dragStartPlaneHit: SIMD3<Float>?
        private var dragStartPitch: Double = 0
        private var dragStartRoll: Double = 0
        private var dragStartYaw: Double = 0

        init(parent: SceneKitRepresentable) { self.parent = parent }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = scnView else { return }
            let loc = gesture.location(in: view)
            let hits = view.hitTest(loc, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            for hit in hits {
                if GizmoHandle.from(node: hit.node) != nil { return }
                var node: SCNNode? = hit.node
                while let n = node {
                    if let name = n.name, name.hasPrefix("joint:") {
                        parent.onSelectJoint(String(name.dropFirst("joint:".count)))
                        return
                    }
                    node = n.parent
                }
            }
            // Tapping empty space (or non-joint body) dismisses the active joint selection & ring
            if parent.selectedJointID != nil {
                parent.onSelectJoint(nil)
            }
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view = scnView else { return }
            let translation = gesture.translation(in: view)
            let location = gesture.location(in: view)
            let isFinal = (gesture.state == .ended || gesture.state == .cancelled)

            if parent.interactionMode == .dragJoint {
                guard let jID = parent.selectedJointID,
                      !parent.lockedJointIDs.contains(jID),
                      let spec = parent.jointSpecs.first(where: { $0.id == jID }) else { return }

                if gesture.state == .began {
                    dragStartAngle = parent.jointAngles[jID] ?? spec.defaultValue ?? 0
                } else if gesture.state == .changed || isFinal {
                    let gain = spec.unit == "m" ? (spec.max - spec.min) / 300 : 0.55
                    let delta = Double(translation.x - translation.y) * gain
                    let clamped = max(spec.min, min(spec.max, dragStartAngle + delta))
                    rig?.setJointAngleImmediate(id: jID, degrees: clamped)
                    parent.onJointAngleChanged(jID, clamped, isFinal)
                }
            } else if parent.interactionMode == .dragIK {
                handleIKPan(gesture: gesture, view: view, location: location, translation: translation, isFinal: isFinal)
            } else if parent.interactionMode == .dragVehicle {
                let isSurface = (parent.modelType == .rover || parent.modelType == .usv)
                let alt = parent.telemetry["altitude"]?.doubleValue ?? 0
                if gesture.state == .began {
                    dragStartPitch = parent.telemetry["pitch"]?.doubleValue ?? 0
                    dragStartRoll = parent.telemetry["roll"]?.doubleValue ?? 0
                    dragStartYaw = parent.telemetry["yaw"]?.doubleValue ?? 0
                } else if gesture.state == .changed || isFinal {
                    if isSurface {
                        let newYaw = dragStartYaw + Double(translation.x) * 0.45
                        let newSpeed = max(0, min(10, Double(-translation.y) * 0.04))
                        let pitchTilt = max(-8, min(8, Double(-translation.y) * 0.05))
                        rig?.setVehiclePoseImmediate(pitchDeg: pitchTilt, rollDeg: 0, yawDeg: newYaw, altitudeM: 0)
                        parent.onVehicleDragged(pitchTilt, 0, newYaw, isFinal ? 0 : newSpeed)
                    } else {
                        let newRoll = max(-45, min(45, dragStartRoll + Double(translation.x) * 0.35))
                        let newPitch = max(-45, min(45, dragStartPitch - Double(translation.y) * 0.35))
                        rig?.setVehiclePoseImmediate(pitchDeg: newPitch, rollDeg: newRoll, yawDeg: dragStartYaw, altitudeM: alt)
                        parent.onVehicleDragged(newPitch, newRoll, nil, nil)
                    }
                }
            }
        }

        private func handleIKPan(
            gesture: UIPanGestureRecognizer,
            view: SCNView,
            location: CGPoint,
            translation: CGPoint,
            isFinal: Bool
        ) {
            guard let rig = rig else { return }

            if gesture.state == .began {
                // Compute starting EE pose
                if parent.customRig != nil {
                    dragStartIKPose = rig.currentEndEffectorWorldPose(
                        isSevenDOF: false,
                        specs: parent.jointSpecs,
                        currentValues: parent.jointAngles,
                        lockedIDs: parent.lockedJointIDs
                    )
                } else {
                    let chain = IKSolver.defaultArmChain(
                        isSevenDOF: parent.modelType == .arm7,
                        specs: parent.jointSpecs,
                        currentValues: parent.jointAngles,
                        lockedIDs: parent.lockedJointIDs
                    )
                    dragStartIKPose = JacobianIKSolver.forwardKinematicsPose(joints: chain, basePosition: IKSolver.armBase(parent.modelType == .arm7))
                }

                // Hit-test the RViz Interactive Marker Gizmo handles
                let hits = view.hitTest(location, options: [
                    .searchMode: SCNHitTestSearchMode.all.rawValue,
                    .ignoreHiddenNodes: true
                ])
                activeGizmoHandle = hits.compactMap { GizmoHandle.from(node: $0.node) }.first
                rig.interactiveGizmo.setHighlighted(activeGizmoHandle)

                if let handle = activeGizmoHandle,
                   let ray = InteractiveMarkerGizmo.cameraRay(at: location, in: view) {
                    let axis = rig.interactiveGizmo.worldAxis(for: handle, endEffectorOrientation: dragStartIKPose.orientation)
                    dragStartAxisDir = axis
                    if handle.isTranslation && handle != .freeDrag {
                        dragStartAxisT = InteractiveMarkerGizmo.projectRayOntoAxis(
                            rayOrigin: ray.origin,
                            rayDir: ray.direction,
                            axisOrigin: dragStartIKPose.position,
                            unitAxis: axis
                        ) ?? 0
                    } else if handle.isRotation {
                        dragStartPlaneHit = InteractiveMarkerGizmo.intersectRayWithPlane(
                            rayOrigin: ray.origin,
                            rayDir: ray.direction,
                            planeOrigin: dragStartIKPose.position,
                            unitNormal: axis
                        )
                    }
                }
                return
            }

            guard gesture.state == .changed || isFinal else { return }

            // Compute target 6-DOF pose from active gizmo handle (or free screen-plane drag)
            var targetPose = dragStartIKPose
            var positionOnly = (parent.ikSolverKind == .ccd)

            if let handle = activeGizmoHandle,
               handle != .freeDrag,
               let ray = InteractiveMarkerGizmo.cameraRay(at: location, in: view) {
                if handle.isTranslation {
                    if let tNow = InteractiveMarkerGizmo.projectRayOntoAxis(
                        rayOrigin: ray.origin,
                        rayDir: ray.direction,
                        axisOrigin: dragStartIKPose.position,
                        unitAxis: dragStartAxisDir
                    ) {
                        let deltaT = max(-1.2 as Float, min(1.2 as Float, tNow - dragStartAxisT))
                        targetPose.position = dragStartIKPose.position + dragStartAxisDir * deltaT
                    }
                } else if handle.isRotation {
                    positionOnly = false
                    if let pStart = dragStartPlaneHit,
                       let pNow = InteractiveMarkerGizmo.intersectRayWithPlane(
                        rayOrigin: ray.origin,
                        rayDir: ray.direction,
                        planeOrigin: dragStartIKPose.position,
                        unitNormal: dragStartAxisDir
                       ),
                       let deltaAngle = InteractiveMarkerGizmo.signedRingAngle(
                        origin: dragStartIKPose.position,
                        unitNormal: dragStartAxisDir,
                        startPoint: pStart,
                        currentPoint: pNow
                       ) {
                        let qDelta = simd_quatf(angle: deltaAngle, axis: dragStartAxisDir)
                        targetPose.orientation = simd_normalize(qDelta * dragStartIKPose.orientation)
                    }
                }
            } else {
                // Free viewport drag fallback
                targetPose.position = SIMD3<Float>(
                    max(-1.4, min(1.4, dragStartIKPose.position.x + Float(translation.x) * 0.0035)),
                    max(0.08, min(1.6, dragStartIKPose.position.y - Float(translation.y) * 0.0035)),
                    dragStartIKPose.position.z
                )
            }

            // Clamp floor height so dragged gizmo stays nicely above ground
            targetPose.position.y = max(0.04, targetPose.position.y)

            // Drive active IK solver (Dynamic URDF / Analytical / 6-DOF Jacobian DLS / CCD)
            if let customRig = parent.customRig {
                if parent.ikSolverKind == .ccd {
                    let solved = rig.solveDynamicTreeCCD(
                        targetWorld: targetPose.position,
                        lockedJointIDs: parent.lockedJointIDs,
                        currentAngles: parent.jointAngles,
                        specs: parent.jointSpecs
                    )
                    parent.onDynamicIKSolved(solved, 0, isFinal)
                } else if let solved = rig.solveDynamicRigJacobianIK(
                    rig: customRig,
                    target: targetPose,
                    lockedJointIDs: parent.lockedJointIDs,
                    currentAngles: parent.jointAngles,
                    specs: parent.jointSpecs,
                    positionOnly: positionOnly
                ) {
                    rig.updateGizmo(visible: true, pose: solved.result.endEffectorPose, frame: parent.gizmoFrame)
                    parent.onDynamicIKSolved(solved.angles, solved.result.manipulability, isFinal)
                }
            } else {
                let isSeven = (parent.modelType == .arm7)
                let basePos = IKSolver.armBase(isSeven)
                let chain = IKSolver.defaultArmChain(
                    isSevenDOF: isSeven,
                    specs: parent.jointSpecs,
                    currentValues: parent.jointAngles,
                    lockedIDs: parent.lockedJointIDs
                )

                switch parent.ikSolverKind {
                case .jacobianDLS:
                    let opts = JacobianIKOptions(
                        maxIterations: 28,
                        positionOnly: positionOnly,
                        nullSpaceGain: isSeven ? parent.nullSpaceGain : 0,
                        basePosition: basePos
                    )
                    let res = JacobianIKSolver.solve(joints: chain, target: targetPose, options: opts)
                    for j in res.joints where !j.isLocked {
                        rig.setJointAngleImmediate(id: j.id, degrees: Double(j.angleDeg))
                    }
                    rig.updateGizmo(visible: true, pose: res.endEffectorPose, frame: parent.gizmoFrame)
                    parent.onIKSolved(res.joints, res.manipulability, isFinal)

                case .analytical:
                    if !isSeven && chain.count == 6 {
                        let sols = AnalyticalArmIK.solveWorkbenchUR10e(target: targetPose, chain: chain)
                        if let best = AnalyticalArmIK.selectClosestSolution(from: sols),
                           let idx = sols.firstIndex(of: best) {
                            for (jID, deg) in best.jointMap where !parent.lockedJointIDs.contains(jID) {
                                rig.setJointAngleImmediate(id: jID, degrees: deg)
                            }
                            parent.onAnalyticalSolved(sols, idx, isFinal)
                        }
                    } else {
                        let res = JacobianIKSolver.solve(joints: chain, target: targetPose, options: JacobianIKOptions(maxIterations: 28, basePosition: basePos))
                        for j in res.joints where !j.isLocked {
                            rig.setJointAngleImmediate(id: j.id, degrees: Double(j.angleDeg))
                        }
                        parent.onIKSolved(res.joints, res.manipulability, isFinal)
                    }

                case .ccd:
                    let solved = IKSolver.solveCCD(joints: chain, targetWorld: targetPose.position, basePosition: basePos)
                    for j in solved where !j.isLocked {
                        rig.setJointAngleImmediate(id: j.id, degrees: Double(j.angleDeg))
                    }
                    let fk = JacobianIKSolver.forwardKinematicsPose(joints: solved, basePosition: basePos)
                    rig.updateGizmo(visible: true, pose: fk, frame: parent.gizmoFrame)
                    parent.onIKSolved(solved, 0, isFinal)
                }
            }

            if isFinal {
                activeGizmoHandle = nil
                dragStartPlaneHit = nil
                rig.interactiveGizmo.setHighlighted(nil)
            }
        }
    }
}
