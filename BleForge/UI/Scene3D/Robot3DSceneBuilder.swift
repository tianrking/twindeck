import SceneKit
import UIKit

/// Realistic SceneKit PBR 3D digital-twin rig built from official open-source STL meshes
/// (Franka Emika Panda, Universal Robots UR10e, Unitree G1, Unitree Go2, PX4 Iris/Plane/VTOL/Boat/BlueROV2)
/// with authentic URDF kinematic transforms, studio PBR lighting, and per-joint highlight/lock halos.
public final class Robot3DSceneRig {
    public let scene: SCNScene
    public let modelType: Model3DType
    public let rootBodyNode: SCNNode
    public let cameraNode: SCNNode
    public var jointNodes: [String: SCNNode] = [:]
    public var jointAxes: [String: SIMD3<Float>] = [:]
    public var jointBaseOrientations: [String: simd_quatf] = [:]
    public var jointIndicators: [String: SCNNode] = [:]
    public var gripperLeftNode: SCNNode?
    public var gripperRightNode: SCNNode?
    public var vtolPodNodes: [SCNNode] = []
    public var spinningRotorNodes: [SCNNode] = []

    public init(modelType: Model3DType) {
        self.modelType = modelType
        self.scene = SCNScene()
        self.rootBodyNode = SCNNode()
        self.cameraNode = SCNNode()

        setupEnvironment()
        scene.rootNode.addChildNode(rootBodyNode)
        buildModel(for: modelType)
    }

    // MARK: - Realistic Industrial PBR Materials

