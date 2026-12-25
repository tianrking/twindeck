import Foundation

public enum HubSourceKind: String, Codable, Equatable, Sendable {
    case curated
    case huggingFace = "huggingface"
    case github
    case customURL = "custom_url"

    public var badgeText: String {
        switch self {
        case .curated: return L10n.bi("精选直连", "Verified Direct")
        case .huggingFace: return "HuggingFace"
        case .github: return "GitHub"
        case .customURL: return L10n.bi("自定义源", "Custom Source")
        }
    }
}

public enum HubRepoType: String, Codable, Equatable, Sendable {
    case github
    case hfModel = "models"
    case hfDataset = "datasets"
    case directURL = "direct"
}

public struct HubRobotEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var organization: String
    public var category: String
    public var summary: String
    public var sourceKind: HubSourceKind
    public var repoType: HubRepoType
    /// e.g. "TheRobotStudio/SO-ARM100" or "nvidia/GR00T-N1.5-3B"
    public var repoID: String
    public var branch: String
    /// Relative path inside repo (optional for dynamic search results — auto-discovered from repo tree)
    public var urdfPath: String?
    /// Direct URL for `.urdf`, `.tdpkg`, or `.blepkg`
    public var directURL: String?
    public var dofHint: String
    public var estimatedSizeMB: Double
    public var starsOrDownloads: Int?
    public var tags: [String]
    public var isUserAdded: Bool

    public init(
        id: String,
        name: String,
        organization: String,
        category: String,
        summary: String,
        sourceKind: HubSourceKind,
        repoType: HubRepoType,
        repoID: String,
        branch: String = "main",
        urdfPath: String? = nil,
        directURL: String? = nil,
        dofHint: String = "多轴 URDF",
        estimatedSizeMB: Double = 2.0,
        starsOrDownloads: Int? = nil,
        tags: [String] = [],
        isUserAdded: Bool = false
    ) {
        self.id = id
        self.name = name
        self.organization = organization
        self.category = category
        self.summary = summary
        self.sourceKind = sourceKind
        self.repoType = repoType
        self.repoID = repoID
        self.branch = branch
        self.urdfPath = urdfPath
        self.directURL = directURL
        self.dofHint = dofHint
        self.estimatedSizeMB = estimatedSizeMB
        self.starsOrDownloads = starsOrDownloads
        self.tags = tags
        self.isUserAdded = isUserAdded
    }

    public var localProfileID: String {
        let safe = id
            .lowercased()
            .replacingOccurrences(of: "/", with: ".")
            .replacingOccurrences(of: " ", with: "-")
        return "eu.w0x7ce.hub.\(safe)"
    }

    public var localizedSummary: String {
        if L10n.isChinese { return summary }
        if repoType == .github {
            let pathText = urdfPath.map { " · \($0)" } ?? ""
            return "Verified open-source URDF + STL/OBJ robot (\(repoID)\(pathText)). Ready for offline 3D digital twin & BLE control."
        }
        if repoType == .hfModel || repoType == .hfDataset {
            return "HuggingFace \(repoType == .hfDataset ? "embodied dataset" : "robotics model") (\(repoID)) paired with interactive 3D digital twin & BLE teach-pendant."
        }
        return summary
    }

    public var localizedDOFHint: String {
        if L10n.isChinese { return dofHint }
        let s = dofHint
        if s.contains("工业与协作机械臂") || s.contains("机械臂") { return "Articulated Arm" }
        if s.contains("人形") || s.contains("移动操作") { return "Humanoid / Mobile" }
        if s.contains("四足") || s.contains("足式") || s.contains("轮足") { return "Quadruped / Legged" }
        if s.contains("灵巧手") || s.contains("夹爪") { return "Dexterous Hand" }
        if s.contains("载具") || s.contains("无人机") || s.contains("底盘") { return "Vehicle / Drone" }
        return s.replacingOccurrences(of: "夹爪", with: "Gripper").replacingOccurrences(of: "协作臂", with: "Arm")
    }
}

/// Verified, live-downloadable featured catalog covering HuggingFace LeRobot, NVIDIA Isaac Sim,
/// Unitree Robotics, AgileX, Booster, Kinova, Franka, Google DeepMind, and ANYbotics.
public enum HubFeaturedCatalog {
    public static let categories = ["全部", "机械臂", "人形机器人", "四足 / 轮足", "移动底盘 / 载具"]
    public static let registryCategories = ["全部", "工业与协作机械臂", "人形 / 移动操作", "四足 / 足式", "灵巧手 / 夹爪", "载具 / 无人机 / 底盘"]

