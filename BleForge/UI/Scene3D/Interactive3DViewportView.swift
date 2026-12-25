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

public struct Interactive3DViewportView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared
    @ObservedObject private var prefs = AppPreferences.shared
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
                viewportCanvas(height: 250)

                // Clicking any joint in 3D immediately reveals its precision teach-pendant control card
                if let spec = selectedSpec {
                    selectedJointInspectorCard(spec: spec)
                }

                // Morphology-specific kinematic / vehicle simulation controls
                morphologyKinematicsPanel

                if !jointSpecs.isEmpty {
                    jointLockBar
                }
            }
        }
        .onAppear {
            if isVehicleModel {
                interactionMode = .dragVehicle
            }
            seedInitialAngles()
        }
        .onChange(of: coordinator.activePackage.manifest.id) { _, _ in
            lockedJointIDs.removeAll()
            tuningMap.removeAll()
            selectedJointID = nil
            if isVehicleModel {
                interactionMode = .dragVehicle
            } else if !availableModes.contains(interactionMode) {
                interactionMode = .orbit
            }
            seedInitialAngles()
        }
        .sheet(isPresented: $showJointParamsSheet) {
            if let spec = selectedSpec {
                jointParameterEditorSheet(spec: spec)
            }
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
            HStack(spacing: 8) {
                Label(modelType.displayName, systemImage: modelType.symbolName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(coordinator.connectionState.isConnected ? L10n.bi("实物同步", "LIVE BLE") : L10n.bi("3D 仿真", "3D SIM"))
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background((coordinator.connectionState.isConnected ? ForgeTheme.success : ForgeTheme.accent).opacity(0.18))
                    .foregroundStyle(coordinator.connectionState.isConnected ? ForgeTheme.success : ForgeTheme.accent)
                    .clipShape(Capsule())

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

            Slider(
                value: Binding(
                    get: { max(tuning.minLimit, min(tuning.maxLimit, current)) },
                    set: { newVal in
                        guard !isLocked else { return }
                        applyJointUpdate(spec: spec, newDisplayAngle: newVal, forceSend: false)
                    }
                ),
                in: tuning.minLimit...tuning.maxLimit,
                step: sliderStep,
                onEditingChanged: { editing in
                    if !editing && !isLocked {
                        let cur = mergedJointAngles()[spec.id] ?? spec.defaultValue ?? 0
                        applyJointUpdate(spec: spec, newDisplayAngle: cur, forceSend: true)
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

    private var armCartesianIKBar: some View {
        let isSeven = (modelType == .arm7)
        let chain = IKSolver.defaultArmChain(isSevenDOF: isSeven, specs: jointSpecs, currentValues: mergedJointAngles(), lockedIDs: lockedJointIDs)
        let ee = IKSolver.forwardKinematics(joints: chain, basePosition: SIMD3<Float>(0, 0.14, 0)).endEffectorPosition

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(L10n.bi("末端正/逆运动学 (Cartesian IK)", "End-Effector Cartesian IK"), systemImage: "move.3d")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(ForgeTheme.accent)
                Spacer()
                Text(String(format: "X:%.0f Y:%.0f Z:%.0f mm", ee.x * 1000, ee.z * 1000, ee.y * 1000))
                    .font(.caption2.monospacedDigit().weight(.semibold))
            }
            HStack(spacing: 6) {
                jogBtn("-X", SIMD3<Float>(-0.04, 0, 0))
                jogBtn("+X", SIMD3<Float>(0.04, 0, 0))
                jogBtn("-Y", SIMD3<Float>(0, 0, -0.04))
                jogBtn("+Y", SIMD3<Float>(0, 0, 0.04))
                jogBtn("-Z", SIMD3<Float>(0, -0.04, 0))
                jogBtn("+Z", SIMD3<Float>(0, 0.04, 0))
            }
        }
        .padding(8)
        .background(ForgeTheme.accent.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func jogBtn(_ label: String, _ delta: SIMD3<Float>) -> some View {
        Button(label) {
            ForgeHaptics.light()
            let res = IKSolver.jogArmCartesian(
                isSevenDOF: modelType == .arm7,
                specs: jointSpecs,
                currentValues: mergedJointAngles(),
                lockedIDs: lockedJointIDs,
                deltaMeters: delta
            )
            for j in res.joints where !j.isLocked {
                if let spec = jointSpecs.first(where: { $0.id == j.id }) {
                    applyJointUpdate(spec: spec, newDisplayAngle: Double(j.angleDeg), forceSend: true)
                }
            }
        }
        .font(.caption2.monospaced().weight(.bold))
        .frame(maxWidth: .infinity)
        .buttonStyle(.bordered)
        .controlSize(.mini)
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
        return NavigationStack {
            Form {
                Section("关节标识") {
                    LabeledContent("ID", value: spec.id)
                    LabeledContent("名称", value: spec.label)
                }
                Section("运动学限位与标定参数") {
                    Stepper("最小软限位: \(Int(binding.wrappedValue.minLimit))°", value: binding.minLimit, in: -360...(binding.wrappedValue.maxLimit - 5), step: 5)
                    Stepper("最大软限位: \(Int(binding.wrappedValue.maxLimit))°", value: binding.maxLimit, in: (binding.wrappedValue.minLimit + 5)...360, step: 5)
                    Stepper("零点标定偏置: \(String(format: "%+.1f°", binding.wrappedValue.zeroOffsetDeg))", value: binding.zeroOffsetDeg, in: -45...45, step: 0.5)
                    Stepper("滑块步进精度: \(String(format: "%.1f°", binding.wrappedValue.stepDeg))", value: binding.stepDeg, in: 0.5...10, step: 0.5)
                    Toggle("硬件旋转方向反转 (Invert)", isOn: binding.inverted)
                }
                Section {
                    Button("恢复出厂默认限位", role: .destructive) {
                        tuningMap.removeValue(forKey: spec.id)
                    }
                }
            }
            .navigationTitle("关节参数设定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showJointParamsSheet = false }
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
                jointSpecs: jointSpecs,
                jointAngles: mergedJointAngles(),
                telemetry: coordinator.telemetryValues,
                selectedJointID: selectedJointID,
                lockedJointIDs: lockedJointIDs,
                resetCameraToken: resetCameraToken,
                showFloorGrid: prefs.show3DFloorGrid,
                showAllJointRings: prefs.show3DJointRings,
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
                onIKSolved: { updatedJoints, isFinal in
                    for j in updatedJoints where !j.isLocked {
                        if let spec = jointSpecs.first(where: { $0.id == j.id }) {
                            applyJointUpdate(spec: spec, newDisplayAngle: Double(j.angleDeg), forceSend: isFinal)
                        }
                    }
                },
                onDynamicIKSolved: { solvedMap, isFinal in
                    for (jID, deg) in solvedMap where !lockedJointIDs.contains(jID) {
                        if let spec = jointSpecs.first(where: { $0.id == jID }) {
                            applyJointUpdate(spec: spec, newDisplayAngle: deg, forceSend: isFinal)
                        }
                    }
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
                .font(.caption2.monospaced())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial)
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
                    : L10n.bi("拖动调节 \(sel.uppercased()): \(String(format: "%.1f°", val))", "Drag \(sel.uppercased()): \(String(format: "%.1f°", val))")
            }
            return L10n.bi("点选 3D 关节开始直接拖拽", "Tap a 3D joint to drag")
        case .dragIK:
            return lockedJointIDs.isEmpty
                ? L10n.bi("拖动 3D 画面驱动末端逆运动学 (IK)", "Drag 3D viewport to solve End-Effector IK")
                : L10n.bi("IK 拖拽中 · 已固定 \(lockedJointIDs.count) 个 🔒 关节", "Constrained IK · \(lockedJointIDs.count) 🔒 locked")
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
                                Text("\(spec.id.uppercased()) \(String(format: "%.0f°", deg))")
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

    private func applyJointUpdate(spec: JointAxisSpec, newDisplayAngle: Double, forceSend: Bool) {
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
    let jointSpecs: [JointAxisSpec]
    let jointAngles: [String: Double]
    let telemetry: [String: AnyValue]
    let selectedJointID: String?
    let lockedJointIDs: Set<String>
    let resetCameraToken: Int
    let showFloorGrid: Bool
    let showAllJointRings: Bool
    let onSelectJoint: (String?) -> Void
    let onJointAngleChanged: (String, Double, Bool) -> Void
    let onIKSolved: ([KinematicJoint], Bool) -> Void
    let onDynamicIKSolved: ([String: Double], Bool) -> Void
    let onVehicleDragged: (Double?, Double?, Double?, Double?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.backgroundColor = UIColor(red: 0.055, green: 0.078, blue: 0.125, alpha: 1.0)

        let rig = Robot3DSceneRig(modelType: modelType, customRig: customRig, assets: assets, rigSignature: rigSignature)
        context.coordinator.rig = rig
        context.coordinator.scnView = view
        view.scene = rig.scene
        view.pointOfView = rig.cameraNode

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.isEnabled = (interactionMode != .orbit)
        view.addGestureRecognizer(pan)
        context.coordinator.panRecognizer = pan

        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        let coord = context.coordinator
        coord.parent = self

        if coord.rig?.modelType != modelType || coord.rig?.rigSignature != rigSignature {
            let newRig = Robot3DSceneRig(modelType: modelType, customRig: customRig, assets: assets, rigSignature: rigSignature)
            coord.rig = newRig
            uiView.scene = newRig.scene
            uiView.pointOfView = newRig.cameraNode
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
        coord.rig?.applyTelemetryAndJoints(
            jointAngles: jointAngles,
            telemetry: telemetry,
            selectedJointID: selectedJointID,
            lockedJointIDs: lockedJointIDs,
            showAllJointRings: showAllJointRings,
            showActiveJointRing: selectedJointID != nil
        )
    }

    final class Coordinator: NSObject {
        var parent: SceneKitRepresentable
        var rig: Robot3DSceneRig?
        weak var scnView: SCNView?
        var panRecognizer: UIPanGestureRecognizer?
        var lastResetToken: Int = 0
        private var lastEmitTime: Date = .distantPast
        private var dragStartAngle: Double = 0
        private var dragStartIKTarget: SIMD3<Float> = .zero
        private var dragStartPitch: Double = 0
        private var dragStartRoll: Double = 0
        private var dragStartYaw: Double = 0

        init(parent: SceneKitRepresentable) { self.parent = parent }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = scnView else { return }
            let loc = gesture.location(in: view)
            let hits = view.hitTest(loc, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            for hit in hits {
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
            let isFinal = (gesture.state == .ended || gesture.state == .cancelled)

            if parent.interactionMode == .dragJoint {
                guard let jID = parent.selectedJointID,
                      !parent.lockedJointIDs.contains(jID),
                      let spec = parent.jointSpecs.first(where: { $0.id == jID }) else { return }

                if gesture.state == .began {
                    dragStartAngle = parent.jointAngles[jID] ?? spec.defaultValue ?? 0
                } else if gesture.state == .changed || isFinal {
                    let delta = Double(translation.x - translation.y) * 0.55
                    let clamped = max(spec.min, min(spec.max, (dragStartAngle + delta * 10.0 / 10.0)))
                    // Zero-latency direct SceneKit rotation + immediate numeric & slider sync every frame
                    rig?.setJointAngleImmediate(id: jID, degrees: clamped)
                    parent.onJointAngleChanged(jID, clamped, isFinal)
                }
            } else if parent.interactionMode == .dragIK {
                if parent.customRig != nil, let rig = rig {
                    if gesture.state == .began {
                        dragStartIKTarget = rig.currentDynamicTipWorldPosition() ?? SIMD3<Float>(0, 0.5, 0)
                    } else if gesture.state == .changed || isFinal {
                        let target = SIMD3<Float>(
                            dragStartIKTarget.x + Float(translation.x) * 0.0035,
                            dragStartIKTarget.y - Float(translation.y) * 0.0035,
                            dragStartIKTarget.z
                        )
                        let solved = rig.solveDynamicTreeCCD(
                            targetWorld: target,
                            lockedJointIDs: parent.lockedJointIDs,
                            currentAngles: parent.jointAngles,
                            specs: parent.jointSpecs
                        )
                        parent.onDynamicIKSolved(solved, isFinal)
                    }
                    return
                }
                let isSeven = (parent.modelType == .arm7)
                let basePos = SIMD3<Float>(0, 0.14, 0)
                let chain = IKSolver.defaultArmChain(
                    isSevenDOF: isSeven,
                    specs: parent.jointSpecs,
                    currentValues: parent.jointAngles,
                    lockedIDs: parent.lockedJointIDs
                )
                if gesture.state == .began {
                    dragStartIKTarget = IKSolver.forwardKinematics(joints: chain, basePosition: basePos).endEffectorPosition
                } else if gesture.state == .changed || isFinal {
                    let target = SIMD3<Float>(
                        max(-1.2, min(1.2, dragStartIKTarget.x + Float(translation.x) * 0.004)),
                        max(0.12, min(1.5, dragStartIKTarget.y - Float(translation.y) * 0.004)),
                        dragStartIKTarget.z
                    )
                    let solved = IKSolver.solveCCD(joints: chain, targetWorld: target, basePosition: basePos)
                    for j in solved where !j.isLocked {
                        rig?.setJointAngleImmediate(id: j.id, degrees: Double(j.angleDeg))
                    }
                    parent.onIKSolved(solved, isFinal)
                }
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
    }
}