    private func pbrMat(_ color: UIColor, metalness: CGFloat, roughness: CGFloat, emission: UIColor? = nil) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = metalness
        m.roughness.contents = roughness
        m.isDoubleSided = false
        if let emission { m.emission.contents = emission }
        return m
    }

    private var frankaCeramicWhite: SCNMaterial { pbrMat(UIColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1), metalness: 0.12, roughness: 0.22) }
    private var frankaCarbonBlack: SCNMaterial { pbrMat(UIColor(red: 0.13, green: 0.15, blue: 0.19, alpha: 1), metalness: 0.50, roughness: 0.36) }
    private var urAnodizedSilver: SCNMaterial { pbrMat(UIColor(red: 0.74, green: 0.78, blue: 0.83, alpha: 1), metalness: 0.82, roughness: 0.28) }
    private var urSignatureBlue: SCNMaterial { pbrMat(UIColor(red: 0.11, green: 0.56, blue: 0.88, alpha: 1), metalness: 0.45, roughness: 0.25) }
    private var unitreeMatteTitanium: SCNMaterial { pbrMat(UIColor(red: 0.68, green: 0.71, blue: 0.76, alpha: 1), metalness: 0.72, roughness: 0.30) }
    private var unitreeGraphite: SCNMaterial { pbrMat(UIColor(red: 0.14, green: 0.16, blue: 0.20, alpha: 1), metalness: 0.58, roughness: 0.40) }
    private var px4CarbonFiber: SCNMaterial { pbrMat(UIColor(red: 0.16, green: 0.19, blue: 0.24, alpha: 1), metalness: 0.48, roughness: 0.38) }
    private var px4AeroWhite: SCNMaterial { pbrMat(UIColor(red: 0.90, green: 0.92, blue: 0.95, alpha: 1), metalness: 0.18, roughness: 0.26) }
    private var blueROVBlue: SCNMaterial { pbrMat(UIColor(red: 0.04, green: 0.44, blue: 0.82, alpha: 1), metalness: 0.38, roughness: 0.30) }
    private var nvidiaLime: SCNMaterial { pbrMat(UIColor(red: 0.46, green: 0.73, blue: 0.0, alpha: 1), metalness: 0.30, roughness: 0.30) }

    private var ringIdleMat: SCNMaterial {
        pbrMat(UIColor(red: 0.05, green: 0.65, blue: 0.91, alpha: 0.85), metalness: 0.2, roughness: 0.2, emission: UIColor(red: 0.04, green: 0.35, blue: 0.55, alpha: 1))
    }
    private var ringSelectedMat: SCNMaterial {
        pbrMat(UIColor(red: 0.46, green: 0.85, blue: 0.18, alpha: 1), metalness: 0.15, roughness: 0.2, emission: UIColor(red: 0.20, green: 0.58, blue: 0.08, alpha: 1))
    }
    private var ringLockedMat: SCNMaterial {
        pbrMat(UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1), metalness: 0.15, roughness: 0.2, emission: UIColor(red: 0.55, green: 0.25, blue: 0.0, alpha: 1))
    }

    // MARK: - Studio Lighting & Calibration Floor

    private func setupEnvironment() {
        scene.background.contents = UIColor(red: 0.055, green: 0.078, blue: 0.125, alpha: 1.0)
        scene.lightingEnvironment.contents = makeStudioEnvMap()
        scene.lightingEnvironment.intensity = 1.15

        let cam = SCNCamera()
        cam.zNear = 0.02
        cam.zFar = 60
        cam.fieldOfView = 38
        cameraNode.camera = cam
        resetCamera()
        scene.rootNode.addChildNode(cameraNode)

        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .directional
        keyLight.light?.intensity = 1100
        keyLight.light?.color = UIColor(red: 1.0, green: 0.98, blue: 0.95, alpha: 1)
        keyLight.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 4, 0)
        scene.rootNode.addChildNode(keyLight)

        let fillLight = SCNNode()
        fillLight.light = SCNLight()
        fillLight.light?.type = .directional
        fillLight.light?.intensity = 520
        fillLight.light?.color = UIColor(red: 0.72, green: 0.86, blue: 1.0, alpha: 1)
        fillLight.eulerAngles = SCNVector3(-Float.pi / 5, -2.2, 0)
        scene.rootNode.addChildNode(fillLight)

        let rimLight = SCNNode()
        rimLight.light = SCNLight()
        rimLight.light?.type = .directional
        rimLight.light?.intensity = 450
        rimLight.light?.color = UIColor(red: 0.25, green: 0.76, blue: 0.98, alpha: 1)
        rimLight.eulerAngles = SCNVector3(-Float.pi / 8, Float.pi, 0)
        scene.rootNode.addChildNode(rimLight)

        let floor = buildGridFloor()
        floor.position = SCNVector3(0, -0.005, 0)
        scene.rootNode.addChildNode(floor)
    }

    private func makeStudioEnvMap() -> UIImage {
        let w = 256, h = 128
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h))
        return renderer.image { ctx in
            let colors = [
                UIColor(red: 0.85, green: 0.91, blue: 1.0, alpha: 1).cgColor,
                UIColor(red: 0.24, green: 0.34, blue: 0.48, alpha: 1).cgColor,
                UIColor(red: 0.08, green: 0.11, blue: 0.18, alpha: 1).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.48, 1.0]) {
                ctx.cgContext.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: h), options: [])
            }
            // Overhead softbox reflection strip for crisp metallic speculars
            UIColor.white.withAlphaComponent(0.9).setFill()
            ctx.fill(CGRect(x: 36, y: 14, width: 184, height: 18))
        }
    }

    public func resetCamera() {
        switch modelType {
        case .arm7:
            cameraNode.position = SCNVector3(0.85, 0.85, 1.35)
            cameraNode.look(at: SCNVector3(0, 0.46, 0))
        case .arm6:
            cameraNode.position = SCNVector3(1.15, 0.95, 1.55)
            cameraNode.look(at: SCNVector3(0, 0.52, 0))
        case .humanoid:
            cameraNode.position = SCNVector3(1.05, 0.95, 1.85)
            cameraNode.look(at: SCNVector3(0, 0.65, 0))
        case .quadruped:
            cameraNode.position = SCNVector3(0.75, 0.48, 0.95)
            cameraNode.look(at: SCNVector3(0.05, 0.28, 0))
        case .hand:
            cameraNode.position = SCNVector3(0.15, 0.62, 1.35)
            cameraNode.look(at: SCNVector3(0, 0.35, 0))
        default:
            cameraNode.position = SCNVector3(1.25, 0.88, 1.55)
            cameraNode.look(at: SCNVector3(0, 0.38, 0))
        }
    }

    private func buildGridFloor() -> SCNNode {
        let plane = SCNPlane(width: 6.0, height: 6.0)
        let mat = SCNMaterial()
        mat.diffuse.contents = makeGridImage()
        mat.isDoubleSided = true
        mat.transparency = 0.72
        plane.materials = [mat]
        let n = SCNNode(geometry: plane)
        n.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        return n
    }

    private func makeGridImage() -> UIImage {
        let size: CGFloat = 512
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { ctx in
            UIColor(red: 0.055, green: 0.082, blue: 0.135, alpha: 0.95).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            UIColor(red: 0.30, green: 0.72, blue: 0.96, alpha: 0.18).setStroke()
            let path = UIBezierPath()
            path.lineWidth = 1.0
            var p: CGFloat = 0
            while p <= size {
                path.move(to: CGPoint(x: p, y: 0)); path.addLine(to: CGPoint(x: p, y: size))
                path.move(to: CGPoint(x: 0, y: p)); path.addLine(to: CGPoint(x: size, y: p))
                p += 32
            }
            path.stroke()
            UIColor(red: 0.10, green: 0.78, blue: 0.56, alpha: 0.42).setStroke()
            let axis = UIBezierPath()
            axis.lineWidth = 2.0
            axis.move(to: CGPoint(x: size / 2, y: 0)); axis.addLine(to: CGPoint(x: size / 2, y: size))
            axis.move(to: CGPoint(x: 0, y: size / 2)); axis.addLine(to: CGPoint(x: size, y: size / 2))
            axis.stroke()
        }
    }

    private func tagSubtree(_ node: SCNNode, jointID: String) {
        node.name = "joint:\(jointID)"
        for child in node.childNodes {
            tagSubtree(child, jointID: jointID)
        }
    }

    private func registerJoint(
        id: String,
        node: SCNNode,
        axis: SIMD3<Float>,
        baseOrientation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)),
        ringRadius: CGFloat = 0.055
    ) {
        node.name = "joint:\(id)"
        jointNodes[id] = node
        jointAxes[id] = simd_normalize(axis)
        jointBaseOrientations[id] = baseOrientation

        // Subtle precision glowing ring around the joint pivot for tap selection & lock feedback
        let torus = SCNTorus(ringRadius: ringRadius, pipeRadius: max(0.005, ringRadius * 0.11))
        torus.materials = [ringIdleMat]
        let ringNode = SCNNode(geometry: torus)
        ringNode.name = "joint:\(id)"
        // Align torus normal (default Y) to joint rotation axis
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
            return nil
        }
        if let jointTag {
            tagSubtree(meshNode, jointID: jointTag)
        }
        parent.addChildNode(meshNode)
        return meshNode
    }

    // MARK: - Model Dispatch

    private func buildModel(for type: Model3DType) {
        switch type {
        case .arm7: buildOfficialFrankaPanda()
        case .arm6: buildOfficialUR10e()
        case .humanoid: buildOfficialUnitreeG1()
        case .quadruped: buildOfficialUnitreeGo2()
        case .hand: buildDexterousHand()
        case .rover: buildRover()
        case .multicopter: buildOfficialPX4Iris()
        case .fixedWing: buildOfficialPX4Plane()
        case .vtol: buildOfficialPX4VTOL()
        case .helicopter: buildHelicopter()
        case .usv: buildOfficialPX4Boat()
        case .uuv: buildOfficialPX4BlueROV2()
        }
    }

    // MARK: - 1. Official Franka Emika Panda (7-DOF + Parallel Gripper, Official URDF Transforms)

    private func buildOfficialFrankaPanda() {
        // Convert ROS Z-up to SceneKit Y-up at assembly root
        let zUpRoot = SCNNode()
        zUpRoot.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(zUpRoot)

        _ = attachSTL("panda_link0", to: zUpRoot, material: frankaCeramicWhite)

        // Exact Franka Emika Panda URDF kinematic tree (origin xyz + rpy, all joints revolve about local Z)
        let specs: [(id: String, stl: String, pos: SCNVector3, rpyX: Float, mat: SCNMaterial, ringR: CGFloat)] = [
            ("j1", "panda_link1", SCNVector3(0, 0, 0.333), 0, frankaCeramicWhite, 0.068),
            ("j2", "panda_link2", SCNVector3(0, 0, 0), -Float.pi / 2, frankaCeramicWhite, 0.068),
            ("j3", "panda_link3", SCNVector3(0, -0.316, 0), Float.pi / 2, frankaCeramicWhite, 0.062),
            ("j4", "panda_link4", SCNVector3(0.0825, 0, 0), Float.pi / 2, frankaCarbonBlack, 0.062),
            ("j5", "panda_link5", SCNVector3(-0.0825, 0.384, 0), -Float.pi / 2, frankaCeramicWhite, 0.056),
            ("j6", "panda_link6", SCNVector3(0, 0, 0), Float.pi / 2, frankaCarbonBlack, 0.052),
            ("j7", "panda_link7", SCNVector3(0.088, 0, 0), Float.pi / 2, frankaCeramicWhite, 0.048)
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

        // Official Franka Hand + Dual Parallel Fingers
        let handMount = SCNNode()
        handMount.position = SCNVector3(0, 0, 0.107)
        handMount.eulerAngles = SCNVector3(0, 0, -Float.pi / 4)
        parent.addChildNode(handMount)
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

    // MARK: - 2. Official Universal Robots UR10e (6-DOF STL Assembly)

    private func buildOfficialUR10e() {
        let zUpRoot = SCNNode()
        zUpRoot.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        zUpRoot.scale = SCNVector3(0.75, 0.75, 0.75) // Fit nicely into standard camera frame
        rootBodyNode.addChildNode(zUpRoot)

        _ = attachSTL("ur10_base", to: zUpRoot, material: urAnodizedSilver)

        // J1 Shoulder Pan (Z)
        let j1 = SCNNode()
        j1.position = SCNVector3(0, 0, 0.1807)
        zUpRoot.addChildNode(j1)
        registerJoint(id: "j1", node: j1, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.088)
        _ = attachSTL("ur10_shoulder", to: j1, material: urSignatureBlue, jointTag: "j1")

        // J2 Shoulder Lift (Y in UR STL frame)
        let j2 = SCNNode()
        j2.position = SCNVector3(0, 0.176, 0)
        j1.addChildNode(j2)
        registerJoint(id: "j2", node: j2, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.082)
        _ = attachSTL("ur10_upperarm", to: j2, material: urAnodizedSilver, jointTag: "j2")

        // J3 Elbow (Y)
        let j3 = SCNNode()
        j3.position = SCNVector3(0, -0.137, 0.6127)
        j2.addChildNode(j3)
        registerJoint(id: "j3", node: j3, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.072)
        _ = attachSTL("ur10_forearm", to: j3, material: urAnodizedSilver, jointTag: "j3")

        // J4 Wrist 1 (Y)
        let j4 = SCNNode()
        j4.position = SCNVector3(0, 0, 0.5715)
        j3.addChildNode(j4)
        registerJoint(id: "j4", node: j4, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.060)
        _ = attachSTL("ur10_wrist1", to: j4, material: urSignatureBlue, jointTag: "j4")

        // J5 Wrist 2 (Z)
        let j5 = SCNNode()
        j5.position = SCNVector3(0, 0.135, 0)
        j4.addChildNode(j5)
        registerJoint(id: "j5", node: j5, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.056)
        _ = attachSTL("ur10_wrist2", to: j5, material: urAnodizedSilver, jointTag: "j5")

        // J6 Wrist 3 (Y)
        let j6 = SCNNode()
        j6.position = SCNVector3(0, 0, 0.120)
        j5.addChildNode(j6)
        registerJoint(id: "j6", node: j6, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.048)
        _ = attachSTL("ur10_wrist3", to: j6, material: urSignatureBlue, jointTag: "j6")
    }

    // MARK: - 3. Official Unitree G1 Full-Body Humanoid (13 Official STL Parts)

    private func buildOfficialUnitreeG1() {
        let zUpRoot = SCNNode()
        zUpRoot.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        zUpRoot.position = SCNVector3(0, 0.78, 0)
        rootBodyNode.addChildNode(zUpRoot)

        // Pelvis
        _ = attachSTL("g1_pelvis", to: zUpRoot, material: unitreeGraphite)

        // Waist Yaw -> Waist Pitch -> Torso + Head
        let waistYaw = SCNNode()
        waistYaw.position = SCNVector3(0, 0, 0.04)
        zUpRoot.addChildNode(waistYaw)
        registerJoint(id: "waist_yaw", node: waistYaw, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.068)

        let waistPitch = SCNNode()
        waistPitch.position = SCNVector3(0, 0, 0.04)
        waistYaw.addChildNode(waistPitch)
        registerJoint(id: "waist_pitch", node: waistPitch, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.062)

        _ = attachSTL("g1_torso", to: waistPitch, material: unitreeMatteTitanium, jointTag: "waist_pitch")
        _ = attachSTL("g1_head", to: waistPitch, material: unitreeGraphite)

        // Left & Right Arms (URDF X-forward, Y-left, Z-up)
        let armSides: [(String, Float, String, String)] = [
            ("l",  0.145, "g1_l_shoulder", "g1_l_elbow"),
            ("r", -0.145, "g1_r_shoulder", "g1_r_elbow")
        ]
        for (p, yOff, shSTL, elSTL) in armSides {
            let shPitch = SCNNode()
            shPitch.position = SCNVector3(0.0, yOff, 0.255)
            waistPitch.addChildNode(shPitch)
            registerJoint(id: "\(p)_sh_pitch", node: shPitch, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.048)

            let shRoll = SCNNode()
            shPitch.addChildNode(shRoll)
            registerJoint(id: "\(p)_sh_roll", node: shRoll, axis: SIMD3<Float>(1, 0, 0), ringRadius: 0.042)
            _ = attachSTL(shSTL, to: shRoll, material: unitreeMatteTitanium, jointTag: "\(p)_sh_pitch")

            let upperLink = SCNCylinder(radius: 0.026, height: 0.16)
            upperLink.materials = [unitreeGraphite]
            let ulNode = SCNNode(geometry: upperLink)
            ulNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            ulNode.position = SCNVector3(0, 0, -0.13)
            shRoll.addChildNode(ulNode)

            let elbow = SCNNode()
            elbow.position = SCNVector3(0, 0, -0.22)
            shRoll.addChildNode(elbow)
            registerJoint(id: "\(p)_elbow", node: elbow, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.040)
            _ = attachSTL(elSTL, to: elbow, material: unitreeMatteTitanium, jointTag: "\(p)_elbow")
        }

        // Left & Right Legs (Hip Pitch -> Hip Roll -> Knee -> Ankle Pitch -> Foot)
        let legSides: [(String, Float, String, String, String)] = [
            ("l",  0.078, "g1_l_hip", "g1_l_knee", "g1_l_foot"),
            ("r", -0.078, "g1_r_hip", "g1_r_knee", "g1_r_foot")
        ]
        for (p, yOff, hipSTL, kneeSTL, footSTL) in legSides {
            let hipPitch = SCNNode()
            hipPitch.position = SCNVector3(0, yOff, -0.09)
            zUpRoot.addChildNode(hipPitch)
            registerJoint(id: "\(p)_hip_pitch", node: hipPitch, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.052)

            let hipRoll = SCNNode()
            hipPitch.addChildNode(hipRoll)
            registerJoint(id: "\(p)_hip_roll", node: hipRoll, axis: SIMD3<Float>(1, 0, 0), ringRadius: 0.046)
            _ = attachSTL(hipSTL, to: hipRoll, material: unitreeGraphite, jointTag: "\(p)_hip_pitch")

            let thigh = SCNCylinder(radius: 0.036, height: 0.25)
            thigh.materials = [unitreeMatteTitanium]
            let tNode = SCNNode(geometry: thigh)
            tNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            tNode.position = SCNVector3(0, 0, -0.17)
            hipRoll.addChildNode(tNode)

            let knee = SCNNode()
            knee.position = SCNVector3(0, 0, -0.31)
            hipRoll.addChildNode(knee)
            registerJoint(id: "\(p)_knee", node: knee, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.046)
            _ = attachSTL(kneeSTL, to: knee, material: unitreeMatteTitanium, jointTag: "\(p)_knee")

            let ankle = SCNNode()
            ankle.position = SCNVector3(0, 0, -0.315)
            knee.addChildNode(ankle)
            registerJoint(id: "\(p)_ankle_pitch", node: ankle, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.038)
            _ = attachSTL(footSTL, to: ankle, material: unitreeGraphite, jointTag: "\(p)_ankle_pitch")
        }
    }

    // MARK: - 4. Official Unitree Go2 12-DOF Quadruped (Official STL Mesh Assembly)

    private func buildOfficialUnitreeGo2() {
        // Go2 DAE/STL meshes are Y-up, X-forward, Z-right
        let bodyNode = SCNNode()
        bodyNode.position = SCNVector3(0, 0.36, 0)
        rootBodyNode.addChildNode(bodyNode)

        _ = attachSTL("go2_base", to: bodyNode, material: unitreeMatteTitanium)

        let legs: [(prefix: String, x: Float, z: Float, isRight: Bool)] = [
            ("lf",  0.193, -0.047, false),
            ("rf",  0.193,  0.047, true),
            ("lh", -0.193, -0.047, false),
            ("rh", -0.193,  0.047, true)
        ]

        for leg in legs {
            let haa = SCNNode()
            haa.position = SCNVector3(leg.x, 0, leg.z)
            bodyNode.addChildNode(haa)
            registerJoint(id: "\(leg.prefix)_haa", node: haa, axis: SIMD3<Float>(1, 0, 0), ringRadius: 0.042)
            _ = attachSTL("go2_hip", to: haa, material: unitreeGraphite, jointTag: "\(leg.prefix)_haa")

            let hfe = SCNNode()
            hfe.position = SCNVector3(0, 0, leg.isRight ? 0.080 : -0.080)
            haa.addChildNode(hfe)
            registerJoint(id: "\(leg.prefix)_hfe", node: hfe, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.038)
            let thighSTL = leg.isRight ? "go2_thigh_mirror" : "go2_thigh"
            _ = attachSTL(thighSTL, to: hfe, material: unitreeMatteTitanium, jointTag: "\(leg.prefix)_hfe")

            let kfe = SCNNode()
            kfe.position = SCNVector3(0, -0.213, 0)
            hfe.addChildNode(kfe)
            registerJoint(id: "\(leg.prefix)_kfe", node: kfe, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.032)
            let calfSTL = leg.isRight ? "go2_calf_mirror" : "go2_calf"
            _ = attachSTL(calfSTL, to: kfe, material: unitreeGraphite, jointTag: "\(leg.prefix)_kfe")
        }
    }

    // MARK: - 5. Official PX4 Vehicles (Real PX4 Gazebo STL Models)

    private func buildOfficialPX4Iris() {
        let holder = SCNNode()
        holder.position = SCNVector3(0, 0.42, 0)
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        holder.scale = SCNVector3(2.2, 2.2, 2.2)
        rootBodyNode.addChildNode(holder)

        _ = attachSTL("px4_iris", to: holder, material: px4CarbonFiber)

        // 4 Official Iris Propellers at exact arm tips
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
        startRotorSpinAnimation(zAxis: true)
    }

    private func buildOfficialPX4Plane() {
        let holder = SCNNode()
        holder.position = SCNVector3(0, 0.48, 0)
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(holder)
        _ = attachSTL("px4_plane_body", to: holder, material: px4AeroWhite, normalizeToExtent: 1.45)

        let prop = SCNNode()
        prop.position = SCNVector3(0.56, 0, 0)
        prop.eulerAngles = SCNVector3(0, Float.pi / 2, 0)
        prop.scale = SCNVector3(1.1, 1.1, 1.1)
        _ = attachSTL("px4_prop", to: prop, material: urSignatureBlue)
        holder.addChildNode(prop)
        spinningRotorNodes.append(prop)
        startRotorSpinAnimation(zAxis: true)
    }

    private func buildOfficialPX4VTOL() {
        let holder = SCNNode()
        holder.position = SCNVector3(0, 0.48, 0)
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(holder)
        _ = attachSTL("px4_vtol_wing", to: holder, material: px4AeroWhite, normalizeToExtent: 1.55)

        vtolPodNodes.removeAll()
        let podPositions: [(Float, Float)] = [(0.26, 0.34), (0.26, -0.34), (-0.22, 0.34), (-0.22, -0.34)]
        for (px, py) in podPositions {
            let pod = SCNNode()
            pod.position = SCNVector3(px, py, 0.06)
            let prop = SCNNode()
            prop.scale = SCNVector3(1.05, 1.05, 1.05)
            _ = attachSTL("px4_prop", to: prop, material: urSignatureBlue)
            pod.addChildNode(prop)
            holder.addChildNode(pod)
            vtolPodNodes.append(pod)
            spinningRotorNodes.append(prop)
        }
        startRotorSpinAnimation(zAxis: true)
    }

    private func buildOfficialPX4Boat() {
        let holder = SCNNode()
        holder.position = SCNVector3(0, 0.28, 0)
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        rootBodyNode.addChildNode(holder)
        _ = attachSTL("px4_boat", to: holder, material: urAnodizedSilver, normalizeToExtent: 1.45)
    }

    private func buildOfficialPX4BlueROV2() {
        let holder = SCNNode()
        holder.position = SCNVector3(0, 0.42, 0)
        holder.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        holder.scale = SCNVector3(1.85, 1.85, 1.85)
        rootBodyNode.addChildNode(holder)
        _ = attachSTL("px4_bluerov2", to: holder, material: blueROVBlue)
    }

    // MARK: - 6. Articulated Dexterous Hand, Rover & Helicopter (Machined PBR Geometry)

    private func buildDexterousHand() {
        let palm = SCNBox(width: 0.38, height: 0.40, length: 0.09, chamferRadius: 0.03)
        palm.materials = [unitreeGraphite]
        let palmNode = SCNNode(geometry: palm)
        palmNode.position = SCNVector3(0, 0.24, 0)
        rootBodyNode.addChildNode(palmNode)

        let thumbAbd = SCNNode()
        thumbAbd.position = SCNVector3(-0.21, 0.02, 0.03)
        palmNode.addChildNode(thumbAbd)
        registerJoint(id: "j1", node: thumbAbd, axis: SIMD3<Float>(0, 1, 0), ringRadius: 0.036)

        let thumbFlex = SCNNode()
        thumbAbd.addChildNode(thumbFlex)
        registerJoint(id: "j2", node: thumbFlex, axis: SIMD3<Float>(0, 0, 1), ringRadius: 0.032)
        addMachinedPhalanx(to: thumbFlex, length: 0.22, radius: 0.028, mat: urAnodizedSilver, tag: "j2")

        let xs: [Float] = [-0.13, -0.043, 0.043, 0.13]
        let lens: [CGFloat] = [0.28, 0.32, 0.30, 0.24]
        for i in 0..<4 {
            let jID = "j\(i + 3)"
            let fBase = SCNNode()
            fBase.position = SCNVector3(xs[i], 0.21, 0)
            palmNode.addChildNode(fBase)
            registerJoint(id: jID, node: fBase, axis: SIMD3<Float>(1, 0, 0), ringRadius: 0.032)
            addMachinedPhalanx(to: fBase, length: lens[i], radius: 0.024, mat: urAnodizedSilver, tag: jID)
        }
    }

    private func addMachinedPhalanx(to parent: SCNNode, length: CGFloat, radius: CGFloat, mat: SCNMaterial, tag: String) {
        let seg1 = SCNCapsule(capRadius: radius, height: length * 0.62)
        seg1.materials = [mat]
        let n1 = SCNNode(geometry: seg1)
        n1.position = SCNVector3(0, Float(length * 0.31), 0)
        n1.name = "joint:\(tag)"
        parent.addChildNode(n1)

        let seg2 = SCNCapsule(capRadius: radius * 0.85, height: length * 0.48)
        seg2.materials = [unitreeGraphite]
        let n2 = SCNNode(geometry: seg2)
        n2.position = SCNVector3(0, Float(length * 0.78), 0.02)
        n2.eulerAngles = SCNVector3(0.28, 0, 0)
        n2.name = "joint:\(tag)"
        parent.addChildNode(n2)
    }

    private func buildRover() {
        let deck = SCNBox(width: 0.56, height: 0.18, length: 0.72, chamferRadius: 0.04)
        deck.materials = [unitreeGraphite]
        let deckNode = SCNNode(geometry: deck)
        deckNode.position = SCNVector3(0, 0.24, 0)
        rootBodyNode.addChildNode(deckNode)

        let shell = SCNBox(width: 0.48, height: 0.06, length: 0.54, chamferRadius: 0.02)
        shell.materials = [urAnodizedSilver]
        let sNode = SCNNode(geometry: shell)
        sNode.position = SCNVector3(0, 0.11, -0.02)
        deckNode.addChildNode(sNode)

        let lidar = SCNCylinder(radius: 0.075, height: 0.09)
        lidar.materials = [nvidiaLime]
        let lNode = SCNNode(geometry: lidar)
        lNode.position = SCNVector3(0, 0.18, 0.16)
        deckNode.addChildNode(lNode)

        for (wx, wz) in [(-0.31 as Float, 0.22 as Float), (0.31, 0.22), (-0.31, -0.22), (0.31, -0.22)] {
            let wheel = SCNCylinder(radius: 0.14, height: 0.085)
            wheel.materials = [pbrMat(UIColor(white: 0.12, alpha: 1), metalness: 0.15, roughness: 0.85)]
            let wn = SCNNode(geometry: wheel)
            wn.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
            wn.position = SCNVector3(wx, -0.09, wz)
            deckNode.addChildNode(wn)
        }
    }

    private func buildHelicopter() {
        let cabin = SCNCapsule(capRadius: 0.13, height: 0.52)
        cabin.materials = [px4CarbonFiber]
        let cNode = SCNNode(geometry: cabin)
        cNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        cNode.position = SCNVector3(0, 0.42, 0.10)
        rootBodyNode.addChildNode(cNode)

        let boom = SCNCylinder(radius: 0.028, height: 0.80)
        boom.materials = [urAnodizedSilver]
        let bNode = SCNNode(geometry: boom)
        bNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        bNode.position = SCNVector3(0, 0.46, -0.45)
        rootBodyNode.addChildNode(bNode)

        let mainRotor = SCNNode()
        mainRotor.position = SCNVector3(0, 0.60, 0.10)
        mainRotor.scale = SCNVector3(4.5, 4.5, 4.5)
        mainRotor.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        _ = attachSTL("px4_prop", to: mainRotor, material: urSignatureBlue)
        rootBodyNode.addChildNode(mainRotor)
        spinningRotorNodes.append(mainRotor)
        startRotorSpinAnimation(zAxis: true)
    }

    private func startRotorSpinAnimation(zAxis: Bool) {
        let spin = zAxis
            ? SCNAction.repeatForever(SCNAction.rotateBy(x: 0, y: 0, z: CGFloat.pi * 2, duration: 0.16))
            : SCNAction.repeatForever(SCNAction.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 0.16))
        for r in spinningRotorNodes {
            r.removeAllActions()
            r.runAction(spin)
        }
    }

    // MARK: - Live Digital Twin Telemetry & Joint Sync

    public func applyTelemetryAndJoints(
        jointAngles: [String: Double],
        telemetry: [String: AnyValue],
        selectedJointID: String?,
        lockedJointIDs: Set<String>
    ) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.06

        for (id, node) in jointNodes {
            let deg = jointAngles[id] ?? telemetry[id]?.doubleValue ?? 0
            let rad = Float(deg * .pi / 180.0)
            let axis = jointAxes[id] ?? SIMD3<Float>(0, 0, 1)
            let base = jointBaseOrientations[id] ?? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
            node.simdOrientation = simd_normalize(base * simd_quatf(angle: rad, axis: axis))

            if let ring = jointIndicators[id] {
                if lockedJointIDs.contains(id) {
                    ring.geometry?.firstMaterial = ringLockedMat
                    ring.scale = SCNVector3(1.18, 1.18, 1.18)
                } else if selectedJointID == id {
                    ring.geometry?.firstMaterial = ringSelectedMat
                    ring.scale = SCNVector3(1.26, 1.26, 1.26)
                } else {
                    ring.geometry?.firstMaterial = ringIdleMat
                    ring.scale = SCNVector3(0.95, 0.95, 0.95)
                }
            }
        }

        // Franka parallel gripper opening (0..80mm)
        if let fL = gripperLeftNode, let fR = gripperRightNode {
            let mm = telemetry["gripper"]?.doubleValue ?? 40
            let halfOpen = Float(max(0.004, min(0.042, (mm / 1000.0) * 0.5)))
            fL.position.y = halfOpen
            fR.position.y = -halfOpen
        }

        // Body attitude sync for PX4 vehicles & Rover
        switch modelType {
        case .multicopter, .fixedWing, .vtol, .helicopter, .usv, .uuv, .rover:
            let pitch = Float((telemetry["pitch"]?.doubleValue ?? 0) * .pi / 180.0)
            let roll = Float((telemetry["roll"]?.doubleValue ?? 0) * .pi / 180.0)
            let yaw = Float((telemetry["yaw"]?.doubleValue ?? 0) * .pi / 180.0)
            rootBodyNode.eulerAngles = SCNVector3(pitch, -yaw * 0.25, -roll)
            let alt = Float(telemetry["altitude"]?.doubleValue ?? 0)
            rootBodyNode.position.y = min(0.55, max(-0.22, alt * 0.035))
        default:
            break
        }

        // VTOL tilt pods MC <-> FW
        if modelType == .vtol, !vtolPodNodes.isEmpty {
            let isFW = telemetry["vtolState"]?.formatted(precision: 0).uppercased() == "FW"
            let angle: Float = isFW ? Float.pi / 2 : 0
            for pod in vtolPodNodes {
                pod.eulerAngles = SCNVector3(0, angle, 0)
            }
        }

        SCNTransaction.commit()
    }
}
