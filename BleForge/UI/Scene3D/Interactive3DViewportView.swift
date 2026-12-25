import SceneKit
import SwiftUI

public enum Scene3DInteractionMode: String, CaseIterable, Identifiable {
    case orbit = "视角"
    case dragJoint = "拖关节"
    case dragIK = "末端 IK"

    public var id: String { rawValue }
}

public struct Interactive3DViewportView: View {
    @ObservedObject var coordinator: AppCoordinator
    let modelType: Model3DType
    let jointSpecs: [JointAxisSpec]
    let jointAction: String
    let jointTarget: String

    @State private var interactionMode: Scene3DInteractionMode = .orbit
    @State private var selectedJointID: String?
    @State private var lockedJointIDs: Set<String> = []
    @State private var localJointAngles: [String: Double] = [:]
    @State private var resetCameraToken: Int = 0
    @State private var isExpandedFullscreen: Bool = false

    private var supportsIK: Bool {
        modelType == .arm6 || modelType == .arm7
    }

    private var availableModes: [Scene3DInteractionMode] {
        if jointSpecs.isEmpty {
            return [.orbit]
        }
        return supportsIK ? [.orbit, .dragJoint, .dragIK] : [.orbit, .dragJoint]
    }

    public var body: some View {
        ForgeCard {
            VStack(alignment: .leading, spacing: 10) {
                headerRow
                viewportCanvas(height: 235)
                if !jointSpecs.isEmpty {
                    jointLockBar
                }
            }
        }
        .onAppear { seedInitialAngles() }
        .onChange(of: coordinator.activePackage.manifest.id) { _, _ in
            lockedJointIDs.removeAll()
            selectedJointID = jointSpecs.first?.id
            seedInitialAngles()
        }
        .fullScreenCover(isPresented: $isExpandedFullscreen) {
            NavigationStack {
                VStack(spacing: 12) {
                    headerRow.padding(.horizontal, 16)
                    viewportCanvas(height: nil)
                        .frame(maxHeight: .infinity)
                        .padding(.horizontal, 12)
                    if !jointSpecs.isEmpty {
                        jointLockBar.padding(.horizontal, 16).padding(.bottom, 12)
                    }
                }
                .background(ForgeTheme.surfaceBackground)
                .navigationTitle("3D 数字孪生 · \(modelType.displayName)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("退出全屏") { isExpandedFullscreen = false }
                    }
                }
            }
        }
    }

    private var headerRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Label(modelType.displayName, systemImage: modelType.symbolName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(coordinator.connectionState.isConnected ? "实物同步" : "3D 仿真")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background((coordinator.connectionState.isConnected ? ForgeTheme.success : ForgeTheme.accent).opacity(0.18))
                    .foregroundStyle(coordinator.connectionState.isConnected ? ForgeTheme.success : ForgeTheme.accent)
                    .clipShape(Capsule())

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
                    Button {
                        isExpandedFullscreen = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            if availableModes.count > 1 {
                HStack(spacing: 8) {
                    Picker("交互模式", selection: $interactionMode) {
                        ForEach(availableModes) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
    }

    @ViewBuilder
    private func viewportCanvas(height: CGFloat?) -> some View {
        ZStack(alignment: .bottomLeading) {
            SceneKitRepresentable(
                modelType: modelType,
                interactionMode: interactionMode,
                jointSpecs: jointSpecs,
                jointAngles: mergedJointAngles(),
                telemetry: coordinator.telemetryValues,
                selectedJointID: selectedJointID,
                lockedJointIDs: lockedJointIDs,
                resetCameraToken: resetCameraToken,
                onSelectJoint: { jID in
                    selectedJointID = jID
                    if interactionMode == .orbit {
                        interactionMode = .dragJoint
                    }
                    ForgeHaptics.light()
                },
                onJointAngleChanged: { jID, newDeg in
                    guard !lockedJointIDs.contains(jID) else { return }
                    localJointAngles[jID] = newDeg
                    coordinator.telemetryValues[jID] = .double(newDeg)
                    dispatchJointToHardware(jointID: jID, value: newDeg)
                },
                onIKSolved: { updatedJoints in
                    for j in updatedJoints where !j.isLocked {
                        let deg = Double(j.angleDeg)
                        localJointAngles[j.id] = deg
                        coordinator.telemetryValues[j.id] = .double(deg)
                        dispatchJointToHardware(jointID: j.id, value: deg)
                    }
                }
            )
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(ForgeTheme.accent.opacity(interactionMode == .orbit ? 0.16 : 0.55), lineWidth: interactionMode == .orbit ? 1 : 2)
            )

            // Subtle HUD hint overlay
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
            return jointSpecs.isEmpty ? "单指旋转视角 · 双指缩放" : "单指旋转视角 · 点选 3D 关节可进入拖拽"
        case .dragJoint:
            if let sel = selectedJointID {
                let locked = lockedJointIDs.contains(sel)
                let val = mergedJointAngles()[sel] ?? 0
                return locked ? "🔒 \(sel.uppercased()) 已锁定" : "拖动调节 \(sel.uppercased()): \(String(format: "%.1f°", val))"
            }
            return "点击 3D 关节球或下方胶囊选中关节"
        case .dragIK:
            return lockedJointIDs.isEmpty
                ? "拖动 3D 画面驱动末端逆运动学 (IK)"
                : "IK 拖拽中 · 已固定 \(lockedJointIDs.count) 个 🔒 关节"
        }
    }

    private var jointLockBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("关节选中 & 锁定（🔒 固定后拖动 3D 不被带动）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if !lockedJointIDs.isEmpty {
                    Button("全部解锁") {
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
                                selectedJointID = spec.id
                                if interactionMode == .orbit { interactionMode = .dragJoint }
                                ForgeHaptics.light()
                            } label: {
                                Text("\(spec.id.uppercased()) \(String(format: "%.0f°", deg))")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                            }
                            .buttonStyle(.plain)

                            Button {
                                if isLocked {
                                    lockedJointIDs.remove(spec.id)
                                } else {
                                    lockedJointIDs.insert(spec.id)
                                }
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
                                : (isSelected ? ForgeTheme.success.opacity(0.20) : Color.primary.opacity(0.06))
                        )
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().strokeBorder(
                                isLocked ? ForgeTheme.warning.opacity(0.6) : (isSelected ? ForgeTheme.success.opacity(0.7) : Color.clear),
                                lineWidth: 1
                            )
                        )
                    }
                }
            }
        }
    }

    private func seedInitialAngles() {
        for j in jointSpecs {
            if localJointAngles[j.id] == nil {
                localJointAngles[j.id] = j.defaultValue ?? 0
            }
        }
        if selectedJointID == nil {
            selectedJointID = jointSpecs.first?.id
        }
    }

    private func mergedJointAngles() -> [String: Double] {
        var result = localJointAngles
        for j in jointSpecs {
            let key = j.bindKey ?? j.id
            if let live = coordinator.telemetryValues[key]?.doubleValue {
                result[j.id] = live
            }
        }
        return result
    }

    private func dispatchJointToHardware(jointID: String, value: Double) {
        let syntheticWidget = WidgetSpec(
            id: "scene3d_joint_\(jointID)",
            type: .jointGroup,
            title: "3D Joint",
            action: jointAction,
            target: jointTarget
        )
        coordinator.triggerWidget(
            syntheticWidget,
            value: .object(["joint": .string(jointID), "value": .double(value)])
        )
    }
}

