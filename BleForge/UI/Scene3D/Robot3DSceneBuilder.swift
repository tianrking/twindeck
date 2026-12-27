import SceneKit
import UIKit

/// 100% Official Open-Source STL Digital-Twin Assembly Rig (12/12 real CAD/Gazebo meshes).
/// Features shadow-free 360° studio lighting, double-sided PBR materials, automatic full-model
/// bounding-box camera framing, and zero-latency 60fps joint pose updates.
public final class Robot3DSceneRig {
    public let scene: SCNScene
    public let modelType: Model3DType
    public let rigSignature: String
    public let rootBodyNode: SCNNode
    public let cameraNode: SCNNode
    public var jointNodes: [String: SCNNode] = [:]
    public var jointAxes: [String: SIMD3<Float>] = [:]
    public var jointTypes: [String: DynamicJointKind] = [:]
    public var jointBasePositions: [String: SIMD3<Float>] = [:]
    public var jointBaseOrientations: [String: simd_quatf] = [:]
    public var jointIndicators: [String: SCNNode] = [:]
    public var gripperLeftNode: SCNNode?
    public var gripperRightNode: SCNNode?
    public var vtolPodNodes: [SCNNode] = []
    public var spinningRotorNodes: [SCNNode] = []
    public var rollingWheelNodes: [SCNNode] = []
    public var isDynamicVehicle: Bool = false
    public var dynamicIKChainJointIDs: [String] = []
    public var dynamicIKTipNode: SCNNode?
    public let interactiveGizmo = InteractiveMarkerGizmo()
    public private(set) var linkNodesByID: [String: SCNNode] = [:]
    public private(set) var activeRigSpec: CustomRigSpec?
    public private(set) var loadedMeshCount: Int = 0
    public private(set) var missingMeshNames: [String] = []

    private struct WeakSCNNode {
        weak var node: SCNNode?
    }

    private var defaultCameraPos = SCNVector3(1.2, 0.9, 1.5)
    private var defaultCameraTarget = SCNVector3(0, 0.4, 0)
    private var baseRootPosition = SCNVector3(0, 0, 0)
    private var floorNode: SCNNode?
    private var tfTriadNodes: [SCNNode] = []
    private var tfOverlayVisible: Bool = false
    private var trajectoryTrailNode: SCNNode?
    private var originalGeometryMaterials: [ObjectIdentifier: [SCNMaterial]] = [:]
    private var trackedHighlightNodes: [ObjectIdentifier: WeakSCNNode] = [:]
    private var highlightedNodes: Set<ObjectIdentifier> = []
    private var currentlyCollidingLinks: Set<String> = []
    private var collisionAlertMat: SCNMaterial {
        pbrMat(
            UIColor(red: 0.98, green: 0.16, blue: 0.18, alpha: 0.96),
            metalness: 0.12,
            roughness: 0.25,
            emission: UIColor(red: 0.72, green: 0.05, blue: 0.06, alpha: 1.0)
        )
    }

    public init(
        modelType: Model3DType,
        customRig: CustomRigSpec? = nil,
        assets: [String: Data] = [:],
        rigSignature: String = "",
        initialAngles: [String: Double] = [:]
    ) {
        self.modelType = modelType
        self.rigSignature = rigSignature
        self.activeRigSpec = customRig
        self.scene = SCNScene()
        self.rootBodyNode = SCNNode()
        self.cameraNode = SCNNode()

        setupEnvironment()
        scene.rootNode.addChildNode(rootBodyNode)
        scene.rootNode.addChildNode(interactiveGizmo.rootNode)
        if let customRig {
            buildDynamicRig(customRig, assets: assets)
        } else {
            buildModel(for: modelType)
        }
        for (id, value) in initialAngles { setJointAngleImmediate(id: id, degrees: value) }
        groundAndAutoFrameModel()
    }

    /// Safely stops all running SceneKit actions and releases references before replacing the active rig.
    public func teardown() {
        for r in spinningRotorNodes {
            r.removeAllActions()
        }
        rootBodyNode.enumerateChildNodes { node, _ in
            node.removeAllActions()
        }
        trackedHighlightNodes.removeAll()
        originalGeometryMaterials.removeAll()
        highlightedNodes.removeAll()
        currentlyCollidingLinks.removeAll()
        tfTriadNodes.removeAll()
        trajectoryTrailNode?.removeFromParentNode()
        trajectoryTrailNode = nil
    }

    // MARK: - Double-Sided Industrial PBR Materials (Zero Black Backfaces)

