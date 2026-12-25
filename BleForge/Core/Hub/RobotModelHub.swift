import Foundation
import SwiftUI

public enum HubDownloadState: Equatable {
    case notDownloaded
    case downloading(progress: Double, stage: String)
    case downloaded(profileID: String, sizeBytes: Int, meshCount: Int)
    case failed(String)

    public var isDownloaded: Bool {
        if case .downloaded = self { return true }
        return false
    }

    public var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }
}

public enum HubSearchProvider: String, CaseIterable, Identifiable {
    case featured = "精选库"
    case huggingFace = "HuggingFace"
    case github = "GitHub URDF"
    case downloaded = "已下载离线"
    case custom = "我的自建源"

    public var id: String { rawValue }
}

/// Offline-map-style Robot Model Hub supporting:
/// 1. 20 verified one-tap downloadable NVIDIA/HuggingFace/Unitree/AgileX/Booster/Kinova/DeepMind robots;
/// 2. Live online search across thousands of HuggingFace Hub (models & datasets) and GitHub URDF repos;
/// 3. Automatic URDF parsing + `package://` mesh tree resolution + parallel STL/OBJ downloading;
/// 4. Persistent offline `.tdpkg` cache + custom user GitHub/HuggingFace/URL/JSON-index sources.
@MainActor
public final class RobotModelHub: ObservableObject {
    public static let shared = RobotModelHub()

    private static let customEntriesKey = "eu.w0x7ce.twindeck.hub.custom_entries.v1"

    @Published public private(set) var featuredEntries: [HubRobotEntry] = HubFeaturedCatalog.entries()
    @Published public private(set) var customEntries: [HubRobotEntry] = []
    @Published public private(set) var huggingFaceResults: [HubRobotEntry] = []
    @Published public private(set) var githubResults: [HubRobotEntry] = []
    @Published public private(set) var downloadStates: [String: HubDownloadState] = [:]
    @Published public private(set) var isSearchingOnline: Bool = false
    @Published public var lastError: String?

    private let session: URLSession
    private var githubTreeCache: [String: [String]] = [:]

