import SceneKit
import UIKit

/// Procedural SceneKit PBR 3D digital-twin builder supporting all 12 robotics & PX4 airframe classes.
/// Every controllable joint node is registered in `jointNodes` for real-time telemetry sync,
/// interactive touch hit-testing, lock highlighting, and direct/IK manipulation.
public final class Robot3DSceneRig {
    public let scene: SCNScene
    public let modelType: Model3DType
    public let rootBodyNode: SCNNode
    public let cameraNode: SCNNode
    public var jointNodes: [String: SCNNode] = [:]
    public var jointAxes: [String: SIMD3<Float>] = [:]
    public var jointSpheres: [String: SCNNode] = [:]
    public var gripperLeftNode: SCNNode?
    public var gripperRightNode: SCNNode?
    public var vtolPodNodes: [SCNNode] = []
    public var spinningRotorNodes: [SCNNode] = []
    public var uuvLightNode: SCNNode?

    public init(modelType: Model3DType) {
        self.modelType = modelType
        self.scene = SCNScene()
        self.rootBodyNode = SCNNode()
        self.cameraNode = SCNNode()

        setupEnvironment()
        scene.rootNode.addChildNode(rootBodyNode)
        buildModel(for: modelType)
    }

    // MARK: - Materials

    private func metalMat(_ color: UIColor, metalness: CGFloat = 0.65, roughness: CGFloat = 0.28, emission: UIColor? = nil) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = metalness
        m.roughness.contents = roughness
        if let emission {
            m.emission.contents = emission
        }
        return m
    }

    private var darkChassisMat: SCNMaterial { metalMat(UIColor(red: 0.13, green: 0.16, blue: 0.22, alpha: 1), metalness: 0.55, roughness: 0.38) }
    private var titaniumMat: SCNMaterial { metalMat(UIColor(red: 0.80, green: 0.84, blue: 0.90, alpha: 1), metalness: 0.78, roughness: 0.24) }
    private var nvidiaGreenMat: SCNMaterial { metalMat(UIColor(red: 0.46, green: 0.73, blue: 0.0, alpha: 1), metalness: 0.35, roughness: 0.32) }
    private var accentCyanMat: SCNMaterial { metalMat(UIColor(red: 0.05, green: 0.65, blue: 0.91, alpha: 1), metalness: 0.35, roughness: 0.25, emission: UIColor(red: 0.03, green: 0.28, blue: 0.42, alpha: 1)) }
    private var accentOrangeMat: SCNMaterial { metalMat(UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1), metalness: 0.3, roughness: 0.3, emission: UIColor(red: 0.35, green: 0.18, blue: 0.0, alpha: 1)) }
    private var redTipMat: SCNMaterial { metalMat(UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1), metalness: 0.2, roughness: 0.35, emission: UIColor(red: 0.35, green: 0.05, blue: 0.05, alpha: 1)) }

    private func setupEnvironment() {
        scene.background.contents = UIColor(red: 0.045, green: 0.068, blue: 0.115, alpha: 1.0)

        // Camera
        let cam = SCNCamera()
        cam.zNear = 0.05
        cam.zFar = 100
        cam.fieldOfView = 42
        cameraNode.camera = cam
        resetCamera()
        scene.rootNode.addChildNode(cameraNode)

        // Studio three-point lighting
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 420
        ambient.light?.color = UIColor(red: 0.72, green: 0.82, blue: 0.96, alpha: 1)
        scene.rootNode.addChildNode(ambient)

        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .directional
        keyLight.light?.intensity = 1050
        keyLight.light?.color = UIColor.white
        keyLight.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 4, 0)
        scene.rootNode.addChildNode(keyLight)

        let rimLight = SCNNode()
        rimLight.light = SCNLight()
        rimLight.light?.type = .directional
        rimLight.light?.intensity = 650
        rimLight.light?.color = UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1)
        rimLight.eulerAngles = SCNVector3(-Float.pi / 6, -3 * Float.pi / 4, 0)
        scene.rootNode.addChildNode(rimLight)

        // Precision calibration floor grid
        let floorNode = buildGridFloor()
        floorNode.position = SCNVector3(0, -0.02, 0)
        scene.rootNode.addChildNode(floorNode)
    }

    public func resetCamera() {
        switch modelType {
        case .arm6, .arm7:
            cameraNode.position = SCNVector3(0.0, 1.35, 2.75)
            cameraNode.look(at: SCNVector3(0, 0.85, 0))
        case .humanoid:
            cameraNode.position = SCNVector3(0.35, 1.35, 3.1)
            cameraNode.look(at: SCNVector3(0, 0.95, 0))
        case .quadruped:
            cameraNode.position = SCNVector3(1.55, 1.05, 1.95)
            cameraNode.look(at: SCNVector3(0, 0.45, 0))
        case .hand:
            cameraNode.position = SCNVector3(0.15, 0.85, 1.75)
            cameraNode.look(at: SCNVector3(0, 0.45, 0))
        default:
            cameraNode.position = SCNVector3(1.5, 1.15, 2.05)
            cameraNode.look(at: SCNVector3(0, 0.45, 0))
        }
    }

    private func buildGridFloor() -> SCNNode {
        let holder = SCNNode()
        let plane = SCNPlane(width: 6.0, height: 6.0)
        let mat = SCNMaterial()
        mat.diffuse.contents = makeGridImage()
        mat.isDoubleSided = true
        mat.transparency = 0.65
        plane.materials = [mat]
        let n = SCNNode(geometry: plane)
        n.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        holder.addChildNode(n)
        return holder
    }

    private func makeGridImage() -> UIImage {
        let size: CGFloat = 512
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { ctx in
            UIColor(red: 0.05, green: 0.08, blue: 0.14, alpha: 0.9).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

            let step: CGFloat = 32
            UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 0.22).setStroke()
            let path = UIBezierPath()
            path.lineWidth = 1.2
            var p: CGFloat = 0
            while p <= size {
                path.move(to: CGPoint(x: p, y: 0))
                path.addLine(to: CGPoint(x: p, y: size))
                path.move(to: CGPoint(x: 0, y: p))
                path.addLine(to: CGPoint(x: size, y: p))
                p += step
            }
            path.stroke()

            // Center axes
            UIColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 0.45).setStroke()
            let axis = UIBezierPath()
            axis.lineWidth = 2.5
            axis.move(to: CGPoint(x: size / 2, y: 0))
            axis.addLine(to: CGPoint(x: size / 2, y: size))
            axis.move(to: CGPoint(x: 0, y: size / 2))
            axis.addLine(to: CGPoint(x: size, y: size / 2))
            axis.stroke()
        }
    }

    private func registerJoint(id: String, node: SCNNode, axis: SIMD3<Float>, sphereRadius: CGFloat = 0.085) -> SCNNode {
        node.name = "joint:\(id)"
        jointNodes[id] = node
        jointAxes[id] = axis

        let sphere = SCNSphere(radius: sphereRadius)
        sphere.materials = [accentCyanMat]
        let sphereNode = SCNNode(geometry: sphere)
        sphereNode.name = "joint:\(id)"
        node.addChildNode(sphereNode)
        jointSpheres[id] = sphereNode
        return node
    }

    private func addCylinderLink(to parent: SCNNode, length: CGFloat, radius: CGFloat, material: SCNMaterial, jointTag: String? = nil) {
        let cyl = SCNCylinder(radius: radius, height: length)
        cyl.materials = [material]
        let n = SCNNode(geometry: cyl)
        n.position = SCNVector3(0, Float(length / 2), 0)
        if let jointTag { n.name = "joint:\(jointTag)" }
        parent.addChildNode(n)
    }

    // MARK: - Model Dispatch

    private func buildModel(for type: Model3DType) {
        switch type {
        case .arm7: buildRoboticArm(isSevenDOF: true)
        case .arm6: buildRoboticArm(isSevenDOF: false)
        case .humanoid: buildHumanoid()
        case .quadruped: buildQuadruped()
        case .hand: buildDexterousHand()
        case .rover: buildRover()
        case .multicopter: buildMulticopter()
        case .fixedWing: buildFixedWing()
        case .vtol: buildVTOL()
        case .helicopter: buildHelicopter()
        case .usv: buildUSVBoat()
        case .uuv: buildUUVSubmarine()
        }
    }

    // MARK: - 1. 6/7-DOF Robotic Arm (Franka Panda / UR10)

    private func buildRoboticArm(isSevenDOF: Bool) {
        // Pedestal base
        let pedestal = SCNCylinder(radius: 0.24, height: 0.14)
        pedestal.materials = [darkChassisMat]
        let baseNode = SCNNode(geometry: pedestal)
        baseNode.position = SCNVector3(0, 0.07, 0)
        rootBodyNode.addChildNode(baseNode)

        let axes: [SIMD3<Float>] = [
            SIMD3<Float>(0, 1, 0),
            SIMD3<Float>(0, 0, 1),
            isSevenDOF ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(0, 0, 1),
            SIMD3<Float>(0, 0, 1),
            SIMD3<Float>(0, 1, 0),
            SIMD3<Float>(0, 0, 1),
            SIMD3<Float>(0, 1, 0)
        ]
        let lengths: [CGFloat] = [
            0.34, 0.52, isSevenDOF ? 0.32 : 0.46, 0.38, 0.24, 0.18, 0.14
        ]
        let radii: [CGFloat] = [0.09, 0.075, 0.068, 0.06, 0.052, 0.048, 0.042]
        let count = isSevenDOF ? 7 : 6

        var parent: SCNNode = rootBodyNode
        var nextY: Float = 0.14

        for i in 0..<count {
            let jID = "j\(i + 1)"
            let holder = SCNNode()
            holder.position = SCNVector3(0, nextY, 0)
            parent.addChildNode(holder)

            let jNode = registerJoint(id: jID, node: holder, axis: axes[i], sphereRadius: radii[i] * 1.28)
            addCylinderLink(to: jNode, length: lengths[i], radius: radii[i], material: i % 2 == 0 ? titaniumMat : darkChassisMat, jointTag: jID)
            parent = jNode
            nextY = Float(lengths[i])
        }

        // Parallel gripper flange at end effector
        let palm = SCNBox(width: 0.24, height: 0.05, length: 0.08, chamferRadius: 0.01)
        palm.materials = [darkChassisMat]
        let palmNode = SCNNode(geometry: palm)
        palmNode.position = SCNVector3(0, nextY + 0.025, 0)
        palmNode.name = "endeffector"
        parent.addChildNode(palmNode)

        let fingerGeo = SCNBox(width: 0.032, height: 0.16, length: 0.04, chamferRadius: 0.008)
        fingerGeo.materials = [nvidiaGreenMat]
        let fL = SCNNode(geometry: fingerGeo)
        fL.position = SCNVector3(-0.07, 0.09, 0)
        fL.name = "endeffector"
        palmNode.addChildNode(fL)
        gripperLeftNode = fL

        let fR = SCNNode(geometry: fingerGeo)
        fR.position = SCNVector3(0.07, 0.09, 0)
        fR.name = "endeffector"
        palmNode.addChildNode(fR)
        gripperRightNode = fR
    }

    // MARK: - 2. Full-Body Humanoid (GR00T / Unitree G1 & H1)

    private func buildHumanoid() {
        let pelvis = SCNBox(width: 0.34, height: 0.14, length: 0.20, chamferRadius: 0.04)
        pelvis.materials = [darkChassisMat]
        let pelvisNode = SCNNode(geometry: pelvis)
        pelvisNode.position = SCNVector3(0, 0.96, 0)
        rootBodyNode.addChildNode(pelvisNode)

        // Waist -> Torso -> Head
        let waistYaw = registerJoint(id: "waist_yaw", node: SCNNode(), axis: SIMD3<Float>(0, 1, 0), sphereRadius: 0.065)
        waistYaw.position = SCNVector3(0, 0.10, 0)
        pelvisNode.addChildNode(waistYaw)

        let waistPitch = registerJoint(id: "waist_pitch", node: SCNNode(), axis: SIMD3<Float>(1, 0, 0), sphereRadius: 0.055)
        waistPitch.position = SCNVector3(0, 0.08, 0)
        waistYaw.addChildNode(waistPitch)

        let torso = SCNBox(width: 0.40, height: 0.42, length: 0.22, chamferRadius: 0.05)
        torso.materials = [titaniumMat]
        let torsoNode = SCNNode(geometry: torso)
        torsoNode.position = SCNVector3(0, 0.23, 0)
        waistPitch.addChildNode(torsoNode)

        let head = SCNBox(width: 0.19, height: 0.21, length: 0.19, chamferRadius: 0.05)
        head.materials = [darkChassisMat]
        let headNode = SCNNode(geometry: head)
        headNode.position = SCNVector3(0, 0.56, 0)
        waistPitch.addChildNode(headNode)

        let visor = SCNBox(width: 0.15, height: 0.055, length: 0.03, chamferRadius: 0.015)
        visor.materials = [accentCyanMat]
        let visorNode = SCNNode(geometry: visor)
        visorNode.position = SCNVector3(0, 0.01, 0.09)
        headNode.addChildNode(visorNode)

        // Arms (Left & Right)
        for side in [-1.0 as Float, 1.0 as Float] {
            let prefix = side < 0 ? "l" : "r"
            let shPitch = registerJoint(id: "\(prefix)_sh_pitch", node: SCNNode(), axis: SIMD3<Float>(1, 0, 0), sphereRadius: 0.06)
            shPitch.position = SCNVector3(side * 0.26, 0.38, 0)
            waistPitch.addChildNode(shPitch)

            let shRoll = registerJoint(id: "\(prefix)_sh_roll", node: SCNNode(), axis: SIMD3<Float>(0, 0, 1), sphereRadius: 0.05)
            shPitch.addChildNode(shRoll)

            let upperArm = SCNCylinder(radius: 0.045, height: 0.30)
            upperArm.materials = [darkChassisMat]
            let uaNode = SCNNode(geometry: upperArm)
            uaNode.position = SCNVector3(0, -0.15, 0)
            shRoll.addChildNode(uaNode)

            let elbow = registerJoint(id: "\(prefix)_elbow", node: SCNNode(), axis: SIMD3<Float>(1, 0, 0), sphereRadius: 0.05)
            elbow.position = SCNVector3(0, -0.30, 0)
            shRoll.addChildNode(elbow)

            let forearm = SCNCylinder(radius: 0.038, height: 0.28)
            forearm.materials = [titaniumMat]
            let faNode = SCNNode(geometry: forearm)
            faNode.position = SCNVector3(0, -0.14, 0)
            elbow.addChildNode(faNode)
        }

        // Legs (Left & Right)
        for side in [-1.0 as Float, 1.0 as Float] {
            let prefix = side < 0 ? "l" : "r"
            let hipPitch = registerJoint(id: "\(prefix)_hip_pitch", node: SCNNode(), axis: SIMD3<Float>(1, 0, 0), sphereRadius: 0.065)
            hipPitch.position = SCNVector3(side * 0.12, -0.08, 0)
            pelvisNode.addChildNode(hipPitch)

            let hipRoll = registerJoint(id: "\(prefix)_hip_roll", node: SCNNode(), axis: SIMD3<Float>(0, 0, 1), sphereRadius: 0.052)
            hipPitch.addChildNode(hipRoll)

            let thigh = SCNCylinder(radius: 0.055, height: 0.42)
            thigh.materials = [titaniumMat]
            let tNode = SCNNode(geometry: thigh)
            tNode.position = SCNVector3(0, -0.21, 0)
            hipRoll.addChildNode(tNode)

            let knee = registerJoint(id: "\(prefix)_knee", node: SCNNode(), axis: SIMD3<Float>(1, 0, 0), sphereRadius: 0.055)
            knee.position = SCNVector3(0, -0.42, 0)
            hipRoll.addChildNode(knee)

            let shin = SCNCylinder(radius: 0.045, height: 0.40)
            shin.materials = [darkChassisMat]
            let sNode = SCNNode(geometry: shin)
            sNode.position = SCNVector3(0, -0.20, 0)
            knee.addChildNode(sNode)

            let ankle = registerJoint(id: "\(prefix)_ankle_pitch", node: SCNNode(), axis: SIMD3<Float>(1, 0, 0), sphereRadius: 0.045)
            ankle.position = SCNVector3(0, -0.40, 0)
            knee.addChildNode(ankle)

            let foot = SCNBox(width: 0.10, height: 0.05, length: 0.22, chamferRadius: 0.015)
            foot.materials = [titaniumMat]
            let footNode = SCNNode(geometry: foot)
            footNode.position = SCNVector3(0, -0.025, 0.04)
            ankle.addChildNode(footNode)
        }
    }

    // MARK: - 3. 12-DOF Quadruped (ANYmal-C / Go2 / Spot)

    private func buildQuadruped() {
        let body = SCNBox(width: 0.42, height: 0.16, length: 0.86, chamferRadius: 0.04)
        body.materials = [darkChassisMat]
        let bodyNode = SCNNode(geometry: body)
        bodyNode.position = SCNVector3(0, 0.56, 0)
        rootBodyNode.addChildNode(bodyNode)

        // Front LiDAR dome
        let lidar = SCNCylinder(radius: 0.07, height: 0.08)
        lidar.materials = [nvidiaGreenMat]
        let lidarNode = SCNNode(geometry: lidar)
        lidarNode.position = SCNVector3(0, 0.11, 0.34)
        bodyNode.addChildNode(lidarNode)

        let legs: [(String, Float, Float)] = [
            ("lf", -0.23,  0.34),
            ("rf",  0.23,  0.34),
            ("lh", -0.23, -0.34),
            ("rh",  0.23, -0.34)
        ]

        for (prefix, xOff, zOff) in legs {
            let haa = registerJoint(id: "\(prefix)_haa", node: SCNNode(), axis: SIMD3<Float>(0, 0, 1), sphereRadius: 0.055)
            haa.position = SCNVector3(xOff, -0.02, zOff)
            bodyNode.addChildNode(haa)

            let hfe = registerJoint(id: "\(prefix)_hfe", node: SCNNode(), axis: SIMD3<Float>(1, 0, 0), sphereRadius: 0.052)
            hfe.position = SCNVector3(xOff > 0 ? 0.06 : -0.06, 0, 0)
            haa.addChildNode(hfe)

            let thigh = SCNCylinder(radius: 0.036, height: 0.28)
            thigh.materials = [titaniumMat]
            let tNode = SCNNode(geometry: thigh)
            tNode.position = SCNVector3(0, -0.14, 0)
            hfe.addChildNode(tNode)

            let kfe = registerJoint(id: "\(prefix)_kfe", node: SCNNode(), axis: SIMD3<Float>(1, 0, 0), sphereRadius: 0.045)
            kfe.position = SCNVector3(0, -0.28, 0)
            hfe.addChildNode(kfe)

            let shin = SCNCylinder(radius: 0.028, height: 0.28)
            shin.materials = [darkChassisMat]
            let sNode = SCNNode(geometry: shin)
            sNode.position = SCNVector3(0, -0.14, 0)
            kfe.addChildNode(sNode)

            let paw = SCNSphere(radius: 0.038)
            paw.materials = [accentOrangeMat]
            let pawNode = SCNNode(geometry: paw)
            pawNode.position = SCNVector3(0, -0.28, 0)
            kfe.addChildNode(pawNode)
        }
    }

    // MARK: - 4. Dexterous Hand (Shadow / Allegro)

    private func buildDexterousHand() {
        let palm = SCNBox(width: 0.44, height: 0.46, length: 0.11, chamferRadius: 0.04)
        palm.materials = [darkChassisMat]
        let palmNode = SCNNode(geometry: palm)
        palmNode.position = SCNVector3(0, 0.26, 0)
        rootBodyNode.addChildNode(palmNode)

        // Thumb (j1 abduction + j2 flexion)
        let thumbAbd = registerJoint(id: "j1", node: SCNNode(), axis: SIMD3<Float>(0, 1, 0), sphereRadius: 0.045)
        thumbAbd.position = SCNVector3(-0.24, 0.02, 0.04)
        palmNode.addChildNode(thumbAbd)

        let thumbFlex = registerJoint(id: "j2", node: SCNNode(), axis: SIMD3<Float>(0, 0, 1), sphereRadius: 0.04)
        thumbAbd.addChildNode(thumbFlex)
        addCylinderLink(to: thumbFlex, length: 0.26, radius: 0.036, material: titaniumMat, jointTag: "j2")

        // 4 fingers: j3..j6
        let xs: [Float] = [-0.15, -0.05, 0.05, 0.15]
        let lens: [CGFloat] = [0.34, 0.38, 0.35, 0.28]
        for i in 0..<4 {
            let jID = "j\(i + 3)"
            let fBase = registerJoint(id: jID, node: SCNNode(), axis: SIMD3<Float>(1, 0, 0), sphereRadius: 0.042)
            fBase.position = SCNVector3(xs[i], 0.24, 0)
            palmNode.addChildNode(fBase)
            addCylinderLink(to: fBase, length: lens[i], radius: 0.032, material: i % 2 == 0 ? titaniumMat : nvidiaGreenMat, jointTag: jID)
        }
    }

    // MARK: - 5. Rover / Nova Carter AMR

    private func buildRover() {
        let deck = SCNBox(width: 0.62, height: 0.22, length: 0.78, chamferRadius: 0.05)
        deck.materials = [darkChassisMat]
        let deckNode = SCNNode(geometry: deck)
        deckNode.position = SCNVector3(0, 0.26, 0)
        rootBodyNode.addChildNode(deckNode)

        let topPlate = SCNBox(width: 0.50, height: 0.06, length: 0.56, chamferRadius: 0.02)
        topPlate.materials = [titaniumMat]
        let topNode = SCNNode(geometry: topPlate)
        topNode.position = SCNVector3(0, 0.13, -0.04)
        deckNode.addChildNode(topNode)

        let lidar = SCNCylinder(radius: 0.09, height: 0.11)
        lidar.materials = [nvidiaGreenMat]
        let lidarNode = SCNNode(geometry: lidar)
        lidarNode.position = SCNVector3(0, 0.21, 0.18)
        deckNode.addChildNode(lidarNode)

        let wheelPos: [(Float, Float)] = [(-0.34, 0.24), (0.34, 0.24), (-0.34, -0.24), (0.34, -0.24)]
        for (wx, wz) in wheelPos {
            let wheel = SCNCylinder(radius: 0.15, height: 0.09)
            wheel.materials = [metalMat(UIColor(white: 0.12, alpha: 1), metalness: 0.2, roughness: 0.8)]
            let wn = SCNNode(geometry: wheel)
            wn.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
            wn.position = SCNVector3(wx, -0.10, wz)
            deckNode.addChildNode(wn)
        }
    }

    // MARK: - 6. PX4 Multicopter (X-Frame Quadcopter)

    private func buildMulticopter() {
        let hub = SCNBox(width: 0.30, height: 0.11, length: 0.34, chamferRadius: 0.03)
        hub.materials = [darkChassisMat]
        let hubNode = SCNNode(geometry: hub)
        hubNode.position = SCNVector3(0, 0.45, 0)
        rootBodyNode.addChildNode(hubNode)

        // Nose heading LED
        let nose = SCNSphere(radius: 0.045)
        nose.materials = [redTipMat]
        let noseNode = SCNNode(geometry: nose)
        noseNode.position = SCNVector3(0, 0.02, 0.18)
        hubNode.addChildNode(noseNode)

        for deg in [45.0, 135.0, 225.0, 315.0] {
            let rad = Float(deg * .pi / 180.0)
            let arm = SCNBox(width: 0.045, height: 0.035, length: 0.56, chamferRadius: 0.01)
            arm.materials = [titaniumMat]
            let armNode = SCNNode(geometry: arm)
            armNode.position = SCNVector3(sin(rad) * 0.28, 0, cos(rad) * 0.28)
            armNode.eulerAngles = SCNVector3(0, rad, 0)
            hubNode.addChildNode(armNode)

            let rotor = makeRotorDisc(radius: 0.22, tint: deg < 180 ? redTipMat : accentCyanMat)
            rotor.position = SCNVector3(sin(rad) * 0.52, 0.05, cos(rad) * 0.52)
            hubNode.addChildNode(rotor)
            spinningRotorNodes.append(rotor)
        }
        startRotorSpinAnimation()
    }

    // MARK: - 7. PX4 Fixed-Wing

    private func buildFixedWing() {
        let fuse = SCNCapsule(capRadius: 0.09, height: 1.25)
        fuse.materials = [titaniumMat]
        let fuseNode = SCNNode(geometry: fuse)
        fuseNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        fuseNode.position = SCNVector3(0, 0.48, 0)
        rootBodyNode.addChildNode(fuseNode)

        // Main wing
        let wing = SCNBox(width: 1.65, height: 0.03, length: 0.26, chamferRadius: 0.012)
        wing.materials = [darkChassisMat]
        let wingNode = SCNNode(geometry: wing)
        wingNode.position = SCNVector3(0, 0.49, 0.08)
        rootBodyNode.addChildNode(wingNode)

        // Tailplane & Rudder
        let hTail = SCNBox(width: 0.56, height: 0.025, length: 0.14, chamferRadius: 0.01)
        hTail.materials = [accentCyanMat]
        let hTailNode = SCNNode(geometry: hTail)
        hTailNode.position = SCNVector3(0, 0.50, -0.52)
        rootBodyNode.addChildNode(hTailNode)

        let vTail = SCNBox(width: 0.025, height: 0.28, length: 0.18, chamferRadius: 0.01)
        vTail.materials = [redTipMat]
        let vTailNode = SCNNode(geometry: vTail)
        vTailNode.position = SCNVector3(0, 0.62, -0.52)
        rootBodyNode.addChildNode(vTailNode)

        let prop = makeRotorDisc(radius: 0.18, tint: accentOrangeMat)
        prop.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        prop.position = SCNVector3(0, 0.48, 0.64)
        rootBodyNode.addChildNode(prop)
        spinningRotorNodes.append(prop)
        startRotorSpinAnimation()
    }

    // MARK: - 8. PX4 VTOL / Tiltrotor

    private func buildVTOL() {
        buildFixedWing()
        vtolPodNodes.removeAll()
        let podPositions: [(Float, Float)] = [(-0.46, 0.32), (0.46, 0.32), (-0.46, -0.18), (0.46, -0.18)]
        for (px, pz) in podPositions {
            let boom = SCNBox(width: 0.035, height: 0.035, length: 0.56, chamferRadius: 0.008)
            boom.materials = [titaniumMat]
            let boomNode = SCNNode(geometry: boom)
            boomNode.position = SCNVector3(px, 0.48, 0.08)
            rootBodyNode.addChildNode(boomNode)

            let pod = SCNNode()
            pod.position = SCNVector3(px, 0.52, pz)
            let rotor = makeRotorDisc(radius: 0.17, tint: accentCyanMat)
            pod.addChildNode(rotor)
            rootBodyNode.addChildNode(pod)
            vtolPodNodes.append(pod)
            spinningRotorNodes.append(rotor)
        }
        startRotorSpinAnimation()
    }

    // MARK: - 9. PX4 Helicopter

    private func buildHelicopter() {
        let cabin = SCNBox(width: 0.28, height: 0.24, length: 0.52, chamferRadius: 0.08)
        cabin.materials = [darkChassisMat]
        let cabinNode = SCNNode(geometry: cabin)
        cabinNode.position = SCNVector3(0, 0.42, 0.12)
        rootBodyNode.addChildNode(cabinNode)

        let boom = SCNCylinder(radius: 0.032, height: 0.78)
        boom.materials = [titaniumMat]
        let boomNode = SCNNode(geometry: boom)
        boomNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        boomNode.position = SCNVector3(0, 0.46, -0.44)
        rootBodyNode.addChildNode(boomNode)

        let mainRotor = makeRotorDisc(radius: 0.68, tint: accentCyanMat)
        mainRotor.position = SCNVector3(0, 0.64, 0.10)
        rootBodyNode.addChildNode(mainRotor)
        spinningRotorNodes.append(mainRotor)

        let tailRotor = makeRotorDisc(radius: 0.14, tint: redTipMat)
        tailRotor.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        tailRotor.position = SCNVector3(0.06, 0.48, -0.82)
        rootBodyNode.addChildNode(tailRotor)
        spinningRotorNodes.append(tailRotor)
        startRotorSpinAnimation()
    }

    // MARK: - 10. PX4 USV Boat

    private func buildUSVBoat() {
        for side in [-0.26 as Float, 0.26 as Float] {
            let hull = SCNCapsule(capRadius: 0.085, height: 1.15)
            hull.materials = [titaniumMat]
            let hn = SCNNode(geometry: hull)
            hn.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            hn.position = SCNVector3(side, 0.24, 0)
            rootBodyNode.addChildNode(hn)
        }
        let bridge = SCNBox(width: 0.62, height: 0.14, length: 0.58, chamferRadius: 0.04)
        bridge.materials = [darkChassisMat]
        let bn = SCNNode(geometry: bridge)
        bn.position = SCNVector3(0, 0.36, 0.02)
        rootBodyNode.addChildNode(bn)

        let mast = SCNCylinder(radius: 0.025, height: 0.26)
        mast.materials = [accentCyanMat]
        let mn = SCNNode(geometry: mast)
        mn.position = SCNVector3(0, 0.52, -0.05)
        rootBodyNode.addChildNode(mn)
    }

    // MARK: - 11. PX4 UUV / BlueROV2 Submarine

    private func buildUUVSubmarine() {
        let frame = SCNBox(width: 0.56, height: 0.34, length: 0.68, chamferRadius: 0.04)
        frame.materials = [metalMat(UIColor(red: 0.04, green: 0.45, blue: 0.85, alpha: 1), metalness: 0.4, roughness: 0.3)]
        let frameNode = SCNNode(geometry: frame)
        frameNode.position = SCNVector3(0, 0.42, 0)
        rootBodyNode.addChildNode(frameNode)

        let tube = SCNCylinder(radius: 0.11, height: 0.56)
        tube.materials = [darkChassisMat]
        let tubeNode = SCNNode(geometry: tube)
        tubeNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        tubeNode.position = SCNVector3(0, 0.44, 0)
        rootBodyNode.addChildNode(tubeNode)

        let dome = SCNSphere(radius: 0.11)
        let domeMat = metalMat(UIColor(red: 0.55, green: 0.88, blue: 1.0, alpha: 0.72), metalness: 0.1, roughness: 0.1)
        dome.materials = [domeMat]
        let domeNode = SCNNode(geometry: dome)
        domeNode.position = SCNVector3(0, 0.44, 0.28)
        rootBodyNode.addChildNode(domeNode)

        // Subsea LED headlight
        let lamp = SCNNode()
        lamp.light = SCNLight()
        lamp.light?.type = .omni
        lamp.light?.intensity = 300
        lamp.light?.color = UIColor(red: 0.75, green: 0.95, blue: 1.0, alpha: 1)
        lamp.position = SCNVector3(0, 0.50, 0.42)
        rootBodyNode.addChildNode(lamp)
        uuvLightNode = lamp
    }

    private func makeRotorDisc(radius: CGFloat, tint: SCNMaterial) -> SCNNode {
        let disc = SCNCylinder(radius: radius, height: 0.012)
        let m = SCNMaterial()
        m.diffuse.contents = tint.diffuse.contents
        m.transparency = 0.36
        disc.materials = [m]
        let discNode = SCNNode(geometry: disc)

        let blade = SCNBox(width: radius * 1.9, height: 0.014, length: 0.032, chamferRadius: 0.005)
        blade.materials = [darkChassisMat]
        discNode.addChildNode(SCNNode(geometry: blade))
        return discNode
    }

    private func startRotorSpinAnimation() {
        let spin = SCNAction.repeatForever(SCNAction.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 0.16))
        for r in spinningRotorNodes {
            r.removeAllActions()
            r.runAction(spin)
        }
    }

    // MARK: - Live State & Highlight Updates (60fps Digital Twin Sync)

    public func applyTelemetryAndJoints(
        jointAngles: [String: Double],
        telemetry: [String: AnyValue],
        selectedJointID: String?,
        lockedJointIDs: Set<String>
    ) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.06

        // 1. Update every articulated joint
        for (id, node) in jointNodes {
            let deg = jointAngles[id] ?? telemetry[id]?.doubleValue ?? 0
            let rad = Float(deg * .pi / 180.0)
            let axis = jointAxes[id] ?? SIMD3<Float>(0, 1, 0)
            node.simdOrientation = simd_quatf(angle: rad, axis: axis)

            if let sphere = jointSpheres[id] {
                if lockedJointIDs.contains(id) {
                    sphere.geometry?.firstMaterial = accentOrangeMat
                    sphere.scale = SCNVector3(1.18, 1.18, 1.18)
                } else if selectedJointID == id {
                    sphere.geometry?.firstMaterial = nvidiaGreenMat
                    sphere.scale = SCNVector3(1.30, 1.30, 1.30)
                } else {
                    sphere.geometry?.firstMaterial = accentCyanMat
                    sphere.scale = SCNVector3(1.0, 1.0, 1.0)
                }
            }
        }

        // 2. Parallel gripper animation
        if let fL = gripperLeftNode, let fR = gripperRightNode {
            let gVal = telemetry["gripper"]?.doubleValue ?? 50
            let norm = Float(max(0, min(1, gVal / 100.0)))
            let offset: Float = 0.025 + norm * 0.075
            fL.position.x = -offset
            fR.position.x = offset
        }

        // 3. Body attitude sync for PX4 vehicles, Humanoid, Quadruped, Rover
        switch modelType {
        case .multicopter, .fixedWing, .vtol, .helicopter, .usv, .uuv, .rover:
            let pitch = Float((telemetry["pitch"]?.doubleValue ?? 0) * .pi / 180.0)
            let roll = Float((telemetry["roll"]?.doubleValue ?? 0) * .pi / 180.0)
            let yaw = Float((telemetry["yaw"]?.doubleValue ?? 0) * .pi / 180.0)
            rootBodyNode.eulerAngles = SCNVector3(pitch, -yaw * 0.25, -roll)
            let alt = Float(telemetry["altitude"]?.doubleValue ?? 0)
            rootBodyNode.position.y = min(0.65, max(-0.25, alt * 0.04))
        default:
            break
        }

        // 4. VTOL tiltrotor pods MC (0°) <-> FW (90°)
        if modelType == .vtol, !vtolPodNodes.isEmpty {
            let isFW = telemetry["vtolState"]?.formatted(precision: 0).uppercased() == "FW"
            let angle: Float = isFW ? Float.pi / 2 : 0
            for pod in vtolPodNodes {
                pod.eulerAngles = SCNVector3(angle, 0, 0)
            }
        }

        SCNTransaction.commit()
    }
}