    private func pbrMat(_ color: UIColor, metalness: CGFloat, roughness: CGFloat, emission: UIColor? = nil) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = metalness
        m.roughness.contents = roughness
        m.isDoubleSided = true // Prevents black/missing faces on mirrored or thin CAD STLs
        if let emission { m.emission.contents = emission }
        return m
    }

    private var frankaCeramicWhite: SCNMaterial { pbrMat(UIColor(red: 0.94, green: 0.95, blue: 0.97, alpha: 1), metalness: 0.10, roughness: 0.28) }
    private var frankaCarbonBlack: SCNMaterial { pbrMat(UIColor(red: 0.24, green: 0.27, blue: 0.33, alpha: 1), metalness: 0.35, roughness: 0.40) }
    private var urAnodizedSilver: SCNMaterial { pbrMat(UIColor(red: 0.78, green: 0.82, blue: 0.87, alpha: 1), metalness: 0.65, roughness: 0.30) }
    private var urSignatureBlue: SCNMaterial { pbrMat(UIColor(red: 0.14, green: 0.60, blue: 0.92, alpha: 1), metalness: 0.38, roughness: 0.28) }
    private var unitreeMatteTitanium: SCNMaterial { pbrMat(UIColor(red: 0.74, green: 0.77, blue: 0.82, alpha: 1), metalness: 0.55, roughness: 0.34) }
    private var unitreeGraphite: SCNMaterial { pbrMat(UIColor(red: 0.26, green: 0.29, blue: 0.35, alpha: 1), metalness: 0.42, roughness: 0.42) }
    private var huskyYellow: SCNMaterial { pbrMat(UIColor(red: 0.95, green: 0.72, blue: 0.12, alpha: 1), metalness: 0.25, roughness: 0.35) }
    private var tireRubber: SCNMaterial { pbrMat(UIColor(red: 0.22, green: 0.24, blue: 0.28, alpha: 1), metalness: 0.12, roughness: 0.75) }
    private var px4CarbonFiber: SCNMaterial { pbrMat(UIColor(red: 0.28, green: 0.32, blue: 0.39, alpha: 1), metalness: 0.42, roughness: 0.38) }
    private var px4AeroWhite: SCNMaterial { pbrMat(UIColor(red: 0.91, green: 0.93, blue: 0.96, alpha: 1), metalness: 0.16, roughness: 0.28) }
    private var blueROVBlue: SCNMaterial { pbrMat(UIColor(red: 0.08, green: 0.50, blue: 0.88, alpha: 1), metalness: 0.32, roughness: 0.32) }
    private var nvidiaLime: SCNMaterial { pbrMat(UIColor(red: 0.48, green: 0.76, blue: 0.05, alpha: 1), metalness: 0.25, roughness: 0.30) }

    private var ringIdleMat: SCNMaterial {
        pbrMat(UIColor(red: 0.08, green: 0.68, blue: 0.94, alpha: 0.88), metalness: 0.15, roughness: 0.2, emission: UIColor(red: 0.06, green: 0.38, blue: 0.58, alpha: 1))
    }
    private var ringSelectedMat: SCNMaterial {
        pbrMat(UIColor(red: 0.46, green: 0.88, blue: 0.18, alpha: 1), metalness: 0.10, roughness: 0.2, emission: UIColor(red: 0.24, green: 0.62, blue: 0.08, alpha: 1))
    }
    private var ringLockedMat: SCNMaterial {
        pbrMat(UIColor(red: 0.98, green: 0.64, blue: 0.06, alpha: 1), metalness: 0.10, roughness: 0.2, emission: UIColor(red: 0.58, green: 0.28, blue: 0.0, alpha: 1))
    }

    // MARK: - Bright Shadow-Free 360° Studio Lighting

    private func setupEnvironment() {
        scene.background.contents = UIColor(red: 0.09, green: 0.125, blue: 0.185, alpha: 1.0)
        scene.lightingEnvironment.contents = makeStudioEnvMap()
        scene.lightingEnvironment.intensity = 1.45

        let cam = SCNCamera()
        cam.zNear = 0.01
        cam.zFar = 80
        cam.fieldOfView = 40
        cameraNode.camera = cam
        scene.rootNode.addChildNode(cameraNode)

        // Strong uniform ambient light so no underside or concave mesh turns black
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 780
        ambient.light?.color = UIColor(red: 0.88, green: 0.92, blue: 0.98, alpha: 1)
        scene.rootNode.addChildNode(ambient)

        // 4-way shadow-free directional studio lights (top-front, left-back, right-front, bottom-bounce)
        let lightSpecs: [(SCNVector3, CGFloat, UIColor)] = [
            (SCNVector3(-Float.pi / 3,  Float.pi / 4, 0), 950, UIColor.white),
            (SCNVector3(-Float.pi / 5, -3 * Float.pi / 4, 0), 620, UIColor(red: 0.82, green: 0.90, blue: 1.0, alpha: 1)),
            (SCNVector3(-Float.pi / 6, -Float.pi / 4, 0), 540, UIColor(red: 0.94, green: 0.96, blue: 1.0, alpha: 1)),
            (SCNVector3( Float.pi / 3,  0, 0), 480, UIColor(red: 0.72, green: 0.82, blue: 0.95, alpha: 1)) // Bottom bounce
        ]
        for (euler, intensity, color) in lightSpecs {
            let n = SCNNode()
            n.light = SCNLight()
            n.light?.type = .directional
            n.light?.castsShadow = false
            n.light?.intensity = intensity
            n.light?.color = color
            n.eulerAngles = euler
            scene.rootNode.addChildNode(n)
        }

        let floor = buildGridFloor()
        scene.rootNode.addChildNode(floor)
        self.floorNode = floor
    }

    private func makeStudioEnvMap() -> UIImage {
        let w = 256, h = 128
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h))
        return renderer.image { ctx in
            let colors = [
                UIColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 1).cgColor,
                UIColor(red: 0.52, green: 0.62, blue: 0.75, alpha: 1).cgColor,
                UIColor(red: 0.34, green: 0.42, blue: 0.54, alpha: 1).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.5, 1.0]) {
                ctx.cgContext.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: h), options: [])
            }
            UIColor.white.withAlphaComponent(0.92).setFill()
            ctx.fill(CGRect(x: 24, y: 12, width: 208, height: 22))
        }
    }

    /// Computes exact bounding box of the entire assembled model, sits it neatly on y=0,
    /// and frames the camera so 100% of the robot/vehicle is always cleanly visible without clipping.
    private func groundAndAutoFrameModel() {
        let (minLocal, maxLocal) = rootBodyNode.boundingBox
        let minV = SIMD3<Float>(minLocal.x, minLocal.y, minLocal.z)
        let maxV = SIMD3<Float>(maxLocal.x, maxLocal.y, maxLocal.z)
        let span = maxV - minV

        let isFiniteBox = minV.x.isFinite && minV.y.isFinite && minV.z.isFinite
            && maxV.x.isFinite && maxV.y.isFinite && maxV.z.isFinite
            && span.x.isFinite && span.y.isFinite && span.z.isFinite

        if isFiniteBox && simd_length(span) > 0.01 && simd_length(span) < 200.0 {
            // Sit ground robots/arms/hands neatly on y = 0; hover aerial/marine vehicles slightly above floor
            let hoverOffset: Float
            switch modelType {
            case .multicopter, .fixedWing, .vtol, .helicopter, .uuv:
                hoverOffset = 0.25
            default:
                hoverOffset = 0.0
            }
            let cx = (minV.x + maxV.x) * 0.5
            let cz = (minV.z + maxV.z) * 0.5
            baseRootPosition = SCNVector3(-cx, -minV.y + hoverOffset, -cz)
            if activeRigSpec == nil && (modelType == .arm6 || modelType == .arm7) {
                baseRootPosition = SCNVector3Zero
            }
            rootBodyNode.position = baseRootPosition

            let radius = max(0.18, min(18.0, simd_length(span) * 0.52))
            let fovRad: Float = 40.0 * .pi / 180.0
            let padding: Float = modelType == .arm6 || modelType == .arm7 ? 1.03 : 1.18
            let dist = max(0.35, min(35.0, (radius / sin(fovRad * 0.5)) * padding))

            // Choose an iconic 3/4 view angle suited for each morphology
            let dir: SIMD3<Float>
            switch modelType {
            case .arm6:
                dir = simd_normalize(SIMD3<Float>(0.38, 0.36, 0.86))
            case .hand:
                dir = simd_normalize(SIMD3<Float>(0.35, 0.22, 0.92))
            case .humanoid:
                dir = simd_normalize(SIMD3<Float>(0.55, 0.22, 0.80))
            case .quadruped:
                dir = simd_normalize(SIMD3<Float>(0.68, 0.36, 0.64))
            default:
                dir = simd_normalize(SIMD3<Float>(0.62, 0.42, 0.66))
            }

            let target = SIMD3<Float>(cx + baseRootPosition.x, (minV.y + maxV.y) / 2 + baseRootPosition.y, cz + baseRootPosition.z)
            let camPos = target + dir * dist
            defaultCameraTarget = SCNVector3(target.x, target.y, target.z)
            defaultCameraPos = SCNVector3(camPos.x, camPos.y, camPos.z)

            // Scale floor proportionally to robot size
            let floorScale = max(1.0, min(12.0, radius * 3.8))
            floorNode?.scale = SCNVector3(floorScale, floorScale, floorScale)
        }
        resetCamera()
    }

    public func resetCamera() {
        cameraNode.position = defaultCameraPos
        cameraNode.look(at: defaultCameraTarget)
    }

    public func setFloorGridVisible(_ visible: Bool) {
        floorNode?.isHidden = !visible
    }

    private func buildGridFloor() -> SCNNode {
        let plane = SCNPlane(width: 2.2, height: 2.2)
        let mat = SCNMaterial()
        mat.diffuse.contents = makeGridImage()
        mat.isDoubleSided = true
        mat.transparency = 0.65
        plane.materials = [mat]
        let n = SCNNode(geometry: plane)
        n.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        n.position = SCNVector3(0, -0.002, 0)
        return n
    }

    private func makeGridImage() -> UIImage {
        let size: CGFloat = 512
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { ctx in
            UIColor(red: 0.08, green: 0.115, blue: 0.175, alpha: 0.92).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            UIColor(red: 0.35, green: 0.76, blue: 0.98, alpha: 0.22).setStroke()
            let path = UIBezierPath()
            path.lineWidth = 1.2
            var p: CGFloat = 0
            while p <= size {
                path.move(to: CGPoint(x: p, y: 0)); path.addLine(to: CGPoint(x: p, y: size))
                path.move(to: CGPoint(x: 0, y: p)); path.addLine(to: CGPoint(x: size, y: p))
                p += 32
            }
            path.stroke()
            UIColor(red: 0.12, green: 0.80, blue: 0.58, alpha: 0.45).setStroke()
            let axis = UIBezierPath()
            axis.lineWidth = 2.0
            axis.move(to: CGPoint(x: size / 2, y: 0)); axis.addLine(to: CGPoint(x: size / 2, y: size))
            axis.move(to: CGPoint(x: 0, y: size / 2)); axis.addLine(to: CGPoint(x: size, y: size / 2))
            axis.stroke()
        }
    }

    private func tagSubtree(_ node: SCNNode, jointID: String) {
        node.name = "joint:\(jointID)"
        for child in node.childNodes { tagSubtree(child, jointID: jointID) }
    }

    private func registerJoint(
        id: String,
        node: SCNNode,
        axis: SIMD3<Float>,
        baseOrientation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)),
        ringRadius: CGFloat = 0.048
    ) {
        node.name = "joint:\(id)"
        jointNodes[id] = node
        jointAxes[id] = simd_normalize(axis)
        jointBaseOrientations[id] = baseOrientation

        let torus = SCNTorus(ringRadius: ringRadius, pipeRadius: max(0.0035, ringRadius * 0.10))
        torus.materials = [ringIdleMat]
        let ringNode = SCNNode(geometry: torus)
        ringNode.name = "joint:\(id)"
        ringNode.isHidden = true // Clean robot body by default; shown on demand when editing or axis-overlay is enabled
        if abs(axis.z) > 0.9 {
            ringNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        } else if abs(axis.x) > 0.9 {
            ringNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        }
        node.addChildNode(ringNode)
        jointIndicators[id] = ringNode
    }

    private func attachSTL(
        _ name: String,
        to parent: SCNNode,
        material: SCNMaterial,
        jointTag: String? = nil,
        normalizeToExtent: Float? = nil
    ) -> SCNNode? {
        guard let meshNode = STLMeshLoader.shared.loadBundled(name: name, normalizeToExtent: normalizeToExtent, material: material) else {
            if !missingMeshNames.contains(name) { missingMeshNames.append(name) }
            return nil
        }
        loadedMeshCount += 1
        if let jointTag { tagSubtree(meshNode, jointID: jointTag) }
        parent.addChildNode(meshNode)
        return meshNode
    }

    // MARK: - Model Dispatch (12/12 100% Real Official STL Models)

    private func buildModel(for type: Model3DType) {
        switch type {
        case .arm7: buildOfficialFrankaPanda()
        case .arm6: buildOfficialUR10e()
        case .humanoid: buildOfficialUnitreeG1()
        case .quadruped: buildOfficialUnitreeGo2()
        case .hand: buildOfficialAllegroHand()
        case .rover: buildOfficialHuskyRover()
        case .multicopter: buildOfficialPX4Iris()
        case .fixedWing: buildOfficialPX4Plane()
        case .vtol: buildOfficialPX4VTOL()
        case .helicopter: buildOfficialPX4TyphoonHeli()
        case .usv: buildOfficialPX4Boat()
        case .uuv: buildOfficialPX4BlueROV2()
        case .custom: buildOfficialHuskyRover()
        }
    }

    // MARK: - Universal Dynamic URDF / CustomRig Assembly Engine

    private func buildDynamicRig(_ spec: CustomRigSpec, assets: [String: Data]) {
        self.isDynamicVehicle = spec.vehicleControl ?? false

        let rootContainer = SCNNode()
        let isZUp = (spec.upAxis ?? "z").lowercased() != "y"
        if isZUp {
            rootContainer.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        }
        rootBodyNode.addChildNode(rootContainer)

        var linkNodes: [String: SCNNode] = [:]
        var childJointTagByLink: [String: String] = [:]
        for j in spec.joints where j.isMovable && j.role != .rotor && j.role != .wheel {
            childJointTagByLink[j.child] = j.id
        }

        // Lookup table for embedded STL/OBJ assets (supports exact name, basename, stem fallback for .dae -> .stl/.obj)
        var assetByLowerBasename: [String: (key: String, data: Data)] = [:]
        for (k, v) in assets {
            let url = URL(fileURLWithPath: k)
            let base = url.lastPathComponent.lowercased()
            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
            assetByLowerBasename[k.lowercased()] = (k, v)
            assetByLowerBasename[base] = (k, v)
            if assetByLowerBasename["stem::" + stem] == nil {
                assetByLowerBasename["stem::" + stem] = (k, v)
            }
        }

        for link in spec.links {
            let lNode = SCNNode()
            lNode.name = "link:\(link.id)"
            let jointTag = childJointTagByLink[link.id]

            for vis in link.visuals {
                let mat = dynamicMaterial(for: vis)
                let vNode = makeVisualNode(vis, material: mat, assets: assetByLowerBasename)
                if let origin = vis.origin {
                    vNode.simdPosition = origin.simdPosition
                    vNode.simdOrientation = origin.simdOrientation
                }
                if let jointTag {
                    tagSubtree(vNode, jointID: jointTag)
                }
                lNode.addChildNode(vNode)

                switch vis.role {
                case .rotor: spinningRotorNodes.append(vNode)
                case .wheel: rollingWheelNodes.append(vNode)
                case .tiltPod: vtolPodNodes.append(vNode)
                case .gripperLeft: gripperLeftNode = vNode
                case .gripperRight: gripperRightNode = vNode
                default: break
                }
            }
            linkNodes[link.id] = lNode
        }

        var attachedChildren = Set<String>()
        if let rootID = spec.rootLinkID(), let rootLinkNode = linkNodes[rootID] {
            rootContainer.addChildNode(rootLinkNode)
            attachedChildren.insert(rootID)
        } else if let first = spec.links.first, let node = linkNodes[first.id] {
            rootContainer.addChildNode(node)
            attachedChildren.insert(first.id)
        }

        for j in spec.joints {
            guard j.parent != j.child,
                  !attachedChildren.contains(j.child),
                  let parentNode = linkNodes[j.parent],
                  let childNode = linkNodes[j.child] else {
                continue
            }
            // Prevent SceneKit hierarchy cycle exception on malformed URDFs
            var ancestor: SCNNode? = parentNode
            var createsCycle = false
            while let a = ancestor {
                if a === childNode { createsCycle = true; break }
                ancestor = a.parent
            }
            if createsCycle { continue }

            attachedChildren.insert(j.child)
            let jNode = SCNNode()
            jNode.name = "joint:\(j.id)"
            let origin = j.origin ?? DynamicPose3D()
            jNode.simdPosition = origin.simdPosition
            jNode.simdOrientation = origin.simdOrientation
            parentNode.addChildNode(jNode)
            jNode.addChildNode(childNode)

            switch j.role {
            case .rotor:
                spinningRotorNodes.append(jNode)
            case .wheel:
                rollingWheelNodes.append(jNode)
            case .tiltPod:
                vtolPodNodes.append(jNode)
            default:
                if j.isMovable {
                    registerDynamicJoint(
                        id: j.id,
                        node: jNode,
                        kind: j.type,
                        axis: j.simdAxis,
                        ringRadius: 0.032
                    )
                }
            }
        }

        let ikInfo = spec.primaryIKChain()
        self.dynamicIKChainJointIDs = ikInfo.jointIDs
        self.linkNodesByID = linkNodes
        if let tipID = ikInfo.tipLinkID {
            self.dynamicIKTipNode = linkNodes[tipID]
        }

        if !spinningRotorNodes.isEmpty {
            startRotorSpinAnimation()
        }
    }

    private func registerDynamicJoint(
        id: String,
        node: SCNNode,
        kind: DynamicJointKind,
        axis: SIMD3<Float>,
        ringRadius: CGFloat
    ) {
        jointNodes[id] = node
        jointAxes[id] = simd_normalize(axis)
        jointTypes[id] = kind
        jointBasePositions[id] = node.simdPosition
        jointBaseOrientations[id] = node.simdOrientation

        let indicator: SCNNode
        if kind == .prismatic {
            let box = SCNBox(width: ringRadius * 1.4, height: ringRadius * 0.7, length: ringRadius * 0.7, chamferRadius: 0.004)
            box.materials = [ringIdleMat]
            indicator = SCNNode(geometry: box)
        } else {
            let torus = SCNTorus(ringRadius: ringRadius, pipeRadius: max(0.0045, ringRadius * 0.16))
            torus.materials = [ringIdleMat]
            indicator = SCNNode(geometry: torus)
            if abs(axis.z) > 0.7 {
                indicator.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            } else if abs(axis.x) > 0.7 {
                indicator.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
            }
        }
        indicator.name = "joint:\(id)"
        indicator.isHidden = true
        node.addChildNode(indicator)
        jointIndicators[id] = indicator
    }

    private func makeVisualNode(
        _ vis: DynamicVisualSpec,
        material: SCNMaterial,
        assets: [String: (key: String, data: Data)]
    ) -> SCNNode {
        switch vis.type {
        case .mesh:
            let rawName = vis.mesh ?? ""
            let meshURL = URL(fileURLWithPath: rawName)
            let cleanBase = meshURL.lastPathComponent.lowercased()
            let cleanStem = meshURL.deletingPathExtension().lastPathComponent.lowercased()
            let node: SCNNode
            if let hit = assets[rawName.lowercased()] ?? assets[cleanBase] ?? assets["stem::" + cleanStem],
               let loaded = STLMeshLoader.shared.load(data: hit.data, cacheKey: hit.key, material: material) {
                loadedMeshCount += 1
                node = loaded
            } else if let bundled = STLMeshLoader.shared.loadBundled(name: cleanBase, material: material)
                ?? STLMeshLoader.shared.loadBundled(name: cleanStem, material: material) {
                loadedMeshCount += 1
                node = bundled
            } else {
                let displayName = meshURL.lastPathComponent.isEmpty ? rawName : meshURL.lastPathComponent
                if !displayName.isEmpty && !missingMeshNames.contains(displayName) {
                    missingMeshNames.append(displayName)
                }
                let warnMat = pbrMat(UIColor(red: 0.95, green: 0.52, blue: 0.14, alpha: 0.55), metalness: 0.05, roughness: 0.5)
                let fallback = SCNBox(width: 0.06, height: 0.06, length: 0.06, chamferRadius: 0.008)
                fallback.materials = [warnMat]
                node = SCNNode(geometry: fallback)
            }
            if let s = vis.scale, s.count >= 3 {
                let sx = Float(s[0]).isFinite ? Float(s[0]) : 1.0
                let sy = Float(s[1]).isFinite ? Float(s[1]) : 1.0
                let sz = Float(s[2]).isFinite ? Float(s[2]) : 1.0
                node.scale = SCNVector3(sx, sy, sz)
            }
            return node

        case .box:
            let s = vis.size ?? [0.1, 0.1, 0.1]
            let w = CGFloat(s.count > 0 ? max(0.005, s[0]) : 0.1)
            let h = CGFloat(s.count > 1 ? max(0.005, s[1]) : 0.1)
            let l = CGFloat(s.count > 2 ? max(0.005, s[2]) : 0.1)
            let box = SCNBox(width: w, height: h, length: l, chamferRadius: min(w, h, l) * 0.08)
            box.materials = [material]
            return SCNNode(geometry: box)

        case .cylinder:
            let r = CGFloat(max(0.004, vis.radius ?? 0.03))
            let len = CGFloat(max(0.01, vis.length ?? 0.18))
            let cyl = SCNCylinder(radius: r, height: len)
            cyl.materials = [material]
            // URDF cylinders are aligned along Z; SceneKit SCNCylinder is aligned along Y
            let holder = SCNNode()
            let child = SCNNode(geometry: cyl)
            child.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            holder.addChildNode(child)
            return holder

        case .sphere:
            let r = CGFloat(max(0.005, vis.radius ?? 0.04))
            let sph = SCNSphere(radius: r)
            sph.materials = [material]
            return SCNNode(geometry: sph)
        }
    }

    private func dynamicMaterial(for vis: DynamicVisualSpec) -> SCNMaterial {
        let color = Self.uiColor(fromHex: vis.colorHex) ?? UIColor(red: 0.72, green: 0.78, blue: 0.86, alpha: 1)
        let metal = CGFloat(vis.metalness ?? 0.35)
        let rough = CGFloat(vis.roughness ?? 0.35)
        return pbrMat(color, metalness: metal, roughness: rough)
    }

    private static func uiColor(fromHex hex: String?) -> UIColor? {
        guard var s = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let val = UInt64(s, radix: 16) else { return nil }
        return UIColor(
            red: CGFloat((val >> 16) & 0xFF) / 255.0,
            green: CGFloat((val >> 8) & 0xFF) / 255.0,
            blue: CGFloat(val & 0xFF) / 255.0,
            alpha: 1.0
        )
    }

    // MARK: - 1. Official Franka Emika Panda (10 Visual STLs)

    private func buildOfficialFrankaPanda() {
        let zUpRoot = SCNNode()
        zUpRoot.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(zUpRoot)

        _ = attachSTL("panda_link0", to: zUpRoot, material: frankaCeramicWhite)

        let specs: [(id: String, stl: String, pos: SCNVector3, rpyX: Float, mat: SCNMaterial, ringR: CGFloat)] = [
            ("j1", "panda_link1", SCNVector3(0, 0, 0.333), 0, frankaCeramicWhite, 0.066),
            ("j2", "panda_link2", SCNVector3(0, 0, 0), -Float.pi / 2, frankaCeramicWhite, 0.066),
            ("j3", "panda_link3", SCNVector3(0, -0.316, 0), Float.pi / 2, frankaCeramicWhite, 0.060),
            ("j4", "panda_link4", SCNVector3(0.0825, 0, 0), Float.pi / 2, frankaCarbonBlack, 0.060),
            ("j5", "panda_link5", SCNVector3(-0.0825, 0.384, 0), -Float.pi / 2, frankaCeramicWhite, 0.054),
            ("j6", "panda_link6", SCNVector3(0, 0, 0), Float.pi / 2, frankaCarbonBlack, 0.050),
            ("j7", "panda_link7", SCNVector3(0.088, 0, 0), Float.pi / 2, frankaCeramicWhite, 0.046)
        ]

        var parent = zUpRoot
        for s in specs {
            let mount = SCNNode()
            mount.position = s.pos
            mount.eulerAngles = SCNVector3(s.rpyX, 0, 0)
            parent.addChildNode(mount)

            let jNode = SCNNode()
            mount.addChildNode(jNode)
            registerJoint(id: s.id, node: jNode, axis: SIMD3<Float>(0, 0, 1), ringRadius: s.ringR)
            _ = attachSTL(s.stl, to: jNode, material: s.mat, jointTag: s.id)
            parent = jNode
        }

        let handMount = SCNNode()
        handMount.position = SCNVector3(0, 0, 0.107)
        handMount.eulerAngles = SCNVector3(0, 0, -Float.pi / 4)
        parent.addChildNode(handMount)
        dynamicIKTipNode = handMount
        _ = attachSTL("panda_hand", to: handMount, material: frankaCarbonBlack)

        let fL = SCNNode()
        fL.position = SCNVector3(0, 0.035, 0.0584)
        handMount.addChildNode(fL)
        _ = attachSTL("panda_finger", to: fL, material: frankaCeramicWhite)
        gripperLeftNode = fL

        let fR = SCNNode()
        fR.position = SCNVector3(0, -0.035, 0.0584)
        fR.eulerAngles = SCNVector3(0, 0, Float.pi)
        handMount.addChildNode(fR)
        _ = attachSTL("panda_finger", to: fR, material: frankaCeramicWhite)
        gripperRightNode = fR
    }

    // MARK: - 2. Official Universal Robots UR10e (7 STLs)

    private func buildOfficialUR10e() {
        let zUpRoot = SCNNode()
        zUpRoot.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(zUpRoot)

        _ = attachSTL("ur10_base", to: zUpRoot, material: urAnodizedSilver)

        let j1 = SCNNode(); j1.position = SCNVector3(0, 0, 0.1807); zUpRoot.addChildNode(j1)
        registerJoint(id: "j1", node: j1, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.088)
        _ = attachSTL("ur10_shoulder", to: j1, material: urSignatureBlue, jointTag: "j1")

        let j2 = SCNNode(); j2.position = SCNVector3(0, 0.176, 0); j1.addChildNode(j2)
        registerJoint(id: "j2", node: j2, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.082)
        _ = attachSTL("ur10_upperarm", to: j2, material: urAnodizedSilver, jointTag: "j2")

        let j3 = SCNNode(); j3.position = SCNVector3(0, -0.137, 0.6127); j2.addChildNode(j3)
        registerJoint(id: "j3", node: j3, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.072)
        _ = attachSTL("ur10_forearm", to: j3, material: urAnodizedSilver, jointTag: "j3")

        let j4 = SCNNode(); j4.position = SCNVector3(0, 0, 0.57155); j3.addChildNode(j4)
        registerJoint(id: "j4", node: j4, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.060)
        _ = attachSTL("ur10_wrist1", to: j4, material: urSignatureBlue, jointTag: "j4")

        let j5 = SCNNode(); j5.position = SCNVector3(0, 0.13515, 0); j4.addChildNode(j5)
        registerJoint(id: "j5", node: j5, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.056)
        _ = attachSTL("ur10_wrist2", to: j5, material: urAnodizedSilver, jointTag: "j5")

        let j6 = SCNNode(); j6.position = SCNVector3(0, 0, 0.11985); j5.addChildNode(j6)
        registerJoint(id: "j6", node: j6, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.048)
        _ = attachSTL("ur10_wrist3", to: j6, material: urSignatureBlue, jointTag: "j6")
        let flange = SCNNode()
        flange.position = SCNVector3(0, 0.11655, 0)
        flange.eulerAngles.x = -.pi / 2
        j6.addChildNode(flange)
        dynamicIKTipNode = flange
    }

    // MARK: - 3. Official Unitree G1 Full-Body Humanoid (21 Real STLs, Zero Cylinders!)

    private func buildOfficialUnitreeG1() {
        let zUpRoot = SCNNode()
        zUpRoot.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(zUpRoot)

        _ = attachSTL("g1_pelvis", to: zUpRoot, material: unitreeGraphite)

        let waistYaw = SCNNode(); waistYaw.position = SCNVector3(0, 0, 0.04); zUpRoot.addChildNode(waistYaw)
        registerJoint(id: "waist_yaw", node: waistYaw, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.064)

        let waistPitch = SCNNode(); waistPitch.position = SCNVector3(0, 0, 0.03); waistYaw.addChildNode(waistPitch)
        registerJoint(id: "waist_pitch", node: waistPitch, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.058)

        _ = attachSTL("g1_torso", to: waistPitch, material: unitreeMatteTitanium, jointTag: "waist_pitch")
        _ = attachSTL("g1_head", to: waistPitch, material: unitreeGraphite)

        // Arms: shoulder_roll -> shoulder_yaw (real upper arm STL) -> elbow (real forearm STL) -> rubber_hand (real hand STL)
        for (p, ySign) in [("l", 1.0 as Float), ("r", -1.0 as Float)] {
            let shPitch = SCNNode(); shPitch.position = SCNVector3(0.0, ySign * 0.145, 0.255); waistPitch.addChildNode(shPitch)
            registerJoint(id: "\(p)_sh_pitch", node: shPitch, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.046)

            let shRoll = SCNNode(); shPitch.addChildNode(shRoll)
            registerJoint(id: "\(p)_sh_roll", node: shRoll, axis: SIMD3<Float>(1, 0, 0), ringRadius: 0.040)
            _ = attachSTL("g1_\(p)_shoulder", to: shRoll, material: unitreeMatteTitanium, jointTag: "\(p)_sh_pitch")

            let upperArm = SCNNode(); upperArm.position = SCNVector3(0, 0, -0.095); shRoll.addChildNode(upperArm)
            _ = attachSTL("g1_\(p)_sh_yaw", to: upperArm, material: unitreeGraphite, jointTag: "\(p)_sh_roll")

            let elbow = SCNNode(); elbow.position = SCNVector3(0, 0, -0.205); shRoll.addChildNode(elbow)
            registerJoint(id: "\(p)_elbow", node: elbow, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.038)
            _ = attachSTL("g1_\(p)_elbow", to: elbow, material: unitreeMatteTitanium, jointTag: "\(p)_elbow")

            let hand = SCNNode(); hand.position = SCNVector3(0.105, 0, -0.01); elbow.addChildNode(hand)
            _ = attachSTL("g1_\(p)_hand", to: hand, material: unitreeGraphite, jointTag: "\(p)_elbow")
        }

        // Legs: hip_pitch -> hip_roll (real upper thigh STL) -> hip_yaw (real lower thigh STL) -> knee (real shin STL) -> ankle (real foot STL)
        for (p, ySign) in [("l", 1.0 as Float), ("r", -1.0 as Float)] {
            let hipPitch = SCNNode(); hipPitch.position = SCNVector3(0, ySign * 0.078, -0.064); zUpRoot.addChildNode(hipPitch)
            registerJoint(id: "\(p)_hip_pitch", node: hipPitch, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.050)
            _ = attachSTL("g1_\(p)_hip", to: hipPitch, material: unitreeGraphite, jointTag: "\(p)_hip_pitch")

            let hipRoll = SCNNode(); hipRoll.position = SCNVector3(0, ySign * 0.052, -0.030); hipPitch.addChildNode(hipRoll)
            registerJoint(id: "\(p)_hip_roll", node: hipRoll, axis: SIMD3<Float>(1, 0, 0), ringRadius: 0.044)
            _ = attachSTL("g1_\(p)_hip_roll", to: hipRoll, material: unitreeMatteTitanium, jointTag: "\(p)_hip_roll")

            let thighLower = SCNNode(); thighLower.position = SCNVector3(0.02, 0, -0.11); hipRoll.addChildNode(thighLower)
            _ = attachSTL("g1_\(p)_hip_yaw", to: thighLower, material: unitreeGraphite, jointTag: "\(p)_hip_roll")

            let knee = SCNNode(); knee.position = SCNVector3(0, 0, -0.305); hipRoll.addChildNode(knee)
            registerJoint(id: "\(p)_knee", node: knee, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.044)
            _ = attachSTL("g1_\(p)_knee", to: knee, material: unitreeMatteTitanium, jointTag: "\(p)_knee")

            let ankle = SCNNode(); ankle.position = SCNVector3(0, 0, -0.300); knee.addChildNode(ankle)
            registerJoint(id: "\(p)_ankle_pitch", node: ankle, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.036)
            _ = attachSTL("g1_\(p)_foot", to: ankle, material: unitreeGraphite, jointTag: "\(p)_ankle_pitch")
        }
    }

    // MARK: - 4. Official Unitree Go2 12-DOF Quadruped (7 Complete Official STLs incl. Foot)

    private func buildOfficialUnitreeGo2() {
        let bodyNode = SCNNode()
        rootBodyNode.addChildNode(bodyNode)

        _ = attachSTL("go2_base", to: bodyNode, material: unitreeMatteTitanium)

        let legs: [(prefix: String, x: Float, z: Float, isRight: Bool)] = [
            ("lf",  0.193, -0.047, false),
            ("rf",  0.193,  0.047, true),
            ("lh", -0.193, -0.047, false),
            ("rh", -0.193,  0.047, true)
        ]

        for leg in legs {
            let haa = SCNNode(); haa.position = SCNVector3(leg.x, 0, leg.z); bodyNode.addChildNode(haa)
            registerJoint(id: "\(leg.prefix)_haa", node: haa, axis: SIMD3<Float>(1, 0, 0), ringRadius: 0.040)
            _ = attachSTL("go2_hip", to: haa, material: unitreeGraphite, jointTag: "\(leg.prefix)_haa")

            let hfe = SCNNode(); hfe.position = SCNVector3(0, 0, leg.isRight ? 0.080 : -0.080); haa.addChildNode(hfe)
            registerJoint(id: "\(leg.prefix)_hfe", node: hfe, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.036)
            _ = attachSTL(leg.isRight ? "go2_thigh_mirror" : "go2_thigh", to: hfe, material: unitreeMatteTitanium, jointTag: "\(leg.prefix)_hfe")

            let kfe = SCNNode(); kfe.position = SCNVector3(0, -0.213, 0); hfe.addChildNode(kfe)
            registerJoint(id: "\(leg.prefix)_kfe", node: kfe, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.030)
            _ = attachSTL(leg.isRight ? "go2_calf_mirror" : "go2_calf", to: kfe, material: unitreeGraphite, jointTag: "\(leg.prefix)_kfe")

            let foot = SCNNode(); foot.position = SCNVector3(0, -0.213, 0); kfe.addChildNode(foot)
            _ = attachSTL("go2_foot", to: foot, material: tireRubber, jointTag: "\(leg.prefix)_kfe")
        }
    }

    // MARK: - 5. Official Allegro Hand (10 Real SimLab / NVIDIA Isaac STLs!)

    private func buildOfficialAllegroHand() {
        let zUpRoot = SCNNode()
        zUpRoot.eulerAngles = SCNVector3(-Float.pi / 2, Float.pi / 2, 0)
        rootBodyNode.addChildNode(zUpRoot)

        // Official Palm
        _ = attachSTL("allegro_palm", to: zUpRoot, material: unitreeGraphite)

        // Thumb (j1 abduction + j2 flexion using official thumb0..3 + tip STLs)
        let t0 = SCNNode()
        t0.position = SCNVector3(-0.0182, 0.0193, -0.0459)
        t0.eulerAngles = SCNVector3(0.087, 0.785, 0.96)
        zUpRoot.addChildNode(t0)
        registerJoint(id: "j1", node: t0, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.018)
        _ = attachSTL("allegro_thumb0", to: t0, material: urAnodizedSilver, jointTag: "j1")

        let t1 = SCNNode(); t1.position = SCNVector3(-0.027, 0.005, 0.0399); t0.addChildNode(t1)
        _ = attachSTL("allegro_thumb1", to: t1, material: unitreeGraphite, jointTag: "j1")

        let t2 = SCNNode(); t2.position = SCNVector3(0, 0, 0.0177); t1.addChildNode(t2)
        registerJoint(id: "j2", node: t2, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.016)
        _ = attachSTL("allegro_thumb2", to: t2, material: urAnodizedSilver, jointTag: "j2")

        let t3 = SCNNode(); t3.position = SCNVector3(0, 0, 0.0514); t2.addChildNode(t3)
        _ = attachSTL("allegro_thumb3", to: t3, material: unitreeGraphite, jointTag: "j2")

        let tTip = SCNNode(); tTip.position = SCNVector3(0, 0, 0.038); t3.addChildNode(tTip)
        _ = attachSTL("allegro_tip", to: tTip, material: frankaCeramicWhite, jointTag: "j2")

        // 3 Fingers + Little (Allegro 4-finger authentic geometry + optional 5th mapped cleanly)
        let fingerSpecs: [(id: String, y: Float, z: Float, rx: Float)] = [
            ("j3",  0.0435, -0.0015, -0.087), // Index
            ("j4",  0.0000,  0.0007,  0.000), // Middle
            ("j5", -0.0435, -0.0015,  0.087), // Ring
            ("j6", -0.0680, -0.0120,  0.160)  // Little
        ]

        for f in fingerSpecs {
            let base = SCNNode()
            base.position = SCNVector3(0, f.y, f.z)
            base.eulerAngles = SCNVector3(f.rx, 0, 0)
            zUpRoot.addChildNode(base)
            _ = attachSTL("allegro_link0", to: base, material: unitreeGraphite, jointTag: f.id)

            let mcp = SCNNode(); mcp.position = SCNVector3(0, 0, 0.0164); base.addChildNode(mcp)
            registerJoint(id: f.id, node: mcp, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.015)
            _ = attachSTL("allegro_link1", to: mcp, material: urAnodizedSilver, jointTag: f.id)

            let pip = SCNNode(); pip.position = SCNVector3(0, 0, 0.0540); pip.eulerAngles = SCNVector3(0, 0.25, 0); mcp.addChildNode(pip)
            _ = attachSTL("allegro_link2", to: pip, material: unitreeGraphite, jointTag: f.id)

            let dip = SCNNode(); dip.position = SCNVector3(0, 0, 0.0384); dip.eulerAngles = SCNVector3(0, 0.22, 0); pip.addChildNode(dip)
            _ = attachSTL("allegro_link3", to: dip, material: urAnodizedSilver, jointTag: f.id)

            let tip = SCNNode(); tip.position = SCNVector3(0, 0, 0.020); dip.addChildNode(tip)
            _ = attachSTL("allegro_tip", to: tip, material: frankaCeramicWhite, jointTag: f.id)
        }
    }

    // MARK: - 6. Official Clearpath Husky Rover / AMR (Real Husky STLs)

    private func buildOfficialHuskyRover() {
        let zUpRoot = SCNNode()
        zUpRoot.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(zUpRoot)

        _ = attachSTL("husky_base", to: zUpRoot, material: unitreeGraphite)
        _ = attachSTL("husky_top", to: zUpRoot, material: huskyYellow)

        let wheelOffsets: [(Float, Float)] = [(0.256, 0.285), (0.256, -0.285), (-0.256, 0.285), (-0.256, -0.285)]
        for (wx, wy) in wheelOffsets {
            let w = SCNNode()
            w.position = SCNVector3(wx, wy, 0.032)
            _ = attachSTL("husky_wheel", to: w, material: tireRubber)
            zUpRoot.addChildNode(w)
            rollingWheelNodes.append(w)
        }
    }

    // MARK: - 7. Official PX4 Classic Vehicles (All Real PX4 Gazebo STLs)

    private func buildOfficialPX4Iris() {
        let holder = SCNNode()
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(holder)

        _ = attachSTL("px4_iris", to: holder, material: px4CarbonFiber)

        let props: [(Float, Float, SCNMaterial)] = [
            ( 0.13,  0.22, nvidiaLime),
            ( 0.13, -0.22, nvidiaLime),
            (-0.13,  0.20, urSignatureBlue),
            (-0.13, -0.20, urSignatureBlue)
        ]
        for (px, py, mat) in props {
            let pNode = SCNNode()
            pNode.position = SCNVector3(px, py, 0.038)
            _ = attachSTL("px4_prop", to: pNode, material: mat)
            holder.addChildNode(pNode)
            spinningRotorNodes.append(pNode)
        }
        startRotorSpinAnimation()
    }

    private func buildOfficialPX4Plane() {
        let holder = SCNNode()
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(holder)
        _ = attachSTL("px4_plane_body", to: holder, material: px4AeroWhite, normalizeToExtent: 1.45)

        let prop = SCNNode()
        prop.position = SCNVector3(0.56, 0, 0)
        prop.eulerAngles = SCNVector3(0, Float.pi / 2, 0)
        _ = attachSTL("px4_prop", to: prop, material: urSignatureBlue)
        holder.addChildNode(prop)
        spinningRotorNodes.append(prop)
        startRotorSpinAnimation()
    }

    private func buildOfficialPX4VTOL() {
        let holder = SCNNode()
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(holder)
        _ = attachSTL("px4_vtol_wing", to: holder, material: px4AeroWhite, normalizeToExtent: 1.55)

        vtolPodNodes.removeAll()
        for (px, py) in [(0.26 as Float, 0.34 as Float), (0.26, -0.34), (-0.22, 0.34), (-0.22, -0.34)] {
            let pod = SCNNode()
            pod.position = SCNVector3(px, py, 0.06)
            let prop = SCNNode()
            _ = attachSTL("px4_prop", to: prop, material: urSignatureBlue)
            pod.addChildNode(prop)
            holder.addChildNode(pod)
            vtolPodNodes.append(pod)
            spinningRotorNodes.append(prop)
        }
        startRotorSpinAnimation()
    }

    private func buildOfficialPX4TyphoonHeli() {
        let holder = SCNNode()
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(holder)
        _ = attachSTL("px4_typhoon_body", to: holder, material: px4CarbonFiber, normalizeToExtent: 1.25)

        let legL = SCNNode(); legL.position = SCNVector3(0, 0.16, -0.18); legL.scale = SCNVector3(0.0022, 0.0022, 0.0022)
        _ = attachSTL("px4_typhoon_leg", to: legL, material: urAnodizedSilver)
        holder.addChildNode(legL)

        let legR = SCNNode(); legR.position = SCNVector3(0, -0.16, -0.18); legR.eulerAngles = SCNVector3(0, 0, Float.pi); legR.scale = SCNVector3(0.0022, 0.0022, 0.0022)
        _ = attachSTL("px4_typhoon_leg", to: legR, material: urAnodizedSilver)
        holder.addChildNode(legR)

        let mainRotor = SCNNode(); mainRotor.position = SCNVector3(0, 0, 0.24); mainRotor.scale = SCNVector3(3.8, 3.8, 3.8)
        _ = attachSTL("px4_prop", to: mainRotor, material: urSignatureBlue)
        holder.addChildNode(mainRotor)
        spinningRotorNodes.append(mainRotor)
        startRotorSpinAnimation()
    }

    private func buildOfficialPX4Boat() {
        let holder = SCNNode()
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(holder)
        _ = attachSTL("px4_boat", to: holder, material: urAnodizedSilver, normalizeToExtent: 1.45)
    }

    private func buildOfficialPX4BlueROV2() {
        let holder = SCNNode()
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(holder)
        _ = attachSTL("px4_bluerov2", to: holder, material: blueROVBlue, normalizeToExtent: 1.20)
    }

    private func startRotorSpinAnimation() {
        let spin = SCNAction.repeatForever(SCNAction.rotateBy(x: 0, y: 0, z: CGFloat.pi * 2, duration: 0.16))
        for r in spinningRotorNodes {
            r.removeAllActions()
            r.runAction(spin)
        }
    }

    // MARK: - Zero-Latency 60fps Immediate Pose Updates

    public func setVehiclePoseImmediate(pitchDeg: Double, rollDeg: Double, yawDeg: Double, altitudeM: Double) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.0
        let pitch = Float(pitchDeg * .pi / 180.0)
        let roll = Float(rollDeg * .pi / 180.0)
        let yaw = Float(yawDeg * .pi / 180.0)
        rootBodyNode.eulerAngles = SCNVector3(pitch, -yaw, -roll)
        let altDelta: Float
        switch modelType {
        case .multicopter, .fixedWing, .vtol, .helicopter:
            altDelta = min(0.55, max(-0.18, Float(altitudeM) * 0.045))
        case .uuv:
            altDelta = min(0.35, max(-0.22, Float(altitudeM) * 0.045))
        default:
            altDelta = 0
        }
        rootBodyNode.position = SCNVector3(baseRootPosition.x, baseRootPosition.y + altDelta, baseRootPosition.z)
        SCNTransaction.commit()
    }

    public func setJointAngleImmediate(id: String, degrees: Double) {
        guard Float(degrees).isFinite, let node = jointNodes[id] else { return }
        let kind = jointTypes[id] ?? .revolute
        let axis = jointAxes[id] ?? SIMD3<Float>(0, 0, 1)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.0
        if kind == .prismatic {
            let basePos = jointBasePositions[id] ?? node.simdPosition
            node.simdPosition = basePos + (jointBaseOrientations[id] ?? node.simdOrientation).act(axis) * Float(degrees)
        } else {
            let rad = Float(degrees * .pi / 180.0)
            let base = jointBaseOrientations[id] ?? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
            node.simdOrientation = simd_normalize(base * simd_quatf(angle: rad, axis: axis))
        }
        SCNTransaction.commit()
    }

    /// World-space tip position for generic dynamic URDF/customRig CCD IK.
    public func currentDynamicTipWorldPosition() -> SIMD3<Float>? {
        dynamicIKTipNode?.simdWorldPosition
    }

    /// World-space tip pose (position + orientation) for both dynamic URDF rigs and built-in arms.
    public func currentEndEffectorWorldPose(
        isSevenDOF: Bool,
        specs: [JointAxisSpec],
        currentValues: [String: Double],
        lockedIDs: Set<String>
    ) -> KinematicPose {
        if let tipNode = dynamicIKTipNode {
            return KinematicPose(position: tipNode.simdWorldPosition, orientation: tipNode.simdWorldOrientation)
        }
        // Built-in arm fallback: match FK world frame + distal wrist node when available
        let distalID = isSevenDOF ? "j7" : "j6"
        if let distal = jointNodes[distalID] {
            return KinematicPose(position: distal.simdWorldPosition, orientation: distal.simdWorldOrientation)
        }
        let chain = IKSolver.defaultArmChain(isSevenDOF: isSevenDOF, specs: specs, currentValues: currentValues, lockedIDs: lockedIDs)
        return JacobianIKSolver.forwardKinematicsPose(joints: chain, basePosition: IKSolver.armBase(isSevenDOF))
    }

    /// Updates the RViz-style 3D Interactive Marker Gizmo pose, frame, and visibility.
    public func updateGizmo(
        visible: Bool,
        pose: KinematicPose,
        frame: GizmoReferenceFrame,
        scaleFactor: Float = 1.0
    ) {
        interactiveGizmo.update(visible: visible, pose: pose, frame: frame, scaleFactor: scaleFactor)
    }

    /// Runs the 6-DOF Jacobian DLS / Levenberg-Marquardt IK solver on any dynamic URDF / `customRig`.
    public func solveDynamicRigJacobianIK(
        rig: CustomRigSpec,
        target: KinematicPose,
        lockedJointIDs: Set<String>,
        currentAngles: [String: Double],
        specs: [JointAxisSpec],
        positionOnly: Bool = false
    ) -> (angles: [String: Double], result: GeneralJacobianIKResult)? {
        var opts = JacobianIKOptions(positionOnly: positionOnly)
        opts.basePosition = rootBodyNode.simdWorldPosition
        let align = (rig.upAxis ?? "z").lowercased() == "y" ? Float.zero : -Float.pi / 2
        opts.baseOrientation = rootBodyNode.simdWorldOrientation * simd_quatf(angle: align, axis: SIMD3(1, 0, 0))
        guard let solved = JacobianIKSolver.solveCustomRig(
            rig: rig,
            target: target,
            currentValues: currentAngles,
            specs: specs,
            lockedIDs: lockedJointIDs,
            options: opts
        ) else {
            return nil
        }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.0
        for (jID, val) in solved.angles where !lockedJointIDs.contains(jID) {
            setJointAngleImmediate(id: jID, degrees: val)
        }
        SCNTransaction.commit()
        return solved
    }

    /// Highlights colliding links in bright red and restores original PBR materials as soon as clear.
    public func applyCollisionHighlights(collidingLinks: Set<String>) {
        guard collidingLinks != currentlyCollidingLinks else { return }
        currentlyCollidingLinks = collidingLinks

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.0

        var targetNodeIDs = Set<ObjectIdentifier>()
        var targetNodes: [SCNNode] = []

        func collectMeshNodes(from root: SCNNode, stopAtChildJoint: Bool) {
            if let name = root.name, name.hasPrefix("gizmo:") || name.hasPrefix("tf:") { return }
            if let geom = root.geometry, !jointIndicators.values.contains(where: { $0 === root }) {
                let oid = ObjectIdentifier(root)
                if originalGeometryMaterials[oid] == nil {
                    originalGeometryMaterials[oid] = geom.materials
                }
                trackedHighlightNodes[oid] = WeakSCNNode(node: root)
                if targetNodeIDs.insert(oid).inserted {
                    targetNodes.append(root)
                }
            }
            for child in root.childNodes {
                if stopAtChildJoint, let cName = child.name, cName.hasPrefix("joint:"), child.geometry == nil {
                    continue
                }
                if jointIndicators.values.contains(where: { $0 === child }) { continue }
                collectMeshNodes(from: child, stopAtChildJoint: stopAtChildJoint)
            }
        }

        for linkID in collidingLinks {
            if let linkNode = linkNodesByID[linkID] {
                collectMeshNodes(from: linkNode, stopAtChildJoint: true)
            } else if let jointNode = jointNodes[linkID] {
                collectMeshNodes(from: jointNode, stopAtChildJoint: true)
            }
        }

        let alertMat = collisionAlertMat
        for oid in highlightedNodes where !targetNodeIDs.contains(oid) {
            if let node = trackedHighlightNodes[oid]?.node,
               let orig = originalGeometryMaterials[oid] {
                node.geometry?.materials = orig
            }
        }

        for node in targetNodes {
            let oid = ObjectIdentifier(node)
            if !highlightedNodes.contains(oid) {
                node.geometry?.materials = [alertMat]
            }
        }

        highlightedNodes = targetNodeIDs
        SCNTransaction.commit()
    }

    // MARK: - RViz TF2 Axis Triad Overlay & 3D Trajectory Trail

    public func setTFOverlayVisible(_ visible: Bool) {
        guard visible != tfOverlayVisible else { return }
        tfOverlayVisible = visible
        if visible && tfTriadNodes.isEmpty {
            for (jID, node) in jointNodes {
                let triad = Self.makeAxisTriadNode(length: 0.09, name: "tf:\(jID)")
                node.addChildNode(triad)
                tfTriadNodes.append(triad)
            }
            let rootTriad = Self.makeAxisTriadNode(length: 0.14, name: "tf:world")
            rootBodyNode.addChildNode(rootTriad)
            tfTriadNodes.append(rootTriad)
        }
        for t in tfTriadNodes {
            t.isHidden = !visible
        }
    }

    private static func makeAxisTriadNode(length: CGFloat, name: String) -> SCNNode {
        let holder = SCNNode()
        holder.name = name
        let radius: CGFloat = max(0.0022, length * 0.03)
        let specs: [(UIColor, SCNVector3, SCNVector3)] = [
            (UIColor(red: 0.98, green: 0.25, blue: 0.25, alpha: 0.95), SCNVector3(Float(length * 0.5), 0, 0), SCNVector3(0, 0, -Float.pi / 2)),
            (UIColor(red: 0.22, green: 0.88, blue: 0.36, alpha: 0.95), SCNVector3(0, Float(length * 0.5), 0), SCNVector3(0, 0, 0)),
            (UIColor(red: 0.22, green: 0.56, blue: 1.0, alpha: 0.95), SCNVector3(0, 0, Float(length * 0.5)), SCNVector3(Float.pi / 2, 0, 0))
        ]
        for (color, pos, euler) in specs {
            let cyl = SCNCylinder(radius: radius, height: length)
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = color
            m.readsFromDepthBuffer = false
            cyl.materials = [m]
            let n = SCNNode(geometry: cyl)
            n.name = name
            n.position = pos
            n.eulerAngles = euler
            n.renderingOrder = 180
            holder.addChildNode(n)
        }
        return holder
    }

    /// Renders a MoveIt/RViz-style 3D polyline showing the planned end-effector trajectory path.
    public func setTrajectoryPath(_ points: [SIMD3<Float>]) {
        trajectoryTrailNode?.removeFromParentNode()
        trajectoryTrailNode = nil
        let valid = points.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        guard valid.count >= 2 else { return }

        let vertexData = valid.withUnsafeBytes { Data($0) }
        let src = SCNGeometrySource(
            data: vertexData,
            semantic: .vertex,
            vectorCount: valid.count,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        var indices: [UInt32] = []
        indices.reserveCapacity((valid.count - 1) * 2)
        for i in 0..<(valid.count - 1) {
            indices.append(UInt32(i))
            indices.append(UInt32(i + 1))
        }
        let idxData = indices.withUnsafeBytes { Data($0) }
        let elem = SCNGeometryElement(
            data: idxData,
            primitiveType: .line,
            primitiveCount: valid.count - 1,
            bytesPerIndex: MemoryLayout<UInt32>.size
        )
        let geom = SCNGeometry(sources: [src], elements: [elem])
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = UIColor(red: 0.30, green: 0.90, blue: 0.72, alpha: 0.95)
        mat.readsFromDepthBuffer = false
        geom.materials = [mat]

        let node = SCNNode(geometry: geom)
        node.name = "rviz:trajectory_trail"
        node.renderingOrder = 170

        // Add subtle waypoint dots at start & end
        for (idx, pt) in [(0, valid.first!), (1, valid.last!)] {
            let dot = SCNSphere(radius: 0.014)
            let dm = SCNMaterial()
            dm.lightingModel = .constant
            dm.diffuse.contents = idx == 0 ? UIColor.systemGreen : UIColor.systemYellow
            dm.readsFromDepthBuffer = false
            dot.materials = [dm]
            let dn = SCNNode(geometry: dot)
            dn.simdPosition = pt
            dn.renderingOrder = 175
            node.addChildNode(dn)
        }

        scene.rootNode.addChildNode(node)
        trajectoryTrailNode = node
    }

    /// Generic SceneKit-tree Cyclic Coordinate Descent (CCD) IK solver for ANY hot-loaded URDF or customRig!
    /// Respects arbitrary joint axes, joint limits, and lockedJointIDs with zero hardcoded arm geometry.
    public func solveDynamicTreeCCD(
        targetWorld: SIMD3<Float>,
        lockedJointIDs: Set<String>,
        currentAngles: [String: Double],
        specs: [JointAxisSpec],
        iterations: Int = 14
    ) -> [String: Double] {
        guard !dynamicIKChainJointIDs.isEmpty, let tipNode = dynamicIKTipNode else {
            return currentAngles
        }
        let specMap = Dictionary(specs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var angles = currentAngles

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.0

        for _ in 0..<iterations {
            for jID in dynamicIKChainJointIDs.reversed() {
                if lockedJointIDs.contains(jID) { continue }
                guard let jNode = jointNodes[jID],
                      let axisLocal = jointAxes[jID],
                      let baseOrient = jointBaseOrientations[jID],
                      (jointTypes[jID] ?? .revolute) != .prismatic else { continue }

                let jointPos = jNode.simdWorldPosition
                let tipPos = tipNode.simdWorldPosition
                let vTip = tipPos - jointPos
                let vTarget = targetWorld - jointPos
                if simd_length_squared(vTip) < 1e-6 || simd_length_squared(vTarget) < 1e-6 { continue }

                // Express joint axis in world space
                let worldAxis = simd_normalize(jNode.simdWorldOrientation.act(axisLocal))
                // Project both vectors onto the plane perpendicular to worldAxis
                let projTip = vTip - simd_dot(vTip, worldAxis) * worldAxis
                let projTarget = vTarget - simd_dot(vTarget, worldAxis) * worldAxis
                if simd_length_squared(projTip) < 1e-6 || simd_length_squared(projTarget) < 1e-6 { continue }

                let nTip = simd_normalize(projTip)
                let nTarget = simd_normalize(projTarget)
                let cosA = max(-1.0, min(1.0, simd_dot(nTip, nTarget)))
                let sinA = simd_dot(worldAxis, simd_cross(nTip, nTarget))
                let deltaDeg = Double(atan2(sinA, cosA) * 180.0 / .pi) * 0.65

                let spec = specMap[jID]
                let lo = spec?.min ?? -180
                let hi = spec?.max ?? 180
                let nextDeg = max(lo, min(hi, (angles[jID] ?? 0) + deltaDeg))
                angles[jID] = nextDeg

                let rad = Float(nextDeg * .pi / 180.0)
                jNode.simdOrientation = simd_normalize(baseOrient * simd_quatf(angle: rad, axis: axisLocal))
            }
            if simd_distance(tipNode.simdWorldPosition, targetWorld) < 0.008 {
                break
            }
        }

        SCNTransaction.commit()
        return angles
    }

    public func applyTelemetryAndJoints(
        jointAngles: [String: Double],
        telemetry: [String: AnyValue],
        selectedJointID: String?,
        lockedJointIDs: Set<String>,
        showAllJointRings: Bool = false,
        showActiveJointRing: Bool = false
    ) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.0 // Zero-latency instant tracking during drag & slider motion

        for (id, node) in jointNodes {
            let val = jointAngles[id] ?? telemetry[id]?.doubleValue ?? 0
            guard Float(val).isFinite else { continue }
            let kind = jointTypes[id] ?? .revolute
            let axis = jointAxes[id] ?? SIMD3<Float>(0, 0, 1)
            if kind == .prismatic {
                let basePos = jointBasePositions[id] ?? node.simdPosition
                node.simdPosition = basePos + (jointBaseOrientations[id] ?? node.simdOrientation).act(axis) * Float(val)
            } else {
                let rad = Float(val * .pi / 180.0)
                let base = jointBaseOrientations[id] ?? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
                node.simdOrientation = simd_normalize(base * simd_quatf(angle: rad, axis: axis))
            }

            if let ring = jointIndicators[id] {
                if lockedJointIDs.contains(id) {
                    ring.isHidden = false
                    ring.geometry?.firstMaterial = ringLockedMat
                    ring.scale = SCNVector3(1.15, 1.15, 1.15)
                } else if selectedJointID == id && (showActiveJointRing || showAllJointRings) {
                    ring.isHidden = false
                    ring.geometry?.firstMaterial = ringSelectedMat
                    ring.scale = SCNVector3(1.22, 1.22, 1.22)
                } else if showAllJointRings {
                    ring.isHidden = false
                    ring.geometry?.firstMaterial = ringIdleMat
                    ring.scale = SCNVector3(0.95, 0.95, 0.95)
                } else {
                    ring.isHidden = true
                }
            }
        }

        if let fL = gripperLeftNode, let fR = gripperRightNode {
            let mm = telemetry["gripper"]?.doubleValue ?? 40
            let halfOpen = Float(max(0.004, min(0.042, (mm / 1000.0) * 0.5)))
            fL.position.y = halfOpen
            fR.position.y = -halfOpen
        }

        let applyVehiclePose: Bool
        switch modelType {
        case .multicopter, .fixedWing, .vtol, .helicopter, .usv, .uuv, .rover:
            applyVehiclePose = true
        case .custom:
            applyVehiclePose = isDynamicVehicle
        default:
            applyVehiclePose = false
        }

        if applyVehiclePose {
            let pitch = Float((telemetry["pitch"]?.doubleValue ?? 0) * .pi / 180.0)
            let roll = Float((telemetry["roll"]?.doubleValue ?? 0) * .pi / 180.0)
            let yaw = Float((telemetry["yaw"]?.doubleValue ?? 0) * .pi / 180.0)
            rootBodyNode.eulerAngles = SCNVector3(pitch, -yaw, -roll)

            let alt = Float(telemetry["altitude"]?.doubleValue ?? 0)
            let isSurface = (modelType == .rover || modelType == .usv || (modelType == .custom && !rollingWheelNodes.isEmpty))
            let altDelta: Float = isSurface ? 0 : min(0.55, max(-0.22, alt * 0.045))
            rootBodyNode.position = SCNVector3(baseRootPosition.x, baseRootPosition.y + altDelta, baseRootPosition.z)

            if !rollingWheelNodes.isEmpty {
                let speed = Float(telemetry["groundspeed"]?.doubleValue ?? 0)
                if abs(speed) > 0.05 {
                    for w in rollingWheelNodes {
                        w.eulerAngles.y += speed * 0.12
                    }
                }
            }
        }

        if !vtolPodNodes.isEmpty {
            let isFW = telemetry["vtolState"]?.formatted(precision: 0).uppercased() == "FW"
            let angle: Float = isFW ? Float.pi / 2 : 0
            for pod in vtolPodNodes {
                pod.eulerAngles = SCNVector3(0, angle, 0)
            }
        }

        SCNTransaction.commit()
    }
}