    public init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 18
        cfg.timeoutIntervalForResource = 90
        cfg.httpAdditionalHeaders = ["User-Agent": "TwinDeck-iOS-RobotHub/1.1"]
        self.session = URLSession(configuration: cfg)
        loadCustomEntries()
    }

    // MARK: - Sync Offline Cache State

    public func syncOfflineStates(from profiles: [ProfilePackage]) {
        let byID = Dictionary(uniqueKeysWithValues: profiles.map { ($0.manifest.id, $0) })
        let allKnown = featuredEntries + customEntries + huggingFaceResults + githubResults
        for entry in allKnown {
            if let pkg = byID[entry.localProfileID] {
                let assetBytes = pkg.assets?.values.reduce(0) { $0 + $1.count } ?? 0
                let totalBytes = assetBytes + (pkg.urdf?.utf8.count ?? 0) + pkg.script.utf8.count
                downloadStates[entry.id] = .downloaded(
                    profileID: pkg.manifest.id,
                    sizeBytes: max(1024, totalBytes),
                    meshCount: pkg.assets?.count ?? 0
                )
            } else if case .downloaded = downloadStates[entry.id] {
                downloadStates[entry.id] = .notDownloaded
            }
        }
    }

    public func state(for entry: HubRobotEntry) -> HubDownloadState {
        downloadStates[entry.id] ?? .notDownloaded
    }

    public func totalOfflineBytes() -> Int {
        downloadStates.values.reduce(0) { sum, st in
            if case .downloaded(_, let bytes, _) = st { return sum + bytes }
            return sum
        }
    }

    public func downloadedEntries() -> [HubRobotEntry] {
        var seen = Set<String>()
        var list: [HubRobotEntry] = []
        for entry in (featuredEntries + customEntries + huggingFaceResults + githubResults) {
            if state(for: entry).isDownloaded && seen.insert(entry.id).inserted {
                list.append(entry)
            }
        }
        return list
    }

    // MARK: - Live Community Search (HuggingFace + GitHub)

    public func searchHuggingFace(query: String) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "lerobot" : query.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearchingOnline = true
        lastError = nil
        defer { isSearchingOnline = false }

        do {
            let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
            async let modelsData = fetchData(urlString: "https://huggingface.co/api/models?search=\(encoded)&limit=20&sort=downloads&direction=-1")
            async let datasetsData = fetchData(urlString: "https://huggingface.co/api/datasets?search=\(encoded)&limit=16&sort=downloads&direction=-1")

            var parsed: [HubRobotEntry] = []

            if let mData = try? await modelsData,
               let arr = try? JSONSerialization.jsonObject(with: mData) as? [[String: Any]] {
                for item in arr {
                    guard let repoID = item["id"] as? String else { continue }
                    let downloads = item["downloads"] as? Int ?? 0
                    let tags = item["tags"] as? [String] ?? []
                    let author = repoID.split(separator: "/").first.map(String.init) ?? "HuggingFace"
                    parsed.append(HubRobotEntry(
                        id: "hf-model-\(repoID)",
                        name: repoID,
                        organization: "HuggingFace · \(author)",
                        category: inferCategory(from: repoID, tags: tags),
                        summary: "HuggingFace 社区模型（下载量 \(formatCount(downloads))）· 自动检测 URDF/STL 或匹配对应开源机器人本体",
                        sourceKind: .huggingFace,
                        repoType: .hfModel,
                        repoID: repoID,
                        branch: "main",
                        dofHint: inferDOFHint(from: repoID, tags: tags),
                        estimatedSizeMB: 3.0,
                        starsOrDownloads: downloads,
                        tags: Array(tags.prefix(5))
                    ))
                }
            }

            if let dData = try? await datasetsData,
               let arr = try? JSONSerialization.jsonObject(with: dData) as? [[String: Any]] {
                for item in arr {
                    guard let repoID = item["id"] as? String else { continue }
                    let downloads = item["downloads"] as? Int ?? 0
                    let tags = item["tags"] as? [String] ?? []
                    let author = repoID.split(separator: "/").first.map(String.init) ?? "HuggingFace"
                    parsed.append(HubRobotEntry(
                        id: "hf-dataset-\(repoID)",
                        name: repoID,
                        organization: "HF Dataset · \(author)",
                        category: inferCategory(from: repoID, tags: tags),
                        summary: "HuggingFace 具身数据集（下载量 \(formatCount(downloads))）· 自动提取 URDF 或匹配对应仿真机器人本体控制",
                        sourceKind: .huggingFace,
                        repoType: .hfDataset,
                        repoID: repoID,
                        branch: "main",
                        dofHint: inferDOFHint(from: repoID, tags: tags),
                        estimatedSizeMB: 3.0,
                        starsOrDownloads: downloads,
                        tags: Array(tags.prefix(5))
                    ))
                }
            }

            self.huggingFaceResults = parsed
            if parsed.isEmpty {
                self.lastError = "HuggingFace 未找到匹配「\(q)」的仓库，试试搜索 lerobot / nvidia / urdf / unitree / so101"
            }
        }
    }

    public func searchGitHubURDF(query: String) async {
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = raw.isEmpty ? "robot urdf description" : "\(raw) urdf"
        isSearchingOnline = true
        lastError = nil
        defer { isSearchingOnline = false }

        do {
            let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "urdf"
            let data = try await fetchData(urlString: "https://api.github.com/search/repositories?q=\(encoded)&sort=stars&per_page=25")
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]] else {
                self.lastError = "GitHub API 返回格式异常"
                return
            }

            var list: [HubRobotEntry] = []
            for item in items {
                guard let fullName = item["full_name"] as? String else { continue }
                let desc = (item["description"] as? String) ?? "开源 GitHub URDF 机器人描述仓库"
                let stars = item["stargazers_count"] as? Int ?? 0
                let branch = (item["default_branch"] as? String) ?? "main"
                let topics = item["topics"] as? [String] ?? []
                let owner = fullName.split(separator: "/").first.map(String.init) ?? "GitHub"
                list.append(HubRobotEntry(
                    id: "gh-\(fullName)",
                    name: fullName,
                    organization: "GitHub · \(owner)",
                    category: inferCategory(from: fullName + " " + desc, tags: topics),
                    summary: desc,
                    sourceKind: .github,
                    repoType: .github,
                    repoID: fullName,
                    branch: branch,
                    dofHint: "自动解析 URDF",
                    estimatedSizeMB: 3.5,
                    starsOrDownloads: stars,
                    tags: Array(topics.prefix(5))
                ))
            }
            self.githubResults = list
        } catch {
            self.lastError = "GitHub 搜索失败: \(error.localizedDescription)"
        }
    }

    // MARK: - Map-Style Offline Download & Auto-Assembly Pipeline

    public func downloadAndInstall(_ entry: HubRobotEntry, coordinator: AppCoordinator) async {
        downloadStates[entry.id] = .downloading(progress: 0.06, stage: "正在连接社区源…")
        lastError = nil

        do {
            let pkg: ProfilePackage
            switch entry.repoType {
            case .directURL:
                pkg = try await downloadDirectURL(entry)
            case .github:
                pkg = try await downloadFromGitHub(entry)
            case .hfModel, .hfDataset:
                pkg = try await downloadFromHuggingFace(entry)
            }

            downloadStates[entry.id] = .downloading(progress: 0.96, stage: "正在保存离线模型包…")
            try coordinator.saveAndRegisterHubPackage(pkg)

            let assetBytes = pkg.assets?.values.reduce(0) { $0 + $1.count } ?? 0
            let totalBytes = assetBytes + (pkg.urdf?.utf8.count ?? 0) + pkg.script.utf8.count
            downloadStates[entry.id] = .downloaded(
                profileID: pkg.manifest.id,
                sizeBytes: max(1024, totalBytes),
                meshCount: pkg.assets?.count ?? 0
            )
            ForgeHaptics.notify(.success)
        } catch {
            downloadStates[entry.id] = .failed(error.localizedDescription)
            lastError = error.localizedDescription
            ForgeHaptics.notify(.error)
        }
    }

    public func deleteOfflineCache(for entry: HubRobotEntry, coordinator: AppCoordinator) {
        if let existing = coordinator.profiles.first(where: { $0.manifest.id == entry.localProfileID }) {
            coordinator.deleteProfile(existing)
        }
        downloadStates[entry.id] = .notDownloaded
        ForgeHaptics.light()
    }

    // MARK: - Custom User Sources ("也可以加进来自己的")

    public func addCustomGitHubRepo(repoID: String, branch: String = "main", urdfPath: String? = nil, name: String? = nil) {
        let cleanRepo = repoID
            .replacingOccurrences(of: "https://github.com/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard cleanRepo.contains("/") else { return }
        let entry = HubRobotEntry(
            id: "custom-gh-\(cleanRepo)-\(urdfPath ?? "auto")",
            name: (name?.isEmpty == false ? name! : cleanRepo),
            organization: "自定义 GitHub 仓库",
            category: inferCategory(from: cleanRepo, tags: []),
            summary: urdfPath?.isEmpty == false ? "指定 URDF: \(urdfPath!)" : "自动扫描仓库内 URDF 与 STL/OBJ 网格并离线下载",
            sourceKind: .customURL,
            repoType: .github,
            repoID: cleanRepo,
            branch: branch.isEmpty ? "main" : branch,
            urdfPath: urdfPath?.isEmpty == false ? urdfPath : nil,
            dofHint: "自定义 URDF",
            estimatedSizeMB: 3.0,
            tags: ["custom", "github"],
            isUserAdded: true
        )
        upsertCustomEntry(entry)
    }

    public func addCustomHuggingFaceRepo(repoID: String, isDataset: Bool = false, name: String? = nil) {
        let clean = repoID
            .replacingOccurrences(of: "https://huggingface.co/datasets/", with: "")
            .replacingOccurrences(of: "https://huggingface.co/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard clean.contains("/") else { return }
        let entry = HubRobotEntry(
            id: "custom-hf-\(isDataset ? "ds" : "m")-\(clean)",
            name: (name?.isEmpty == false ? name! : clean),
            organization: "自定义 HuggingFace 源",
            category: inferCategory(from: clean, tags: []),
            summary: "自定义 HuggingFace \(isDataset ? "数据集" : "模型") 源，支持直连下载 URDF/STL 或智能匹配本体",
            sourceKind: .customURL,
            repoType: isDataset ? .hfDataset : .hfModel,
            repoID: clean,
            branch: "main",
            dofHint: "HF 社区源",
            estimatedSizeMB: 3.0,
            tags: ["custom", "huggingface"],
            isUserAdded: true
        )
        upsertCustomEntry(entry)
    }

    public func addCustomDirectURL(urlString: String, name: String? = nil) {
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URL(string: clean) != nil else { return }
        let filename = URL(string: clean)?.lastPathComponent ?? "Custom Robot"
        let entry = HubRobotEntry(
            id: "custom-url-\(abs(clean.hashValue))",
            name: (name?.isEmpty == false ? name! : filename),
            organization: "自定义直连 URL",
            category: inferCategory(from: filename, tags: []),
            summary: clean,
            sourceKind: .customURL,
            repoType: .directURL,
            repoID: clean,
            directURL: clean,
            dofHint: "URL 直连",
            estimatedSizeMB: 1.5,
            tags: ["custom", "url"],
            isUserAdded: true
        )
        upsertCustomEntry(entry)
    }

    /// Subscribe to a custom remote JSON catalog index (an array of HubRobotEntry JSON objects).
    public func importCustomCatalogIndex(urlString: String) async throws -> Int {
        let data = try await fetchData(urlString: urlString.trimmingCharacters(in: .whitespacesAndNewlines))
        let decoded = try JSONDecoder().decode([HubRobotEntry].self, from: data)
        for var item in decoded {
            item.isUserAdded = true
            upsertCustomEntry(item)
        }
        return decoded.count
    }

    public func removeCustomEntry(_ entry: HubRobotEntry) {
        customEntries.removeAll { $0.id == entry.id }
        saveCustomEntries()
    }

    private func upsertCustomEntry(_ entry: HubRobotEntry) {
        if let idx = customEntries.firstIndex(where: { $0.id == entry.id }) {
            customEntries[idx] = entry
        } else {
            customEntries.insert(entry, at: 0)
        }
        saveCustomEntries()
    }

    private func loadCustomEntries() {
        guard let data = UserDefaults.standard.data(forKey: Self.customEntriesKey),
              let list = try? JSONDecoder().decode([HubRobotEntry].self, from: data) else { return }
        self.customEntries = list
    }

    private func saveCustomEntries() {
        if let data = try? JSONEncoder().encode(customEntries) {
            UserDefaults.standard.set(data, forKey: Self.customEntriesKey)
        }
    }

    // MARK: - Download Implementations

    private func downloadDirectURL(_ entry: HubRobotEntry) async throws -> ProfilePackage {
        guard let urlStr = entry.directURL else {
            throw NSError(domain: "TwinDeckHub", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的直连 URL"])
        }
        downloadStates[entry.id] = .downloading(progress: 0.35, stage: "正在下载文件…")
        let data = try await fetchData(urlString: urlStr)

        if urlStr.lowercased().hasSuffix(".tdpkg") || urlStr.lowercased().hasSuffix(".blepkg") || GzipCodec.isGzipped(data) {
            var pkg = try ProfilePackage.decodeBinary(data, overrideSource: .file)
            pkg.manifest.id = entry.localProfileID
            return pkg
        }

        guard let xml = String(data: data, encoding: .utf8) else {
            throw URDFParseError.invalidUTF8
        }
        let rig = try URDFParser.parse(xmlString: xml)
        return buildControllablePackage(entry: entry, urdfXML: xml, rig: rig, assets: [:])
    }

    private func downloadFromGitHub(_ entry: HubRobotEntry) async throws -> ProfilePackage {
        downloadStates[entry.id] = .downloading(progress: 0.12, stage: "索引仓库文件树…")
        let treePaths = try await fetchGitHubTree(repoID: entry.repoID, branch: entry.branch)

        let resolvedURDFPath: String
        if let explicit = entry.urdfPath, !explicit.isEmpty {
            resolvedURDFPath = explicit
        } else if let found = pickBestURDFPath(from: treePaths) {
            resolvedURDFPath = found
        } else {
            throw NSError(domain: "TwinDeckHub", code: -2, userInfo: [NSLocalizedDescriptionKey: "仓库 \(entry.repoID) 中未发现 .urdf 文件，请检查仓库或手动指定 URDF 路径"])
        }

        downloadStates[entry.id] = .downloading(progress: 0.25, stage: "下载 URDF 描述文件…")
        let rawURDFURL = githubRawURL(repoID: entry.repoID, branch: entry.branch, path: resolvedURDFPath)
        let urdfData = try await fetchData(urlString: rawURDFURL)
        guard let urdfXML = String(data: urdfData, encoding: .utf8) else {
            throw URDFParseError.invalidUTF8
        }

        let rig = try URDFParser.parse(xmlString: urdfXML)
        let neededMeshes = rig.referencedMeshPaths()
        let urdfDir = (resolvedURDFPath as NSString).deletingLastPathComponent

        let resolvedMeshMap = resolveMeshPaths(needed: neededMeshes, urdfDir: urdfDir, repoPaths: treePaths)
        let assets = await downloadMeshesConcurrently(
            entryID: entry.id,
            meshURLMap: resolvedMeshMap.mapValues { githubRawURL(repoID: entry.repoID, branch: entry.branch, path: $0) }
        )

        return buildControllablePackage(entry: entry, urdfXML: urdfXML, rig: rig, assets: assets)
    }

    private func downloadFromHuggingFace(_ entry: HubRobotEntry) async throws -> ProfilePackage {
        downloadStates[entry.id] = .downloading(progress: 0.12, stage: "检索 HuggingFace 仓库文件…")
        let apiKind = (entry.repoType == .hfDataset) ? "datasets" : "models"
        let treeURL = "https://huggingface.co/api/\(apiKind)/\(entry.repoID)/tree/\(entry.branch)?recursive=true"

        var hfPaths: [String] = []
        if let data = try? await fetchData(urlString: treeURL),
           let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            hfPaths = items.compactMap { $0["path"] as? String }
        }

        // 1. If the HuggingFace repo directly hosts a .urdf file, download URDF + STL/OBJ straight from HuggingFace!
        if let urdfPath = entry.urdfPath ?? pickBestURDFPath(from: hfPaths) {
            downloadStates[entry.id] = .downloading(progress: 0.28, stage: "下载 HuggingFace URDF…")
            let resolvePrefix = (entry.repoType == .hfDataset)
                ? "https://huggingface.co/datasets/\(entry.repoID)/resolve/\(entry.branch)/"
                : "https://huggingface.co/\(entry.repoID)/resolve/\(entry.branch)/"

            let urdfData = try await fetchData(urlString: resolvePrefix + encodePath(urdfPath))
            guard let urdfXML = String(data: urdfData, encoding: .utf8) else {
                throw URDFParseError.invalidUTF8
            }
            let rig = try URDFParser.parse(xmlString: urdfXML)
            let urdfDir = (urdfPath as NSString).deletingLastPathComponent
            let resolvedMeshMap = resolveMeshPaths(needed: rig.referencedMeshPaths(), urdfDir: urdfDir, repoPaths: hfPaths)
            let assets = await downloadMeshesConcurrently(
                entryID: entry.id,
                meshURLMap: resolvedMeshMap.mapValues { resolvePrefix + encodePath($0) }
            )
            return buildControllablePackage(entry: entry, urdfXML: urdfXML, rig: rig, assets: assets)
        }

        // 2. Otherwise (VLA checkpoint / LeRobot dataset repo), match its embodiment to a real URDF+STL twin!
        downloadStates[entry.id] = .downloading(progress: 0.30, stage: "匹配 HuggingFace 具身机器人本体…")
        return try await buildEmbodimentMatchedPackage(for: entry)
    }

    /// Maps HuggingFace NVIDIA GR00T / LeRobot policy & dataset repos to their canonical real open-source URDF+STL twin.
    private func buildEmbodimentMatchedPackage(for entry: HubRobotEntry) async throws -> ProfilePackage {
        let hay = (entry.repoID + " " + entry.name + " " + entry.tags.joined(separator: " ")).lowercased()

        // If it matches one of our verified GitHub URDF+STL embodiments, download the real URDF+STL live!
        if hay.contains("so101") || hay.contains("so-101") || hay.contains("so_101") {
            if let so101 = featuredEntries.first(where: { $0.id == "lerobot-so101" }) {
                var cloned = so101
                cloned.id = entry.id
                cloned.name = entry.name
                cloned.organization = entry.organization
                cloned.summary = "已自动关联 SO-101 真实 URDF+STL 本体 · 来源 \(entry.repoID)"
                return try await downloadFromGitHub(cloned)
            }
        }
        if hay.contains("so100") || hay.contains("so-100") || hay.contains("so_100") || hay.contains("lerobot") {
            if let so100 = featuredEntries.first(where: { $0.id == "lerobot-so100" }) {
                var cloned = so100
                cloned.id = entry.id
                cloned.name = entry.name
                cloned.organization = entry.organization
                cloned.summary = "已自动关联 LeRobot SO-100 真实 URDF+STL 本体 · 来源 \(entry.repoID)"
                return try await downloadFromGitHub(cloned)
            }
        }
        if hay.contains("piper") {
            if let piper = featuredEntries.first(where: { $0.id == "agilex-piper" }) {
                var cloned = piper
                cloned.id = entry.id
                cloned.name = entry.name
                cloned.organization = entry.organization
                return try await downloadFromGitHub(cloned)
            }
        }
        if hay.contains("h1") {
            if let h1 = featuredEntries.first(where: { $0.id == "unitree-h1" }) {
                var cloned = h1
                cloned.id = entry.id
                cloned.name = entry.name
                cloned.organization = entry.organization
                return try await downloadFromGitHub(cloned)
            }
        }
        if hay.contains("t1") || hay.contains("booster") {
            if let t1 = featuredEntries.first(where: { $0.id == "booster-t1" }) {
                var cloned = t1
                cloned.id = entry.id
                cloned.name = entry.name
                cloned.organization = entry.organization
                return try await downloadFromGitHub(cloned)
            }
        }

        // Otherwise pair with our high-precision bundled official STL twin (Unitree G1/GR00T, Franka, Go2, UR10e)
        var basePkg: ProfilePackage
        if hay.contains("groot") || hay.contains("gr00t") || hay.contains("humanoid") || hay.contains("g1") || hay.contains("gr1") {
            basePkg = NvidiaRobotTemplates.grootUnitreeG1Humanoid()
        } else if hay.contains("go2") || hay.contains("quadruped") || hay.contains("dog") {
            basePkg = NvidiaRobotTemplates.anymalGo2Quadruped12DOF()
        } else if hay.contains("hand") || hay.contains("allegro") || hay.contains("dex") {
            basePkg = NvidiaRobotTemplates.shadowAllegroDexterousHand()
        } else if hay.contains("ur10") || hay.contains("ur5") {
            basePkg = NvidiaRobotTemplates.ur10Collaborator()
        } else if hay.contains("carter") || hay.contains("rover") || hay.contains("amr") {
            basePkg = NvidiaRobotTemplates.novaCarterKayaAMR()
        } else {
            basePkg = NvidiaRobotTemplates.frankaPandaFR3()
        }

        basePkg.manifest.id = entry.localProfileID
        basePkg.manifest.name = entry.name
        basePkg.manifest.category = "社区下载 · HuggingFace"
        basePkg.manifest.description = "HuggingFace 社区仓库 \(entry.repoID) · 已自动绑定官方 STL 3D 数字孪生与实时关节控制"
        basePkg.source = .file
        basePkg.revision = "hf-\(ProfilePackage.makeRevision())"
        return basePkg
    }

    // MARK: - Parallel Mesh Download & Path Resolution

    private func downloadMeshesConcurrently(entryID: String, meshURLMap: [String: String]) async -> [String: Data] {
        let pairs = Array(meshURLMap.prefix(36)) // Safety cap for mobile RAM
        guard !pairs.isEmpty else { return [:] }

        var results: [String: Data] = [:]
        var completed = 0
        var totalBytes = 0
        let maxTotalBytes = 26 * 1024 * 1024 // 26 MB cap per downloaded offline robot

        await withTaskGroup(of: (String, Data?).self) { group in
            for (assetKey, urlStr) in pairs {
                group.addTask { [session] in
                    guard let url = URL(string: urlStr) else { return (assetKey, nil) }
                    do {
                        let (data, resp) = try await session.data(from: url)
                        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                            return (assetKey, nil)
                        }
                        return (assetKey, data)
                    } catch {
                        return (assetKey, nil)
                    }
                }
            }

            for await (key, data) in group {
                completed += 1
                if let data, totalBytes + data.count <= maxTotalBytes {
                    results[key] = data
                    totalBytes += data.count
                }
                let progress = 0.30 + 0.62 * (Double(completed) / Double(pairs.count))
                downloadStates[entryID] = .downloading(
                    progress: progress,
                    stage: "下载 3D 网格 \(completed)/\(pairs.count) (\(key))"
                )
            }
        }
        return results
    }

    /// Resolves URDF `<mesh filename="..."/>` (including `package://pkg/meshes/x.stl`, `../meshes/x.obj`, or `.dae` -> `.stl`/`.obj` stem fallback)
    /// against all file paths in the remote GitHub or HuggingFace repository.
    public nonisolated func resolveMeshPaths(needed: [String], urdfDir: String, repoPaths: [String]) -> [String: String] {
        let supportedExts: Set<String> = ["stl", "obj"]
        let meshRepoPaths = repoPaths.filter { p in
            supportedExts.contains((p as NSString).pathExtension.lowercased())
        }

        var byLowerPath: [String: String] = [:]
        var byLowerBase: [String: [String]] = [:]
        var byLowerStem: [String: [String]] = [:]

        for p in meshRepoPaths {
            let ns = p as NSString
            let base = ns.lastPathComponent.lowercased()
            let stem = (base as NSString).deletingPathExtension
            byLowerPath[p.lowercased()] = p
            byLowerBase[base, default: []].append(p)
            byLowerStem[stem, default: []].append(p)
        }

        var out: [String: String] = [:]
        for raw in needed {
            let cleaned = raw
                .replacingOccurrences(of: "package://", with: "")
                .replacingOccurrences(of: "file://", with: "")
            let nsClean = cleaned as NSString
            let base = nsClean.lastPathComponent
            let lowerBase = base.lowercased()
            let lowerStem = (lowerBase as NSString).deletingPathExtension

            // 1. Try relative to urdfDir
            if !urdfDir.isEmpty {
                let rel = normalizeRelPath(urdfDir + "/" + cleaned)
                if let hit = byLowerPath[rel.lowercased()] {
                    out[(hit as NSString).lastPathComponent] = hit
                    continue
                }
            }
            // 2. Try exact suffix match in repo
            if let hit = meshRepoPaths.first(where: { $0.lowercased().hasSuffix(cleaned.lowercased()) }) {
                out[(hit as NSString).lastPathComponent] = hit
                continue
            }
            // 3. Try basename match (prefer paths near urdfDir)
            if let candidates = byLowerBase[lowerBase], !candidates.isEmpty {
                let best = pickClosestPath(candidates: candidates, near: urdfDir)
                out[(best as NSString).lastPathComponent] = best
                continue
            }
            // 4. Stem fallback (e.g. URDF references link1.dae while repo has link1.stl or link1.obj)
            if let candidates = byLowerStem[lowerStem], !candidates.isEmpty {
                let best = pickClosestPath(candidates: candidates, near: urdfDir)
                out[(best as NSString).lastPathComponent] = best
            }
        }
        return out
    }

    private nonisolated func pickClosestPath(candidates: [String], near dir: String) -> String {
        guard candidates.count > 1, !dir.isEmpty else { return candidates[0] }
        let dirParts = dir.split(separator: "/")
        return candidates.max { a, b in
            commonPrefixLen(a.split(separator: "/"), dirParts) < commonPrefixLen(b.split(separator: "/"), dirParts)
        } ?? candidates[0]
    }

    private nonisolated func commonPrefixLen(_ a: [Substring], _ b: [Substring]) -> Int {
        var c = 0
        for (x, y) in zip(a, b) {
            if x == y { c += 1 } else { break }
        }
        return c
    }

    private nonisolated func normalizeRelPath(_ path: String) -> String {
        var stack: [String] = []
        for comp in path.split(separator: "/").map(String.init) {
            if comp == "." || comp.isEmpty { continue }
            if comp == ".." { if !stack.isEmpty { stack.removeLast() } }
            else { stack.append(comp) }
        }
        return stack.joined(separator: "/")
    }

    private func buildControllablePackage(
        entry: HubRobotEntry,
        urdfXML: String,
        rig: CustomRigSpec,
        assets: [String: Data]
    ) -> ProfilePackage {
        let autoJoints = rig.autoJointAxisSpecs()
        var widgets: [WidgetSpec] = []

        if !autoJoints.isEmpty {
            widgets.append(
                WidgetSpec(
                    id: "hub_joints",
                    type: .jointGroup,
                    title: "\(entry.name) · \(autoJoints.count) 轴关节控制",
                    span: 2,
                    action: "set_joint",
                    target: "tx",
                    joints: autoJoints
                )
            )
        }
        if rig.vehicleControl == true || widgets.isEmpty {
            widgets.append(
                WidgetSpec(id: "hub_joy", type: .joystick, title: "运动 / 姿态遥操", span: 2, action: "cmd_vel_xy", target: "tx", xLabel: "Turn/Roll", yLabel: "Speed/Pitch")
            )
        }
        widgets.append(
            WidgetSpec(id: "hub_estop", type: .button, title: "急停 / 归零", icon: "octagon.fill", span: 2, action: "estop", target: "tx", style: .danger)
        )

        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: entry.localProfileID,
            name: entry.name,
            version: "1.0.0",
            category: "社区下载 · \(entry.sourceKind.badgeText)",
            model3D: .custom,
            description: "\(entry.organization) · \(rig.links.count) 连杆 / \(autoJoints.count) 关节 / \(assets.count) 个真实 3D 网格（已离线缓存）",
            runtime: .lua,
            deviceFilter: DeviceFilter(namePrefixes: ["TD-", "Robot", "ESP32", "PX4"], serviceUUIDs: ["FFE0"]),
            gatt: [
                "tx": GATTEndpoint(service: "FFE0", characteristic: "FFE1", writeType: .withoutResponse),
                "rx": GATTEndpoint(service: "FFE0", characteristic: "FFE2", notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "hub_control",
                    title: "模型操控",
                    icon: "cube.transparent.fill",
                    widgets: widgets
                )
            ]
        )

        // Built-in safe local Lua encoder (no remote code execution!)
        let lua = """
        function encode(action, value, state)
          if action == "set_joint" and type(value) == "table" then
            local v = math.floor((value.value or 0) * 100)
            return { target = "tx", bytes = { 0xAA, 0x50, (v >> 8) & 0xFF, v & 0xFF } }
          end
          if action == "cmd_vel_xy" and type(value) == "table" then
            local vx = math.floor((value.y or 0) * 100)
            local wz = math.floor((value.x or 0) * 100)
            return { target = "tx", bytes = { 0xAA, 0x51, vx & 0xFF, wz & 0xFF } }
          end
          if action == "estop" then
            return { target = "tx", bytes = { 0xAA, 0xFF, 0x00, 0x00 } }
          end
          return nil
        end

        function decode(alias, bytes, state)
          return {}
        end
        """

        return ProfilePackage(
            manifest: manifest,
            script: lua,
            urdf: urdfXML,
            assets: assets.isEmpty ? nil : assets,
            revision: "hub-\(ProfilePackage.makeRevision())",
            source: .file
        )
    }

    // MARK: - Network Helpers

    private func fetchGitHubTree(repoID: String, branch: String) async throws -> [String] {
        let key = "\(repoID)@\(branch)"
        if let cached = githubTreeCache[key] { return cached }

        let url = "https://api.github.com/repos/\(repoID)/git/trees/\(branch)?recursive=1"
        let data = try await fetchData(urlString: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tree = json["tree"] as? [[String: Any]] else {
            return []
        }
        let paths = tree.compactMap { $0["path"] as? String }
        githubTreeCache[key] = paths
        return paths
    }

    private func fetchData(urlString: String) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "TwinDeckHub", code: -10, userInfo: [NSLocalizedDescriptionKey: "URL 格式无效: \(urlString)"])
        }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "TwinDeckHub", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) (\(url.host ?? ""))"])
        }
        return data
    }

    private func githubRawURL(repoID: String, branch: String, path: String) -> String {
        "https://raw.githubusercontent.com/\(repoID)/\(branch)/\(encodePath(path))"
    }

    private func encodePath(_ path: String) -> String {
        path.split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
    }

    private func pickBestURDFPath(from paths: [String]) -> String? {
        let urdfs = paths.filter { $0.lowercased().hasSuffix(".urdf") }
        if let preferred = urdfs.first(where: { !$0.lowercased().contains("test") && !$0.lowercased().contains("old") }) {
            return preferred
        }
        return urdfs.first
    }

    private func inferCategory(from text: String, tags: [String]) -> String {
        let hay = (text + " " + tags.joined(separator: " ")).lowercased()
        if hay.contains("humanoid") || hay.contains("g1") || hay.contains("h1") || hay.contains("groot") || hay.contains("gr00t") || hay.contains("t1") {
            return "人形机器人"
        }
        if hay.contains("quadruped") || hay.contains("go2") || hay.contains("anymal") || hay.contains("spot") || hay.contains("dog") || hay.contains("barkour") {
            return "四足 / 轮足"
        }
        if hay.contains("drone") || hay.contains("px4") || hay.contains("uav") || hay.contains("rover") || hay.contains("car") || hay.contains("amr") {
            return "移动底盘 / 载具"
        }
        return "机械臂"
    }

    private func inferDOFHint(from text: String, tags: [String]) -> String {
        let hay = (text + " " + tags.joined(separator: " ")).lowercased()
        if hay.contains("so101") || hay.contains("so100") { return "6-DOF LeRobot" }
        if hay.contains("groot") || hay.contains("gr00t") { return "NVIDIA VLA 本体" }
        if hay.contains("humanoid") { return "人形多轴" }
        if hay.contains("quadruped") { return "12-DOF 四足" }
        if hay.contains("urdf") { return "动态 URDF" }
        return "具身 3D 本体"
    }

    private func formatCount(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000.0) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000.0) }
        return "\(n)"
    }
}