// MARK: - SceneKit UIViewRepresentable with Tap HitTest + Direct Joint Drag + Constrained CCD IK

private struct SceneKitRepresentable: UIViewRepresentable {
    let modelType: Model3DType
    let interactionMode: Scene3DInteractionMode
    let jointSpecs: [JointAxisSpec]
    let jointAngles: [String: Double]
    let telemetry: [String: AnyValue]
    let selectedJointID: String?
    let lockedJointIDs: Set<String>
    let resetCameraToken: Int
    let onSelectJoint: (String) -> Void
    let onJointAngleChanged: (String, Double) -> Void
    let onIKSolved: ([KinematicJoint]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.backgroundColor = UIColor(red: 0.045, green: 0.068, blue: 0.115, alpha: 1.0)

        let rig = Robot3DSceneRig(modelType: modelType)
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

        if coord.rig?.modelType != modelType {
            let newRig = Robot3DSceneRig(modelType: modelType)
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

        coord.rig?.applyTelemetryAndJoints(
            jointAngles: jointAngles,
            telemetry: telemetry,
            selectedJointID: selectedJointID,
            lockedJointIDs: lockedJointIDs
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

        init(parent: SceneKitRepresentable) {
            self.parent = parent
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = scnView else { return }
            let loc = gesture.location(in: view)
            let hits = view.hitTest(loc, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            for hit in hits {
                var node: SCNNode? = hit.node
                while let n = node {
                    if let name = n.name, name.hasPrefix("joint:") {
                        let jID = String(name.dropFirst("joint:".count))
                        parent.onSelectJoint(jID)
                        return
                    }
                    node = n.parent
                }
            }
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view = scnView else { return }
            let translation = gesture.translation(in: view)

            if parent.interactionMode == .dragJoint {
                guard let jID = parent.selectedJointID,
                      !parent.lockedJointIDs.contains(jID),
                      let spec = parent.jointSpecs.first(where: { $0.id == jID }) else { return }

                if gesture.state == .began {
                    dragStartAngle = parent.jointAngles[jID] ?? spec.defaultValue ?? 0
                } else if gesture.state == .changed || gesture.state == .ended {
                    let delta = Double(translation.x - translation.y) * 0.55
                    let clamped = max(spec.min, min(spec.max, (dragStartAngle + delta).rounded()))
                    let now = Date()
                    if gesture.state == .ended || now.timeIntervalSince(lastEmitTime) >= 0.045 {
                        lastEmitTime = now
                        parent.onJointAngleChanged(jID, clamped)
                    }
                }
            } else if parent.interactionMode == .dragIK {
                let isSeven = (parent.modelType == .arm7)
                let basePos = SIMD3<Float>(0, 0.14, 0)
                let chain = IKSolver.defaultArmChain(
                    isSevenDOF: isSeven,
                    specs: parent.jointSpecs,
                    currentValues: parent.jointAngles,
                    lockedIDs: parent.lockedJointIDs
                )

                if gesture.state == .began {
                    let fk = IKSolver.forwardKinematics(joints: chain, basePosition: basePos)
                    dragStartIKTarget = fk.endEffectorPosition
                } else if gesture.state == .changed || gesture.state == .ended {
                    let dx = Float(translation.x) * 0.0045
                    let dy = Float(-translation.y) * 0.0045
                    let target = SIMD3<Float>(
                        max(-1.6, min(1.6, dragStartIKTarget.x + dx)),
                        max(0.15, min(2.2, dragStartIKTarget.y + dy)),
                        dragStartIKTarget.z
                    )
                    let solved = IKSolver.solveCCD(joints: chain, targetWorld: target, basePosition: basePos)
                    let now = Date()
                    if gesture.state == .ended || now.timeIntervalSince(lastEmitTime) >= 0.05 {
                        lastEmitTime = now
                        parent.onIKSolved(solved)
                    }
                }
            }
        }
    }
}
