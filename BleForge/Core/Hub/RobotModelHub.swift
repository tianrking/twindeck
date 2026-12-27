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
    case nvidiaIsaac = "NVIDIA Isaac"
    case robotDescriptions = "百款 URDF 库"
    case huggingFace = "HuggingFace"
    case github = "GitHub URDF"
    case downloaded = "已下载离线"
    case custom = "我的自建源"

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .featured: return L10n.bi("精选库", "Featured")
        case .nvidiaIsaac: return "NVIDIA Isaac"
        case .robotDescriptions: return L10n.bi("百款 URDF 库", "100+ URDFs")
        case .huggingFace: return "HuggingFace"
        case .github: return "GitHub URDF"
        case .downloaded: return L10n.bi("已下载离线", "Offline")
        case .custom: return L10n.bi("我的自建源", "Custom")
        }
    }
}

/// Offline-map-style Robot Model Hub supporting:
/// 1. 20 verified one-tap downloadable curated robots + NVIDIA Isaac / PhysicalAI zone + 102-robot `robot-descriptions` official URDF registry;
/// 2. Zero-API-rate-limit multi-mirror CDN download (jsDelivr CDN -> GitHub Raw -> mirror failover);
/// 3. Live online search across thousands of HuggingFace Hub (auto-failover huggingface.co <-> hf-mirror.com) and GitHub URDF repos;
/// 4. Automatic URDF parsing + `package://` & `.dae->.stl/.obj` mesh resolution + parallel STL/OBJ/DAE downloading;
/// 5. Persistent offline cache + custom user GitHub/HuggingFace/URL/JSON-index sources.
@MainActor
public final class RobotModelHub: ObservableObject {
    public static let shared = RobotModelHub()

    private static let customEntriesKey = "eu.w0x7ce.twindeck.hub.custom_entries.v1"

    @Published public private(set) var featuredEntries: [HubRobotEntry] = HubFeaturedCatalog.entries()
    @Published public private(set) var nvidiaIsaacEntries: [HubRobotEntry] = HubFeaturedCatalog.nvidiaIsaacAndPhysicalAIEntries()
    @Published public private(set) var robotDescriptionsEntries: [HubRobotEntry] = HubFeaturedCatalog.loadRobotDescriptionsRegistry()
    @Published public private(set) var customEntries: [HubRobotEntry] = []
    @Published public private(set) var huggingFaceResults: [HubRobotEntry] = []
    @Published public private(set) var githubResults: [HubRobotEntry] = []
    @Published public private(set) var downloadStates: [String: HubDownloadState] = [:]
    @Published public private(set) var isSearchingOnline: Bool = false
    @Published public var lastError: String?

    private let session: URLSession
    private var githubTreeCache: [String: [String]] = [:]
    private var preferredHFBase: String = "https://huggingface.co"

    public init() {
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 60
        cfg.httpAdditionalHeaders = ["User-Agent": "TwinDeck-iOS-RobotHub/1.2"]
        self.session = URLSession(configuration: cfg)
        loadCustomEntries()
    }

    // MARK: - Sync Offline Cache State

    private var allKnownEntries: [HubRobotEntry] {
        featuredEntries + nvidiaIsaacEntries + robotDescriptionsEntries + customEntries + huggingFaceResults + githubResults
    }