    /// Loads the bundled 102-robot verified `robot-descriptions` official URDF registry (pinned commit SHAs -> zero rate limit via jsDelivr).
    public static func loadRobotDescriptionsRegistry() -> [HubRobotEntry] {
        guard let url = Bundle.main.url(forResource: "robot_descriptions_catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([HubRobotEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    /// Curated NVIDIA Isaac Sim / Isaac Lab & HuggingFace PhysicalAI-Robotics collection,
    /// pairing NVIDIA's ecosystem models with real downloadable open-source URDF + STL/OBJ twins.
    public static func nvidiaIsaacAndPhysicalAIEntries() -> [HubRobotEntry] {
        let physicalAI: [HubRobotEntry] = [
            HubRobotEntry(
                id: "nv-physicalai-groot-x",
                name: "NVIDIA PhysicalAI GR00T X-Embodiment",
                organization: "NVIDIA · PhysicalAI",
                category: "人形 / 移动操作",
                summary: "HuggingFace nvidia/PhysicalAI-Robotics-GR00T-X-Embodiment-Sim 跨本体仿真集，一键绑定人形全身 3D 数字孪生与实时控制",
                sourceKind: .huggingFace,
                repoType: .hfDataset,
                repoID: "nvidia/PhysicalAI-Robotics-GR00T-X-Embodiment-Sim",
                branch: "main",
                dofHint: "NVIDIA X-Embodiment",
                estimatedSizeMB: 3.0,
                tags: ["nvidia", "physicalai", "groot", "isaac", "humanoid", "huggingface"]
            ),
            HubRobotEntry(
                id: "nv-groot-n1-7",
                name: "NVIDIA GR00T N1.7-3B",
                organization: "NVIDIA · GR00T",
                category: "人形 / 移动操作",
                summary: "NVIDIA 最新 GR00T N1.7 通用人形具身基础模型（HuggingFace 官方仓库），自动绑定双足人形示教台",
                sourceKind: .huggingFace,
                repoType: .hfModel,
                repoID: "nvidia/GR00T-N1.7-3B",
                branch: "main",
                dofHint: "GR00T N1.7",
                estimatedSizeMB: 2.8,
                tags: ["nvidia", "groot", "n1.7", "humanoid", "huggingface"]
            ),
            HubRobotEntry(
                id: "nv-groot-n1-6",
                name: "NVIDIA GR00T N1.6-3B",
                organization: "NVIDIA · GR00T",
                category: "人形 / 移动操作",
                summary: "NVIDIA GR00T N1.6 开源人形 VLA 模型（nvidia/GR00T-N1.6-3B），一键加载全身关节 3D 孪生",
                sourceKind: .huggingFace,
                repoType: .hfModel,
                repoID: "nvidia/GR00T-N1.6-3B",
                branch: "main",
                dofHint: "GR00T N1.6",
                estimatedSizeMB: 2.8,
                tags: ["nvidia", "groot", "n1.6", "humanoid", "huggingface"]
            ),
            HubRobotEntry(
                id: "nv-physicalai-vomp",
                name: "NVIDIA PhysicalAI PhysicalAssets VoMP",
                organization: "NVIDIA · PhysicalAI",
                category: "工业与协作机械臂",
                summary: "HuggingFace nvidia/PhysicalAI-Robotics-PhysicalAssets-VoMP 物理资产与操作集，关联 Franka 7 轴协作臂控制",
                sourceKind: .huggingFace,
                repoType: .hfDataset,
                repoID: "nvidia/PhysicalAI-Robotics-PhysicalAssets-VoMP",
                branch: "main",
                dofHint: "NVIDIA Assets",
                estimatedSizeMB: 2.5,
                tags: ["nvidia", "physicalai", "vomp", "arm", "franka"]
            ),
            HubRobotEntry(
                id: "nv-physicalai-grail",
                name: "NVIDIA PhysicalAI Locomanipulation GRAIL",
                organization: "NVIDIA · PhysicalAI",
                category: "人形 / 移动操作",
                summary: "NVIDIA 移动操作基准集 nvidia/PhysicalAI-Robotics-Locomanipulation-GRAIL，适配全身移动抓取控制",
                sourceKind: .huggingFace,
                repoType: .hfDataset,
                repoID: "nvidia/PhysicalAI-Robotics-Locomanipulation-GRAIL",
                branch: "main",
                dofHint: "Locomanipulation",
                estimatedSizeMB: 2.8,
                tags: ["nvidia", "physicalai", "grail", "humanoid", "mobile"]
            ),
            HubRobotEntry(
                id: "nvidia-isaac-dd100",
                name: "NVIDIA Isaac Sim Clearpath DD100",
                organization: "NVIDIA · Isaac Sim",
                category: "载具 / 无人机 / 底盘",
                summary: "NVIDIA Omniverse Isaac Sim 官方 ROS2 Nav2 差速移动平台 URDF + 网格模型（jsDelivr 直连下载）",
                sourceKind: .curated,
                repoType: .github,
                repoID: "NVIDIA-Omniverse/IsaacSim-ros_workspaces",
                branch: "main",
                urdfPath: "jazzy_ws/src/navigation/isaacsim_clearpath_nav2/urdf/dd100.urdf",
                dofHint: "2WD AMR",
                estimatedSizeMB: 2.1,
                tags: ["nvidia", "isaac", "omniverse", "clearpath", "amr", "rover"]
            )
        ]

        // Pair with the Isaac Sim / Isaac Lab official benchmark robots from robot-descriptions (real URDF + STL!)
        let isaacLabIDs: Set<String> = [
            "rd-panda", "rd-iiwa7", "rd-iiwa14", "rd-yumi", "rd-baxter", "rd-gen2",
            "rd-anymal-b", "rd-anymal-c", "rd-anymal-d",
            "rd-go1", "rd-go2", "rd-a1", "rd-b2", "rd-h1", "rd-g1", "rd-z1",
            "rd-cassie", "rd-gr1", "rd-booster-t1", "rd-atlas-v4", "rd-talos", "rd-tiago",
            "rd-allegro-hand", "rd-leap-hand-v1", "rd-ability-hand",
            "rd-fetch", "rd-stretch", "rd-pr2", "rd-cf2", "rd-skydio-x2"
        ]
        let isaacURDFs = loadRobotDescriptionsRegistry().filter { isaacLabIDs.contains($0.id) }
        return physicalAI + isaacURDFs
    }

    public static func entries() -> [HubRobotEntry] {
        [
            // HuggingFace LeRobot Flagship Open-Source Arms
            HubRobotEntry(
                id: "lerobot-so101",
                name: "LeRobot SO-101 机械臂 (新版标定)",
                organization: "HuggingFace · LeRobot",
                category: "机械臂",
                summary: "HuggingFace LeRobot 社区最热门开源 6 轴舵机机械臂，含完整官方 URDF + STL 网格，下载即可 3D IK 示教与 BLE 同步",
                sourceKind: .huggingFace,
                repoType: .github,
                repoID: "TheRobotStudio/SO-ARM100",
                branch: "main",
                urdfPath: "Simulation/SO101/so101_new_calib.urdf",
                dofHint: "6-DOF + 夹爪",
                estimatedSizeMB: 3.2,
                tags: ["lerobot", "huggingface", "so101", "so-arm", "arm", "nvidia", "groot"]
            ),
            HubRobotEntry(
                id: "lerobot-so100",
                name: "LeRobot SO-100 开源桌面臂",
                organization: "HuggingFace · LeRobot",
                category: "机械臂",
                summary: "HuggingFace LeRobot 经典 SO-100 机械臂官方 URDF 与全套 STL 零件，适合低成本具身智能遥操作调试",
                sourceKind: .huggingFace,
                repoType: .github,
                repoID: "TheRobotStudio/SO-ARM100",
                branch: "main",
                urdfPath: "Simulation/SO100/so100.urdf",
                dofHint: "6-DOF",
                estimatedSizeMB: 2.8,
                tags: ["lerobot", "huggingface", "so100", "arm"]
            ),
            HubRobotEntry(
                id: "lerobot-so101-cam",
                name: "LeRobot SO-101 视觉相机版",
                organization: "HuggingFace · LeRobot",
                category: "机械臂",
                summary: "带腕部视觉相机支架的 SO-101 URDF 模型，适配 LeRobot / GR00T VLA 视觉抓取采集",
                sourceKind: .huggingFace,
                repoType: .github,
                repoID: "TheRobotStudio/SO-ARM100",
                branch: "main",
                urdfPath: "Simulation/SO101/so101_new_calib_camera.urdf",
                dofHint: "6-DOF + Cam",
                estimatedSizeMB: 3.4,
                tags: ["lerobot", "so101", "camera", "vla", "huggingface"]
            ),

            // AgileX Piper
            HubRobotEntry(
                id: "agilex-piper",
                name: "AgileX 松灵 Piper 6 轴轻量臂",
                organization: "AgileX Robotics",
                category: "机械臂",
                summary: "LeRobot / ALOHA / 具身采集高频使用的轻量级 6 轴协作机械臂，官方 URDF + 11 个精密 STL 网格",
                sourceKind: .curated,
                repoType: .github,
                repoID: "agilexrobotics/piper_ros",
                branch: "noetic",
                urdfPath: "src/piper_description/urdf/piper_description.urdf",
                dofHint: "6-DOF + 夹爪",
                estimatedSizeMB: 4.5,
                tags: ["agilex", "piper", "arm", "lerobot", "aloha"]
            ),

            // Booster T1 Humanoid
            HubRobotEntry(
                id: "booster-t1",
                name: "Booster T1 开源人形机器人",
                organization: "Booster Robotics",
                category: "人形机器人",
                summary: "RoboCup 冠军级开源双足人形机器人，支持 NVIDIA Isaac Lab 训练，官方 URDF + 全套 44 个 STL 网格",
                sourceKind: .curated,
                repoType: .github,
                repoID: "BoosterRobotics/booster_gym",
                branch: "main",
                urdfPath: "resources/T1/T1_serial.urdf",
                dofHint: "23-DOF 人形",
                estimatedSizeMB: 6.2,
                tags: ["booster", "t1", "humanoid", "nvidia", "isaac"]
            ),

            // NVIDIA Isaac Sim Clearpath DD100
            HubRobotEntry(
                id: "nvidia-isaac-dd100",
                name: "NVIDIA Isaac Sim Clearpath DD100",
                organization: "NVIDIA · Isaac Sim",
                category: "移动底盘 / 载具",
                summary: "NVIDIA Omniverse Isaac Sim 官方 ROS2 Nav2 示例差速移动平台 URDF + 网格模型",
                sourceKind: .curated,
                repoType: .github,
                repoID: "NVIDIA-Omniverse/IsaacSim-ros_workspaces",
                branch: "main",
                urdfPath: "jazzy_ws/src/navigation/isaacsim_clearpath_nav2/urdf/dd100.urdf",
                dofHint: "2WD AMR",
                estimatedSizeMB: 2.1,
                tags: ["nvidia", "isaac", "omniverse", "clearpath", "amr", "rover"]
            ),

            // Unitree Full Official URDF Fleet
            HubRobotEntry(
                id: "unitree-h1",
                name: "Unitree H1 全尺寸人形机器人",
                organization: "Unitree Robotics",
                category: "人形机器人",
                summary: "宇树科技全尺寸通用人形机器人 H1 官方 URDF + STL 网格（NVIDIA Isaac / GR00T 热门仿真本体）",
                sourceKind: .curated,
                repoType: .github,
                repoID: "unitreerobotics/unitree_ros",
                branch: "master",
                urdfPath: "robots/h1_description/urdf/h1.urdf",
                dofHint: "19-DOF 人形",
                estimatedSizeMB: 5.4,
                tags: ["unitree", "h1", "humanoid", "nvidia", "isaac", "groot"]
            ),
            HubRobotEntry(
                id: "unitree-h1-hand",
                name: "Unitree H1 灵巧手全身版",
                organization: "Unitree Robotics",
                category: "人形机器人",
                summary: "配备双侧灵巧手的 Unitree H1 完整全身 URDF，用于全身操作与双手抓取调试",
                sourceKind: .curated,
                repoType: .github,
                repoID: "unitreerobotics/unitree_ros",
                branch: "master",
                urdfPath: "robots/h1_description/urdf/h1_with_hand.urdf",
                dofHint: "30+ DOF",
                estimatedSizeMB: 6.8,
                tags: ["unitree", "h1", "hand", "humanoid", "groot"]
            ),
            HubRobotEntry(
                id: "unitree-b2",
                name: "Unitree B2 工业重载四足",
                organization: "Unitree Robotics",
                category: "四足 / 轮足",
                summary: "宇树工业级重载四足机器狗 B2 官方 URDF + STL 模型，支持 12 轴髋/大腿/小腿逐关节调控",
                sourceKind: .curated,
                repoType: .github,
                repoID: "unitreerobotics/unitree_ros",
                branch: "master",
                urdfPath: "robots/b2_description/urdf/b2_description.urdf",
                dofHint: "12-DOF 四足",
                estimatedSizeMB: 4.8,
                tags: ["unitree", "b2", "quadruped", "dog", "nvidia"]
            ),
            HubRobotEntry(
                id: "unitree-b2w",
                name: "Unitree B2-W 轮足复合机器人",
                organization: "Unitree Robotics",
                category: "四足 / 轮足",
                summary: "工业轮足混合形态 B2-W 官方 URDF，兼具 12 轴腿部关节与 4 轮驱动",
                sourceKind: .curated,
                repoType: .github,
                repoID: "unitreerobotics/unitree_ros",
                branch: "master",
                urdfPath: "robots/b2w_description/urdf/b2w_description.urdf",
                dofHint: "16-DOF 轮足",
                estimatedSizeMB: 5.2,
                tags: ["unitree", "b2w", "wheeled", "quadruped"]
            ),
            HubRobotEntry(
                id: "unitree-go2w",
                name: "Unitree Go2-W 轮足机器狗",
                organization: "Unitree Robotics",
                category: "四足 / 轮足",
                summary: "宇树 Go2 轮足升级版官方 URDF + 网格，支持高速轮行与腿部越障姿态调试",
                sourceKind: .curated,
                repoType: .github,
                repoID: "unitreerobotics/unitree_ros",
                branch: "master",
                urdfPath: "robots/go2w_description/urdf/go2w_description.urdf",
                dofHint: "16-DOF 轮足",
                estimatedSizeMB: 4.6,
                tags: ["unitree", "go2w", "go2", "wheeled", "quadruped"]
            ),
            HubRobotEntry(
                id: "unitree-a1",
                name: "Unitree A1 经典科研四足",
                organization: "Unitree Robotics",
                category: "四足 / 轮足",
                summary: "学术界强化学习（Isaac Gym / Legged Gym）最经典四足基准模型 A1 官方 URDF",
                sourceKind: .curated,
                repoType: .github,
                repoID: "unitreerobotics/unitree_ros",
                branch: "master",
                urdfPath: "robots/a1_description/urdf/a1.urdf",
                dofHint: "12-DOF 四足",
                estimatedSizeMB: 3.6,
                tags: ["unitree", "a1", "quadruped", "isaac", "rl"]
            ),
            HubRobotEntry(
                id: "unitree-go1",
                name: "Unitree Go1 仿生机器狗",
                organization: "Unitree Robotics",
                category: "四足 / 轮足",
                summary: "宇树 Go1 官方 URDF + STL 模型，适合步态控制器与 BLE 遥测联调",
                sourceKind: .curated,
                repoType: .github,
                repoID: "unitreerobotics/unitree_ros",
                branch: "master",
                urdfPath: "robots/go1_description/urdf/go1.urdf",
                dofHint: "12-DOF 四足",
                estimatedSizeMB: 3.9,
                tags: ["unitree", "go1", "quadruped"]
            ),
            HubRobotEntry(
                id: "unitree-aliengo",
                name: "Unitree Aliengo 四足机器人",
                organization: "Unitree Robotics",
                category: "四足 / 轮足",
                summary: "宇树科研重载平台 Aliengo 官方 URDF 与连杆网格",
                sourceKind: .curated,
                repoType: .github,
                repoID: "unitreerobotics/unitree_ros",
                branch: "master",
                urdfPath: "robots/aliengo_description/urdf/aliengo.urdf",
                dofHint: "12-DOF 四足",
                estimatedSizeMB: 4.1,
                tags: ["unitree", "aliengo", "quadruped"]
            ),
            HubRobotEntry(
                id: "unitree-laikago",
                name: "Unitree Laikago 初代四足",
                organization: "Unitree Robotics",
                category: "四足 / 轮足",
                summary: "宇树经典初代四足平台 Laikago 官方 URDF 模型",
                sourceKind: .curated,
                repoType: .github,
                repoID: "unitreerobotics/unitree_ros",
                branch: "master",
                urdfPath: "robots/laikago_description/urdf/laikago.urdf",
                dofHint: "12-DOF 四足",
                estimatedSizeMB: 3.5,
                tags: ["unitree", "laikago", "quadruped"]
            ),

            // Kinova Gen3
            HubRobotEntry(
                id: "kinova-gen3-6dof",
                name: "Kinova Gen3 6 轴协作机械臂",
                organization: "Kinova Robotics",
                category: "机械臂",
                summary: "科研高频协作机械臂 Kinova Gen3 6-DOF 官方 URDF + STL 网格，支持通用树 CCD IK 拖动",
                sourceKind: .curated,
                repoType: .github,
                repoID: "Kinovarobotics/ros_kortex",
                branch: "noetic-devel",
                urdfPath: "kortex_description/arms/gen3/6dof/urdf/GEN3-6DOF_NO-VISION_URDF_ARM_V01.urdf",
                dofHint: "6-DOF 协作臂",
                estimatedSizeMB: 4.2,
                tags: ["kinova", "gen3", "arm", "nvidia", "isaac"]
            ),
            HubRobotEntry(
                id: "kinova-gen3-7dof",
                name: "Kinova Gen3 7 轴冗余机械臂",
                organization: "Kinova Robotics",
                category: "机械臂",
                summary: "Kinova Gen3 7-DOF 冗余自由度协作机械臂官方 URDF + 网格，支持单轴锁死 IK 避障",
                sourceKind: .curated,
                repoType: .github,
                repoID: "Kinovarobotics/ros_kortex",
                branch: "noetic-devel",
                urdfPath: "kortex_description/arms/gen3/7dof/urdf/GEN3_URDF_V12.urdf",
                dofHint: "7-DOF 冗余臂",
                estimatedSizeMB: 4.6,
                tags: ["kinova", "gen3", "7dof", "arm"]
            ),

            // Google DeepMind Barkour
            HubRobotEntry(
                id: "deepmind-barkour-v0",
                name: "Google DeepMind Barkour 四足",
                organization: "Google DeepMind",
                category: "四足 / 轮足",
                summary: "出自 DeepMind MuJoCo Menagerie 官方开源库的敏捷四足机器人 Barkour v0（URDF + OBJ/STL）",
                sourceKind: .curated,
                repoType: .github,
                repoID: "google-deepmind/mujoco_menagerie",
                branch: "main",
                urdfPath: "google_barkour_v0/barkour_v0.urdf",
                dofHint: "12-DOF 四足",
                estimatedSizeMB: 3.8,
                tags: ["deepmind", "mujoco", "barkour", "quadruped"]
            ),

            // ANYbotics ANYmal C
            HubRobotEntry(
                id: "anybotics-anymal-c",
                name: "ANYbotics ANYmal C 工业四足",
                organization: "ANYbotics · NVIDIA Isaac",
                category: "四足 / 轮足",
                summary: "NVIDIA Isaac Gym / Isaac Lab 官方核心标杆四足机器人 ANYmal C 开源 URDF",
                sourceKind: .curated,
                repoType: .github,
                repoID: "ANYbotics/anymal_c_simple_description",
                branch: "master",
                urdfPath: "urdf/anymal.urdf",
                dofHint: "12-DOF 四足",
                estimatedSizeMB: 1.4,
                tags: ["anymal", "anybotics", "nvidia", "isaac", "quadruped"]
            ),

            // NVIDIA GR00T HuggingFace Flagship Policy Embodiment
            HubRobotEntry(
                id: "hf-nvidia-groot-n1-5",
                name: "NVIDIA GR00T N1.5 人形具身大模型本体",
                organization: "NVIDIA · HuggingFace",
                category: "人形机器人",
                summary: "直连 HuggingFace nvidia/GR00T-N1.5-3B 社区生态，一键绑定全身人形 3D 数字孪生与控制工作台",
                sourceKind: .huggingFace,
                repoType: .hfModel,
                repoID: "nvidia/GR00T-N1.5-3B",
                branch: "main",
                dofHint: "Humanoid VLA",
                estimatedSizeMB: 2.5,
                tags: ["nvidia", "groot", "huggingface", "vla", "humanoid"]
            )
        ]
    }
}
