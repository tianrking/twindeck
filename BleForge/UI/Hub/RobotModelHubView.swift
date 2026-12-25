import SwiftUI

public struct RobotModelHubView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var hub = RobotModelHub.shared
    @ObservedObject private var l10n = LocalizationManager.shared
    let onOpenWorkbench: () -> Void

    @State private var selectedProvider: HubSearchProvider = .featured
    @State private var selectedCategory: String = "全部"
    @State private var searchText: String = ""
    @State private var showAddSourceSheet: Bool = false

    public init(coordinator: AppCoordinator, onOpenWorkbench: @escaping () -> Void = {}) {
        self.coordinator = coordinator
        self.onOpenWorkbench = onOpenWorkbench
    }

    private var activeCategories: [String] {
        switch selectedProvider {
        case .featured: return HubFeaturedCatalog.categories
        case .nvidiaIsaac, .robotDescriptions: return HubFeaturedCatalog.registryCategories
        default: return []
        }
    }

    private var displayedEntries: [HubRobotEntry] {
        let base: [HubRobotEntry]
        switch selectedProvider {
        case .featured:
            base = hub.featuredEntries
        case .nvidiaIsaac:
            base = hub.nvidiaIsaacEntries
        case .robotDescriptions:
            base = hub.robotDescriptionsEntries
        case .huggingFace:
            base = hub.huggingFaceResults
        case .github:
            base = hub.githubResults
        case .downloaded:
            base = hub.downloadedEntries()
        case .custom:
            base = hub.customEntries
        }

        let isLocalFilterable = (selectedProvider != .huggingFace && selectedProvider != .github)
        return base.filter { entry in
            if !activeCategories.isEmpty && selectedCategory != "全部" && entry.category != selectedCategory {
                return false
            }
            if isLocalFilterable {
                let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !q.isEmpty {
                    let match = entry.name.lowercased().contains(q)
                        || entry.organization.lowercased().contains(q)
                        || entry.summary.lowercased().contains(q)
                        || entry.repoID.lowercased().contains(q)
                        || entry.tags.contains(where: { $0.lowercased().contains(q) })
                    if !match { return false }
                }
            }
            return true
        }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    offlineCacheBanner
                    providerPickerBar

                    if selectedProvider == .nvidiaIsaac {
                        nvidiaIsaacNoticeBanner
                        categoryFilterBar
                    } else if selectedProvider == .featured || selectedProvider == .robotDescriptions {
                        categoryFilterBar
                    } else if selectedProvider == .huggingFace {
                        quickOnlineSearchChips(
                            title: "HuggingFace 社区直搜（自动容灾 huggingface.co ↔ hf-mirror.com）",
                            chips: ["PhysicalAI-Robotics", "nvidia", "lerobot", "GR00T", "urdf", "so101", "unitree", "aloha"]
                        ) { q in
                            searchText = q
                            Task { await hub.searchHuggingFace(query: q) }
                        }
                    } else if selectedProvider == .github {
                        quickOnlineSearchChips(
                            title: "GitHub 开源 URDF 仓库直搜（自动扫描 .urdf + .stl/.obj）",
                            chips: ["humanoid", "quadruped", "robot arm", "hexapod", "dexterous hand", "piper", "px4"]
                        ) { q in
                            searchText = q
                            Task { await hub.searchGitHubURDF(query: q) }
                        }
                    }

                    if let err = hub.lastError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(ForgeTheme.warning)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(10)
                        .background(ForgeTheme.warning.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.horizontal, 16)
                    }

                    if hub.isSearchingOnline {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text(selectedProvider == .huggingFace ? "正在实时检索 HuggingFace 社区…" : "正在实时检索 GitHub URDF 仓库…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 36)
                    } else if displayedEntries.isEmpty {
                        emptyStateView
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(displayedEntries) { entry in
                                robotHubCard(entry)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.vertical, 10)
            }
            .background(ForgeTheme.surfaceBackground)
            .navigationTitle(L10n.t("tab.hub"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $searchText,
                prompt: selectedProvider == .huggingFace
                    ? "搜 HuggingFace (如 nvidia / lerobot / so101 / urdf)"
                    : (selectedProvider == .github ? "搜 GitHub URDF 仓库 (如 unitree / arm / spider)" : "搜索机器人名称 / 厂商 / 标签")
            )
            .onSubmit(of: .search) {
                triggerOnlineSearchIfNeeded()
            }
            .onChange(of: selectedProvider) { _, newVal in
                selectedCategory = "全部"
                if newVal == .huggingFace && hub.huggingFaceResults.isEmpty {
                    Task { await hub.searchHuggingFace(query: searchText.isEmpty ? "PhysicalAI-Robotics" : searchText) }
                } else if newVal == .github && hub.githubResults.isEmpty {
                    Task { await hub.searchGitHubURDF(query: searchText.isEmpty ? "robot" : searchText) }
                }
            }
            .onAppear {
                hub.syncOfflineStates(from: coordinator.profiles)
            }
            .onChange(of: coordinator.profiles.count) { _, _ in
                hub.syncOfflineStates(from: coordinator.profiles)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if selectedProvider == .huggingFace || selectedProvider == .github {
                        Button {
                            triggerOnlineSearchIfNeeded()
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                    }
                    Button {
                        showAddSourceSheet = true
                    } label: {
                        Label("添加源", systemImage: "plus.circle.fill")
                    }
                }
            }
            .sheet(isPresented: $showAddSourceSheet) {
                AddCustomHubSourceSheet(hub: hub)
            }
        }
    }

    // MARK: - Top Offline-Map-Style Cache Banner

    private var offlineCacheBanner: some View {
        let downloadedCount = hub.downloadedEntries().count
        let totalBytes = hub.totalOfflineBytes()
        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(ForgeTheme.accent.opacity(0.18))
                    .frame(width: 40, height: 40)
                Image(systemName: "arrow.down.circle.dotted")
                    .font(.title3)
                    .foregroundStyle(ForgeTheme.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("离线机器人模型包管理")
                    .font(.subheadline.weight(.bold))
                Text(downloadedCount > 0
                     ? "已离线下载 \(downloadedCount) 款社区模型 · 占用 \(formatBytes(totalBytes))"
                     : "像下载离线地图一样：搜索 HuggingFace / GitHub 模型，下载后离线 3D 操控")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button {
                showAddSourceSheet = true
            } label: {
                Text("+ 自建源")
                    .font(.caption2.weight(.bold))
            }
            .buttonStyle(.borderedProminent)
            .tint(ForgeTheme.accent)
            .controlSize(.mini)
        }
        .padding(12)
        .background(ForgeTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ForgeTheme.accent.opacity(0.20), lineWidth: 1)
        )
        .padding(.horizontal, 16)
    }

    private var providerPickerBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(HubSearchProvider.allCases) { p in
                    let active = selectedProvider == p
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            selectedProvider = p
                        }
                        ForgeHaptics.light()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: iconForProvider(p))
                                .font(.caption2)
                            Text(p.rawValue)
                                .font(.caption.weight(.semibold))
                            if p == .robotDescriptions {
                                Text("\(hub.robotDescriptionsEntries.count)")
                                    .font(.caption2.monospacedDigit().weight(.bold))
                                    .padding(.horizontal, 5)
                                    .background(active ? Color.white.opacity(0.25) : ForgeTheme.accent.opacity(0.18))
                                    .clipShape(Capsule())
                            } else if p == .nvidiaIsaac {
                                Text("\(hub.nvidiaIsaacEntries.count)")
                                    .font(.caption2.monospacedDigit().weight(.bold))
                                    .padding(.horizontal, 5)
                                    .background(active ? Color.white.opacity(0.25) : Color(hex: "#76B900").opacity(0.22))
                                    .clipShape(Capsule())
                            } else if p == .downloaded {
                                let cnt = hub.downloadedEntries().count
                                if cnt > 0 {
                                    Text("\(cnt)")
                                        .font(.caption2.monospacedDigit().weight(.bold))
                                        .padding(.horizontal, 5)
                                        .background(active ? Color.white.opacity(0.25) : ForgeTheme.success.opacity(0.2))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(active ? ForgeTheme.accent : ForgeTheme.cardBackground)
                        .foregroundStyle(active ? .white : .primary)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().strokeBorder(Color.primary.opacity(active ? 0 : 0.10), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var nvidiaIsaacNoticeBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "cpu.fill")
                .foregroundStyle(Color(hex: "#76B900"))
                .padding(.top, 2)
            Text("NVIDIA Isaac Sim 原包多为 OpenUSD (.usd)，此处已将 Isaac Lab / PhysicalAI 全部标杆机器人映射为官方开源 URDF + STL/OBJ，点下载即可离线 3D 控制。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: "#76B900").opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
    }

    private var categoryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(activeCategories, id: \.self) { cat in
                    let active = selectedCategory == cat
                    Button {
                        selectedCategory = cat
                        ForgeHaptics.light()
                    } label: {
                        Text(cat)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(active ? Color(hex: "#76B900").opacity(0.22) : Color.primary.opacity(0.05))
                            .foregroundStyle(active ? Color(hex: "#76B900") : .secondary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func quickOnlineSearchChips(title: String, chips: [String], onTap: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chips, id: \.self) { chip in
                        Button {
                            ForgeHaptics.light()
                            onTap(chip)
                        } label: {
                            Text("#\(chip)")
                                .font(.caption2.monospaced().weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(ForgeTheme.accent.opacity(0.14))
                                .foregroundStyle(ForgeTheme.accent)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private var emptyStateView: some View {
        switch selectedProvider {
        case .downloaded:
            ContentUnavailableView(
                "还没有离线下载的社区模型",
                systemImage: "arrow.down.circle",
                description: Text("切到「精选库」、「HuggingFace」或「GitHub URDF」挑选任意机器人点击下载，即可离线使用 3D 控制。")
            )
            .padding(.top, 30)
        case .custom:
            ContentUnavailableView {
                Label("还没有自建模型源", systemImage: "plus.square.dashed")
            } description: {
                Text("点击右上角「+ 添加源」，即可把自己的 GitHub URDF 仓库、HuggingFace 仓库、直连 .urdf/.tdpkg URL 或团队 JSON 目录源加进来。")
            } actions: {
                Button("立即添加自定义源") { showAddSourceSheet = true }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 24)
        default:
            ContentUnavailableView.search(text: searchText)
                .padding(.top, 30)
        }
    }

    // MARK: - Robot Card (Offline-Map-Style Download / Load)

    private func robotHubCard(_ entry: HubRobotEntry) -> some View {
        let dlState = hub.state(for: entry)
        let tint = badgeColor(for: entry)

        return ForgeCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(tint.opacity(0.16))
                            .frame(width: 44, height: 44)
                        Image(systemName: iconForCategory(entry.category))
                            .font(.title3)
                            .foregroundStyle(tint)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.name)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(2)

                        HStack(spacing: 6) {
                            Text(entry.organization)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(tint)
                            Text("·")
                                .foregroundStyle(.secondary)
                            Text(entry.dofHint)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if let cnt = entry.starsOrDownloads, cnt > 0 {
                                Text("· ★\(cnt >= 1000 ? String(format: "%.1fK", Double(cnt)/1000) : "\(cnt)")")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer()
                }

                Text(entry.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)

                // Download progress or action footer
                switch dlState {
                case .downloading(let progress, let stage):
                    VStack(alignment: .leading, spacing: 5) {
                        ProgressView(value: progress)
                            .tint(ForgeTheme.accent)
                        HStack {
                            Text(stage)
                                .font(.caption2.monospaced())
                                .foregroundStyle(ForgeTheme.accent)
                                .lineLimit(1)
                            Spacer()
                            Text("\(Int(progress * 100))%")
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(ForgeTheme.accent)
                        }
                    }

                case .downloaded(let profileID, let sizeBytes, let meshCount):
                    HStack(spacing: 8) {
                        Label("已离线 · \(formatBytes(sizeBytes))\(meshCount > 0 ? " · \(meshCount) 网格" : "")", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(ForgeTheme.success)
                        Spacer()
                        Button(role: .destructive) {
                            hub.deleteOfflineCache(for: entry, coordinator: coordinator)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            if let pkg = coordinator.profiles.first(where: { $0.manifest.id == profileID }) {
                                _ = coordinator.applyHotReload(pkg, silentBanner: false, persist: false)
                                ForgeHaptics.notify(.success)
                                onOpenWorkbench()
                            }
                        } label: {
                            Label("加载控制", systemImage: "play.fill")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ForgeTheme.success)
                        .controlSize(.small)
                    }

                case .failed(let reason):
                    HStack(spacing: 8) {
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(ForgeTheme.danger)
                            .lineLimit(2)
                        Spacer()
                        Button("重试下载") {
                            Task { await hub.downloadAndInstall(entry, coordinator: coordinator) }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(ForgeTheme.warning)
                        .controlSize(.small)
                    }

                case .notDownloaded:
                    HStack(spacing: 8) {
                        Text(entry.sourceKind.badgeText)
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.14))
                            .foregroundStyle(tint)
                            .clipShape(Capsule())

                        Text(String(format: "约 %.1f MB", entry.estimatedSizeMB))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)

                        Spacer()

                        if entry.isUserAdded {
                            Button(role: .destructive) {
                                hub.removeCustomEntry(entry)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Button {
                            Task { await hub.downloadAndInstall(entry, coordinator: coordinator) }
                        } label: {
                            Label("下载模型", systemImage: "arrow.down.circle.fill")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ForgeTheme.accent)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func triggerOnlineSearchIfNeeded() {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedProvider == .huggingFace {
            Task { await hub.searchHuggingFace(query: q.isEmpty ? "lerobot" : q) }
        } else if selectedProvider == .github {
            Task { await hub.searchGitHubURDF(query: q.isEmpty ? "robot" : q) }
        }
    }

    private func iconForProvider(_ p: HubSearchProvider) -> String {
        switch p {
        case .featured: return "star.fill"
        case .nvidiaIsaac: return "cpu.fill"
        case .robotDescriptions: return "books.vertical.fill"
        case .huggingFace: return "sparkles"
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .downloaded: return "arrow.down.circle.fill"
        case .custom: return "folder.badge.plus"
        }
    }

    private func iconForCategory(_ cat: String) -> String {
        if cat.contains("灵巧手") || cat.contains("夹爪") { return "hand.raised.fingers.spread.fill" }
        if cat.contains("人形") || cat.contains("移动操作") { return "figure.walk" }
        if cat.contains("四足") || cat.contains("足式") { return "pawprint.fill" }
        if cat.contains("载具") || cat.contains("无人机") || cat.contains("底盘") { return "airplane.circle.fill" }
        return "wrench.and.screwdriver.fill"
    }

    private func badgeColor(for entry: HubRobotEntry) -> Color {
        let org = entry.organization.lowercased()
        if org.contains("nvidia") { return Color(hex: "#76B900") }
        if org.contains("huggingface") || org.contains("hf ") { return Color(hex: "#F59E0B") }
        if org.contains("unitree") { return ForgeTheme.accent }
        if org.contains("自定义") { return ForgeTheme.luaBadge }
        return Color(hex: "#0EA5E9")
    }

    private func formatBytes(_ bytes: Int) -> String {
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
        }
        return String(format: "%.0f KB", max(1, Double(bytes) / 1024.0))
    }
}

// MARK: - Add Custom User Source Sheet ("也可以加进来自己的")

public struct AddCustomHubSourceSheet: View {
    @ObservedObject var hub: RobotModelHub
    @Environment(\.dismiss) private var dismiss

    enum SourceTab: String, CaseIterable, Identifiable {
        case github = "GitHub URDF"
        case huggingFace = "HuggingFace"
        case directURL = "直连 URL"
        case catalogJSON = "JSON 目录源"
        var id: String { rawValue }
    }

    @State private var tab: SourceTab = .github
    @State private var name: String = ""
    @State private var repoOrURL: String = ""
    @State private var branch: String = "main"
    @State private var urdfPath: String = ""
    @State private var hfIsDataset: Bool = false
    @State private var isImportingIndex: Bool = false
    @State private var feedback: String?

    public var body: some View {
        NavigationStack {
            Form {
                Section("来源类型") {
                    Picker("类型", selection: $tab) {
                        ForEach(SourceTab.allCases) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if tab == .github {
                    Section("添加任意 GitHub URDF 仓库") {
                        TextField("显示名称（可选，如 我的六足机器人）", text: $name)
                        TextField("仓库地址（如 owner/repo 或完整 URL）", text: $repoOrURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("分支（默认 main / master）", text: $branch)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("URDF 路径（留空则自动扫描仓库内 .urdf）", text: $urdfPath)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } else if tab == .huggingFace {
                    Section("添加任意 HuggingFace 机器人仓库") {
                        TextField("显示名称（可选）", text: $name)
                        TextField("仓库 ID（如 nvidia/GR00T-N1.5-3B 或 lerobot/...）", text: $repoOrURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Toggle("这是 Dataset（数据集）仓库", isOn: $hfIsDataset)
                    }
                } else if tab == .directURL {
                    Section("添加直连 .urdf / .tdpkg / .blepkg URL") {
                        TextField("显示名称（可选）", text: $name)
                        TextField("https://.../robot.urdf 或 robot.tdpkg", text: $repoOrURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } else {
                    Section("订阅自定义 JSON 机器人目录源") {
                        TextField("https://.../twindeck-catalog.json", text: $repoOrURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Text("目录 JSON 为 HubRobotEntry 数组格式，导入后团队所有自研机器人都会出现在「我的自建源」中供一键离线下载。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if let feedback {
                    Section {
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(ForgeTheme.accent)
                    }
                }
            }
            .navigationTitle("添加自定义机器人源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isImportingIndex ? "导入中…" : "添加") {
                        handleSubmit()
                    }
                    .disabled(repoOrURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isImportingIndex)
                }
            }
        }
    }

    private func handleSubmit() {
        let input = repoOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }

        switch tab {
        case .github:
            hub.addCustomGitHubRepo(repoID: input, branch: branch, urdfPath: urdfPath, name: name)
            ForgeHaptics.notify(.success)
            dismiss()
        case .huggingFace:
            hub.addCustomHuggingFaceRepo(repoID: input, isDataset: hfIsDataset, name: name)
            ForgeHaptics.notify(.success)
            dismiss()
        case .directURL:
            hub.addCustomDirectURL(urlString: input, name: name)
            ForgeHaptics.notify(.success)
            dismiss()
        case .catalogJSON:
            isImportingIndex = true
            Task {
                defer { isImportingIndex = false }
                do {
                    let count = try await hub.importCustomCatalogIndex(urlString: input)
                    feedback = "成功导入 \(count) 款自定义机器人！"
                    ForgeHaptics.notify(.success)
                    dismiss()
                } catch {
                    feedback = "导入失败: \(error.localizedDescription)"
                    ForgeHaptics.notify(.error)
                }
            }
        }
    }
}