    public func syncOfflineStates(from profiles: [ProfilePackage]) {
        let byID = Dictionary(profiles.map { ($0.manifest.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for entry in allKnownEntries {
            if let pkg = byID[entry.localProfileID] {
                if pkg.revision.hasPrefix("hf-") && pkg.urdf == nil {
                    downloadStates[entry.id] = .failed(L10n.bi("旧缓存为示例模型，请重新下载", "Legacy sample model. Download again."))
                    continue
                }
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
        for entry in allKnownEntries {
            if state(for: entry).isDownloaded && seen.insert(entry.id).inserted {
                list.append(entry)
            }
        }
        return list
    }

    // MARK: - Live Community Search (HuggingFace with hf-mirror Failover + GitHub)

    public func searchHuggingFace(query: String) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "lerobot" : query.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearchingOnline = true
        lastError = nil
        defer { isSearchingOnline = false }

        let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        let hosts = orderedHFHosts()

        var parsed: [HubRobotEntry] = []
        var lastErr: Error?

        for host in hosts {
            do {
                let modelsData = try await fetchData(urlString: "\(host)/api/models?search=\(encoded)&limit=20&sort=downloads&direction=-1", timeout: 7)
                let datasetsData = try? await fetchData(urlString: "\(host)/api/datasets?search=\(encoded)&limit=16&sort=downloads&direction=-1", timeout: 7)

                preferredHFBase = host

                if let arr = try? JSONSerialization.jsonObject(with: modelsData) as? [[String: Any]] {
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
                            summary: "HuggingFace 社区模型（下载量 \(formatCount(downloads))）· 需包含 URDF 和可渲染的网格",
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

                if let dData = datasetsData,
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
                            summary: "HuggingFace 具身数据集（下载量 \(formatCount(downloads))）· 仅支持含 URDF 的仓库",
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
                break
            } catch {
                lastErr = error
                continue
            }
        }

        self.huggingFaceResults = parsed
        if parsed.isEmpty {
            self.lastError = lastErr != nil
                ? "HuggingFace / 镜像连接超时（\(lastErr!.localizedDescription)），请检查网络或直接在「精选库」一键下载"
                : "HuggingFace 未找到匹配「\(q)」的仓库，试试搜索 lerobot / nvidia / urdf / unitree / so101"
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
            let data = try await fetchData(urlString: "https://api.github.com/search/repositories?q=\(encoded)&sort=stars&per_page=25", timeout: 9)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]] else {
                self.lastError = "GitHub 搜索暂时受限，请直接用「精选库」或点右上角「+ 添加源」输入仓库名"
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
            self.lastError = "GitHub 搜索受限（\(error.localizedDescription)）。精选库全部走免限流 CDN 直连，可直接一键下载！"
        }
    }

    // MARK: - Map-Style Offline Download & Auto-Assembly Pipeline

    public func downloadAndInstall(_ entry: HubRobotEntry, coordinator: AppCoordinator) async {
        guard !state(for: entry).isDownloading else { return }
        downloadStates[entry.id] = .downloading(progress: 0.06, stage: "正在连接高速节点…")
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

            downloadStates[entry.id] = .downloading(progress: 0.96, stage: "正在写入离线缓存…")
            try ManifestValidator.validate(pkg.manifest)
            try await coordinator.installHubPackage(pkg)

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
            lastError = "下载「\(entry.name)」失败: \(error.localizedDescription)"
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
            summary: urdfPath?.isEmpty == false ? "指定 URDF: \(urdfPath!)" : "自动扫描仓库内 URDF 与 STL/OBJ/DAE 网格并离线下载",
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
            .replacingOccurrences(of: "https://hf-mirror.com/datasets/", with: "")
            .replacingOccurrences(of: "https://hf-mirror.com/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard clean.contains("/") else { return }
        let entry = HubRobotEntry(
            id: "custom-hf-\(isDataset ? "ds" : "m")-\(clean)",
            name: (name?.isEmpty == false ? name! : clean),
            organization: "自定义 HuggingFace 源",
            category: inferCategory(from: clean, tags: []),
            summary: "自定义 HuggingFace \(isDataset ? "数据集" : "模型") 源，需包含 URDF 和可渲染的网格",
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

    public func importCustomCatalogIndex(urlString: String) async throws -> Int {
        let data = try await fetchData(urlString: urlString.trimmingCharacters(in: .whitespacesAndNewlines), timeout: 12)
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

    // MARK: - Download Implementations (Zero-Rate-Limit CDN First!)

    func downloadDirectURL(_ entry: HubRobotEntry) async throws -> ProfilePackage {
        guard let urlStr = entry.directURL else {
            throw NSError(domain: "TwinDeckHub", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的直连 URL"])
        }
        downloadStates[entry.id] = .downloading(progress: 0.35, stage: "正在下载文件…")
        let data = try await fetchData(urlString: urlStr, timeout: 15)

        if urlStr.lowercased().hasSuffix(".tdpkg") || urlStr.lowercased().hasSuffix(".blepkg") || GzipCodec.isGzipped(data) {
            var pkg = try ProfilePackage.decodeBinary(data, overrideSource: .file)
            guard let rig = pkg.resolvedCustomRig() else {
                throw URDFParseError.emptyRobot
            }
            try await Self.validateMeshes(rig, assets: pkg.assets ?? [:], allowBasename: true)
            pkg.manifest.id = entry.localProfileID
            return pkg
        }

        guard let xml = String(data: data, encoding: .utf8) else {
            throw URDFParseError.invalidUTF8
        }
        let rig = try URDFParser.parse(xmlString: xml)
        guard let base = URL(string: urlStr) else { throw URLError(.badURL) }
        var urls: [String: String] = [:]
        for raw in rig.referencedMeshPaths() {
            let relative = raw.hasPrefix("package://")
                ? String(raw.dropFirst("package://".count).split(separator: "/").dropFirst().joined(separator: "/"))
                : raw
            let root = raw.hasPrefix("package://") && base.deletingLastPathComponent().lastPathComponent == "urdf"
                ? base.deletingLastPathComponent().deletingLastPathComponent() : base
            guard let url = URL(string: relative, relativeTo: root)?.absoluteURL,
                  url.scheme == base.scheme, url.host == base.host, url.port == base.port else { throw URLError(.badURL) }
            urls[raw] = url.absoluteString
        }
        let assets = await downloadDirectURLMeshesConcurrently(entryID: entry.id, meshURLMap: urls)
        try await Self.validateMeshes(rig, assets: assets)
        return buildControllablePackage(entry: entry, urdfXML: xml, rig: rig, assets: assets)
    }

    /// Downloads URDF + STL/OBJ/DAE directly via jsDelivr CDN / GitHub Raw mirrors WITHOUT requiring rate-limited `api.github.com`
    /// whenever `entry.urdfPath` is known. Only calls `api.github.com` tree API when `urdfPath` must be auto-discovered.
    public func downloadFromGitHub(_ entry: HubRobotEntry) async throws -> ProfilePackage {
        let resolvedURDFPath: String
        var optionalTreePaths: [String] = []

        if let explicit = entry.urdfPath, !explicit.isEmpty {
            resolvedURDFPath = explicit
        } else {
            downloadStates[entry.id] = .downloading(progress: 0.12, stage: "扫描仓库 URDF 列表…")
            optionalTreePaths = (try? await fetchGitHubTree(repoID: entry.repoID, branch: entry.branch)) ?? []
            if let found = pickBestURDFPath(from: optionalTreePaths) {
                resolvedURDFPath = found
            } else {
                throw NSError(domain: "TwinDeckHub", code: -2, userInfo: [NSLocalizedDescriptionKey: "仓库 \(entry.repoID) 中未发现 .urdf 文件（或 GitHub API 临时限流），可点「+ 添加源」手动填写 .urdf 路径"])
            }
        }

        downloadStates[entry.id] = .downloading(progress: 0.22, stage: "下载 URDF 描述文件…")
        let urdfData = try await fetchGitHubFileMultiMirror(repoID: entry.repoID, branch: entry.branch, path: resolvedURDFPath)
        guard let urdfXML = String(data: urdfData, encoding: .utf8) else {
            throw URDFParseError.invalidUTF8
        }

        let rig = try URDFParser.parse(xmlString: urdfXML)
        let neededMeshes = rig.referencedMeshPaths()
        let urdfDir = (resolvedURDFPath as NSString).deletingLastPathComponent

        var candidates = [String: [String]]()
        for raw in neededMeshes {
            candidates[raw] = buildDirectMeshCandidates(rawMesh: raw, urdfPath: resolvedURDFPath)
        }
        if !optionalTreePaths.isEmpty {
            let resolved = resolveMeshPaths(needed: neededMeshes, urdfDir: urdfDir, repoPaths: optionalTreePaths, preservePaths: true)
            for (raw, path) in resolved { candidates[raw] = [path] }
        }
        let assets = await downloadGitHubMeshesMultiMirror(
            entryID: entry.id, repoID: entry.repoID, branch: entry.branch, candidateListByKey: candidates
        )
        try await Self.validateMeshes(rig, assets: assets)
        return buildControllablePackage(entry: entry, urdfXML: urdfXML, rig: rig, assets: assets)
    }

    private func downloadFromHuggingFace(_ entry: HubRobotEntry) async throws -> ProfilePackage {
        downloadStates[entry.id] = .downloading(progress: 0.14, stage: "检索 HuggingFace 仓库文件…")
        let apiKind = (entry.repoType == .hfDataset) ? "datasets" : "models"
        let hosts = orderedHFHosts()

        var hfPaths: [String] = []
        var activeHost = preferredHFBase

        for host in hosts {
            let treeURL = "\(host)/api/\(apiKind)/\(entry.repoID)/tree/\(entry.branch)?recursive=true"
            if let data = try? await fetchData(urlString: treeURL, timeout: 6),
               let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                hfPaths = items.compactMap { $0["path"] as? String }
                activeHost = host
                preferredHFBase = host
                break
            }
        }

        // 1. If the HuggingFace repo directly hosts a .urdf file, download URDF + STL/OBJ/DAE straight from HuggingFace/mirror!
        if let urdfPath = entry.urdfPath ?? pickBestURDFPath(from: hfPaths) {
            downloadStates[entry.id] = .downloading(progress: 0.28, stage: "下载 HuggingFace URDF…")
            let resolvePrefix = (entry.repoType == .hfDataset)
                ? "\(activeHost)/datasets/\(entry.repoID)/resolve/\(entry.branch)/"
                : "\(activeHost)/\(entry.repoID)/resolve/\(entry.branch)/"

            let urdfData = try await fetchData(urlString: resolvePrefix + encodePath(urdfPath), timeout: 10)
            guard let urdfXML = String(data: urdfData, encoding: .utf8) else {
                throw URDFParseError.invalidUTF8
            }
            let rig = try URDFParser.parse(xmlString: urdfXML)
            let urdfDir = (urdfPath as NSString).deletingLastPathComponent
            let resolvedMeshMap = resolveMeshPaths(needed: rig.referencedMeshPaths(), urdfDir: urdfDir, repoPaths: hfPaths, preservePaths: true)
            let assets = await downloadDirectURLMeshesConcurrently(
                entryID: entry.id,
                meshURLMap: resolvedMeshMap.mapValues { resolvePrefix + encodePath($0) }
            )
            try await Self.validateMeshes(rig, assets: assets)
            return buildControllablePackage(entry: entry, urdfXML: urdfXML, rig: rig, assets: assets)
        }

        throw NSError(domain: "TwinDeckHub", code: -4, userInfo: [NSLocalizedDescriptionKey:
            L10n.bi("未找到可用 URDF，请检查仓库或选择含机器人描述的源。", "No URDF found. Check the repository or choose a robot description.")])
    }

    // A successful HTTP response alone cannot distinguish geometry from an LFS pointer or error page.
    nonisolated static func validateMeshes(_ rig: CustomRigSpec, assets: [String: Data], allowBasename: Bool = false) async throws {
        try rig.validateTree()
        let paths = rig.referencedMeshPaths()
        guard rig.links.contains(where: { !$0.visuals.isEmpty }) else { throw URDFParseError.malformedXML("No visual geometry") }
        let counts = Dictionary(grouping: paths, by: { ($0 as NSString).lastPathComponent })
        for path in paths {
            try Task.checkCancellation()
            let name = (path as NSString).lastPathComponent
            let legacy = allowBasename && counts[name]?.count == 1 ? assets[name] : nil
            guard let bytes = assets[path] ?? legacy,
                  autoreleasepool(invoking: { STLMeshLoader.shared.load(data: bytes, cacheKey: path) != nil }) else {
                throw NSError(domain: "TwinDeckHub", code: -5, userInfo: [NSLocalizedDescriptionKey:
                    L10n.bi("网格缺失、超出容量或格式不支持：\(path)", "Missing, oversized or unsupported mesh: \(path)")])
            }
        }
    }

    // MARK: - Zero-API-Limit Multi-Mirror Mesh Downloading & Resolution

    /// Builds ordered candidate GitHub repo paths for a URDF `<mesh filename="..."/>` without needing `api.github.com`.
    public nonisolated func buildDirectMeshCandidates(rawMesh: String, urdfPath: String) -> [String] {
        let urdfDir = (urdfPath as NSString).deletingLastPathComponent
        let pkgRoot: String = ((urdfDir as NSString).lastPathComponent.lowercased() == "urdf")
            ? (urdfDir as NSString).deletingLastPathComponent
            : urdfDir

        let cleanRaw = rawMesh.replacingOccurrences(of: "file://", with: "")
        let rawBase = (cleanRaw as NSString).lastPathComponent

        var baseCandidates: [String] = []
        if cleanRaw.hasPrefix("package://") {
            let afterPkg = String(cleanRaw.dropFirst("package://".count))
            let parts = afterPkg.split(separator: "/", maxSplits: 1).map(String.init)
            let subPath = parts.count > 1 ? parts[1] : afterPkg
            if let pkg = parts.first, let i = pkgRoot.split(separator: "/").lastIndex(of: Substring(pkg)) {
                let parent = pkgRoot.split(separator: "/").prefix(i).joined(separator: "/")
                baseCandidates.append(normalizeRelPath(parent.isEmpty ? afterPkg : "\(parent)/\(afterPkg)"))
            }
            if pkgRoot.isEmpty || subPath.hasPrefix(pkgRoot + "/") {
                baseCandidates.append(normalizeRelPath(subPath))
            } else {
                baseCandidates.append(normalizeRelPath("\(pkgRoot)/\(subPath)"))
            }
            baseCandidates.append(normalizeRelPath(afterPkg))
            if !urdfDir.isEmpty { baseCandidates.append(normalizeRelPath("\(urdfDir)/\(subPath)")) }
            if !pkgRoot.isEmpty { baseCandidates.append(normalizeRelPath("\(pkgRoot)/meshes/\(rawBase)")) }
        } else {
            if cleanRaw.hasPrefix("meshes/") && pkgRoot != urdfDir {
                baseCandidates.append(normalizeRelPath("\(pkgRoot)/\(cleanRaw)"))
            }
            if !urdfDir.isEmpty { baseCandidates.append(normalizeRelPath("\(urdfDir)/\(cleanRaw)")) }
            if !pkgRoot.isEmpty { baseCandidates.append(normalizeRelPath("\(pkgRoot)/\(cleanRaw)")) }
            if !urdfDir.isEmpty {
                baseCandidates.append(normalizeRelPath("\(urdfDir)/assets/\(rawBase)"))
                baseCandidates.append(normalizeRelPath("\(urdfDir)/meshes/\(rawBase)"))
            }
            if baseCandidates.isEmpty { baseCandidates.append(normalizeRelPath(cleanRaw)) }
        }

        var expanded: [String] = []
        var seen = Set<String>()
        func add(_ p: String) {
            guard !p.isEmpty, seen.insert(p).inserted else { return }
            expanded.append(p)
        }

        for cand in baseCandidates {
            let ns = cand as NSString
            let ext = ns.pathExtension
            let stem = ns.deletingPathExtension
            if ext.lowercased() == "dae" {
                add(cand)
                add("\(stem).stl")
                add("\(stem).STL")
                add("\(stem).obj")
                add("\(stem).OBJ")
            } else {
                add(cand)
                if ext == "stl" { add("\(stem).STL") }
                else if ext == "STL" { add("\(stem).stl") }
                else if ext == "obj" { add("\(stem).OBJ") }
                else if ext == "OBJ" { add("\(stem).obj") }
            }
        }
        return expanded
    }

    private func downloadGitHubMeshesMultiMirror(
        entryID: String,
        repoID: String,
        branch: String,
        candidateListByKey: [String: [String]]
    ) async -> [String: Data] {
        let items = Array(candidateListByKey.prefix(96))
        guard !items.isEmpty else { return [:] }

        var results: [String: Data] = [:]
        var completed = 0
        var totalBytes = 0
        let maxTotalBytes = 26 * 1024 * 1024

        await withTaskGroup(of: (String, String?, Data?).self) { group in
            for (origKey, candidates) in items {
                group.addTask { [session] in
                    for candPath in candidates.prefix(5) {
                        let urls = Self.githubMirrorURLs(repoID: repoID, branch: branch, path: candPath)
                        for urlStr in urls {
                            guard let url = URL(string: urlStr) else { continue }
                            var req = URLRequest(url: url)
                            req.timeoutInterval = 8
                            if let (file, resp) = try? await session.download(for: req),
                               let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxTotalBytes,
                               let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                               let http = resp as? HTTPURLResponse,
                               (200..<300).contains(http.statusCode),
                               Self.isLikelyMeshData(data, path: candPath) {
                                let resolvedName = (candPath as NSString).lastPathComponent
                                return (origKey, resolvedName, data)
                            }
                        }
                    }
                    return (origKey, nil, nil)
                }
            }

            for await (origKey, resolvedName, data) in group {
                completed += 1
                if let data, totalBytes + data.count <= maxTotalBytes {
                    results[origKey] = data
                    totalBytes += data.count
                }
                let progress = 0.25 + 0.68 * (Double(completed) / Double(items.count))
                downloadStates[entryID] = .downloading(
                    progress: progress,
                    stage: "下载 3D 网格 \(completed)/\(items.count) (\(resolvedName ?? origKey))"
                )
            }
        }
        return results
    }

    private nonisolated static func isLikelyMeshData(_ data: Data, path: String) -> Bool {
        guard !data.isEmpty else { return false }
        if path.lowercased().hasSuffix(".dae"), ColladaMesh.hasHeader(data) { return true }
        let prefixBytes = data.prefix(64)
        if let head = String(data: prefixBytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if head.hasPrefix("<!doctype") || head.hasPrefix("<html") || head.hasPrefix("<?xml") || head.hasPrefix("{") {
                return false
            }
            // Git LFS pointer file (not the real mesh binary!)
            if head.hasPrefix("version https://git-lfs.github.com") {
                return false
            }
        }
        let lower = path.lowercased()
        if lower.hasSuffix(".stl") {
            if data.count >= 84 {
                let triCount = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 80, as: UInt32.self).littleEndian) }
                if triCount > 0 && triCount <= 2_000_000 && 84 + triCount * 50 == data.count {
                    return true
                }
            }
            return String(data: data.prefix(256), encoding: .utf8)?.lowercased().contains("solid") == true
        }
        return true
    }

    private func downloadDirectURLMeshesConcurrently(entryID: String, meshURLMap: [String: String]) async -> [String: Data] {
        let pairs = Array(meshURLMap.prefix(96))
        guard !pairs.isEmpty else { return [:] }

        var results: [String: Data] = [:]
        var completed = 0
        var totalBytes = 0
        let maxTotalBytes = 26 * 1024 * 1024

        await withTaskGroup(of: (String, Data?).self) { group in
            for (assetKey, urlStr) in pairs {
                group.addTask { [session] in
                    guard let url = URL(string: urlStr) else { return (assetKey, nil) }
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 9
                    if let (file, resp) = try? await session.download(for: req),
                               let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxTotalBytes,
                               let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                       let http = resp as? HTTPURLResponse,
                       (200..<300).contains(http.statusCode),
                       Self.isLikelyMeshData(data, path: assetKey) {
                        return (assetKey, data)
                    }
                    return (assetKey, nil)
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

    public nonisolated func resolveMeshPaths(needed: [String], urdfDir: String, repoPaths: [String], preservePaths: Bool = false) -> [String: String] {
        let supportedExts: Set<String> = ["stl", "obj", "dae"]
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

            if !urdfDir.isEmpty {
                let rel = normalizeRelPath(urdfDir + "/" + cleaned)
                if let hit = byLowerPath[rel.lowercased()] {
                    out[preservePaths ? raw : (hit as NSString).lastPathComponent] = hit
                    continue
                }
            }
            if let hit = meshRepoPaths.first(where: { $0.lowercased().hasSuffix(cleaned.lowercased()) }) {
                out[preservePaths ? raw : (hit as NSString).lastPathComponent] = hit
                continue
            }
            if let candidates = byLowerBase[lowerBase], !candidates.isEmpty, !preservePaths || candidates.count == 1 {
                let best = pickClosestPath(candidates: candidates, near: urdfDir)
                out[preservePaths ? raw : (best as NSString).lastPathComponent] = best
                continue
            }
            if let candidates = byLowerStem[lowerStem], !candidates.isEmpty, !preservePaths || candidates.count == 1 {
                let best = pickClosestPath(candidates: candidates, near: urdfDir)
                out[preservePaths ? raw : (best as NSString).lastPathComponent] = best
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

    // MARK: - Network Helpers (Multi-Mirror Failover)

    private func orderedHFHosts() -> [String] {
        switch AppPreferences.shared.hubMirrorPolicy {
        case .chinaAccelerated:
            return ["https://hf-mirror.com", "https://huggingface.co"]
        case .globalDirect:
            return ["https://huggingface.co", "https://hf-mirror.com"]
        case .auto:
            return preferredHFBase == "https://hf-mirror.com"
                ? ["https://hf-mirror.com", "https://huggingface.co"]
                : ["https://huggingface.co", "https://hf-mirror.com"]
        }
    }

    private nonisolated static func githubMirrorURLs(repoID: String, branch: String, path: String) -> [String] {
        let encoded = encodePathStatic(path)
        let rawPolicy = UserDefaults.standard.string(forKey: AppPreferences.Keys.mirrorPolicy) ?? "auto"
        if rawPolicy == HubMirrorPolicy.globalDirect.rawValue {
            return [
                "https://raw.githubusercontent.com/\(repoID)/\(branch)/\(encoded)",
                "https://cdn.jsdelivr.net/gh/\(repoID)@\(branch)/\(encoded)",
                "https://ghfast.top/https://raw.githubusercontent.com/\(repoID)/\(branch)/\(encoded)"
            ]
        }
        return [
            "https://cdn.jsdelivr.net/gh/\(repoID)@\(branch)/\(encoded)",
            "https://raw.githubusercontent.com/\(repoID)/\(branch)/\(encoded)",
            "https://ghfast.top/https://raw.githubusercontent.com/\(repoID)/\(branch)/\(encoded)"
        ]
    }

    private func fetchGitHubFileMultiMirror(repoID: String, branch: String, path: String) async throws -> Data {
        let urls = Self.githubMirrorURLs(repoID: repoID, branch: branch, path: path)
        var lastErr: Error?
        for u in urls {
            do {
                return try await fetchData(urlString: u, timeout: 9)
            } catch {
                lastErr = error
            }
        }
        throw lastErr ?? NSError(domain: "TwinDeckHub", code: -3, userInfo: [NSLocalizedDescriptionKey: "无法从镜像下载 \(path)"])
    }

    private func fetchGitHubTree(repoID: String, branch: String) async throws -> [String] {
        let key = "\(repoID)@\(branch)"
        if let cached = githubTreeCache[key] { return cached }

        let url = "https://api.github.com/repos/\(repoID)/git/trees/\(branch)?recursive=1"
        let data = try await fetchData(urlString: url, timeout: 9)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tree = json["tree"] as? [[String: Any]] else {
            return []
        }
        let paths = tree.compactMap { $0["path"] as? String }
        githubTreeCache[key] = paths
        return paths
    }

    private func fetchData(urlString: String, timeout: TimeInterval = 10) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "TwinDeckHub", code: -10, userInfo: [NSLocalizedDescriptionKey: "URL 格式无效: \(urlString)"])
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "TwinDeckHub", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) (\(url.host ?? ""))"])
        }
        return data
    }

    private nonisolated static func encodePathStatic(_ path: String) -> String {
        path.split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
    }

    private func encodePath(_ path: String) -> String {
        Self.encodePathStatic(path)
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
