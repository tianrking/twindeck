import SwiftUI
import UniformTypeIdentifiers

public struct ProfileLibraryView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var hub = RobotModelHub.shared
    @ObservedObject private var l10n = LocalizationManager.shared
    let onOpenWorkbench: () -> Void

    public enum LibrarySegment: String, CaseIterable, Identifiable {
        case installed = "已安装"
        case discover = "在线扩展"
        public var id: String { rawValue }
    }

    @State private var segment: LibrarySegment = .installed
    @State private var hubProvider: HubSearchProvider = .featured
    @State private var showImporter = false
    @State private var showCustomBuilder = false
    @State private var showAddHubSource = false
    @State private var editingPackage: ProfilePackage?
    @State private var importError: String?
    @State private var searchText: String = ""
    @State private var selectedCategory: String = "全部"

    public init(
        coordinator: AppCoordinator,
        initialSegment: LibrarySegment = .installed,
        initialHubProvider: HubSearchProvider = .featured,
        onOpenWorkbench: @escaping () -> Void = {}
    ) {
        self.coordinator = coordinator
        self._segment = State(initialValue: initialSegment)
        self._hubProvider = State(initialValue: initialHubProvider)
        self.onOpenWorkbench = onOpenWorkbench
    }

    private let categoryOrder = ["全部", "社区下载", "动态 URDF / 自定义结构", "NVIDIA 开源机器人", "PX4 经典载具", "自定义 / 热加载", "基础与通用"]

    private func categoryName(for pkg: ProfilePackage) -> String {
        if pkg.manifest.id.hasPrefix("eu.w0x7ce.hub.") {
            return "社区下载"
        }
        if pkg.source != .builtin {
            return "自定义 / 热加载"
        }
        return pkg.manifest.category ?? "基础与通用"
    }

    private func count(for category: String) -> Int {
        if category == "全部" { return coordinator.profiles.count }
        return coordinator.profiles.filter { categoryName(for: $0) == category }.count
    }

    private var filteredProfiles: [ProfilePackage] {
        coordinator.profiles.filter { pkg in
            if selectedCategory != "全部" && categoryName(for: pkg) != selectedCategory {
                return false
            }
            guard !searchText.isEmpty else { return true }
            let q = searchText.lowercased()
            return pkg.manifest.name.lowercased().contains(q)
                || pkg.manifest.id.lowercased().contains(q)
                || categoryName(for: pkg).lowercased().contains(q)
                || (pkg.manifest.model3D?.displayName.lowercased().contains(q) ?? false)
                || (pkg.manifest.description?.lowercased().contains(q) ?? false)
        }
    }

    private var groupedProfiles: [(category: String, items: [ProfilePackage])] {
        let order = ["社区下载", "自定义 / 热加载", "动态 URDF / 自定义结构", "NVIDIA 开源机器人", "PX4 经典载具", "基础与通用"]
        var buckets: [String: [ProfilePackage]] = [:]
        for pkg in filteredProfiles {
            buckets[categoryName(for: pkg), default: []].append(pkg)
        }
        var result: [(String, [ProfilePackage])] = []
        for key in order {
            if let items = buckets.removeValue(forKey: key), !items.isEmpty {
                result.append((key, items))
            }
        }
        for key in buckets.keys.sorted() {
            if let items = buckets[key], !items.isEmpty {
                result.append((key, items))
            }
        }
        return result
    }

    private var searchPrompt: String {
        if segment == .installed {
            return L10n.bi("搜索已安装模型 / Franka / G1 / PX4 / 自定义", "Search installed models, Franka, G1, PX4...")
        }
        if hubProvider == .huggingFace {
            return L10n.bi("搜 HuggingFace 社区 (nvidia / lerobot / GR00T / so101)", "Search HuggingFace (nvidia / lerobot / GR00T / so101)")
        }
        if hubProvider == .github {
            return L10n.bi("搜 GitHub 开源 URDF 仓库 (unitree / kuka / arm / spider)", "Search GitHub URDF repos (unitree / kuka / arm)")
        }
        return L10n.bi("搜索 120+ NVIDIA / URDF / 社区开源机器人", "Search 120+ NVIDIA / URDF / community robots")
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // Unified top 2-mode switcher: Installed Offline Models vs Online Discover & Download
                    Picker("Mode", selection: $segment) {
                        Text(L10n.bi("已安装 (\(coordinator.profiles.count))", "Installed (\(coordinator.profiles.count))")).tag(LibrarySegment.installed)
                        Text(L10n.bi("在线扩展 (120+)", "Online Hub (120+)")).tag(LibrarySegment.discover)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)

                    if segment == .installed {
                        installedLibraryContent
                    } else {
                        RobotModelHubContentView(
                            coordinator: coordinator,
                            searchText: $searchText,
                            selectedProvider: $hubProvider,
                            showAddSourceSheet: $showAddHubSource,
                            onOpenWorkbench: onOpenWorkbench
                        )
                    }
                }
                .padding(.vertical, 10)
            }
            .background(ForgeTheme.surfaceBackground)
            .navigationTitle(L10n.t("library.title"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: searchPrompt)
            .onSubmit(of: .search) {
                guard segment == .discover else { return }
                let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                if hubProvider == .huggingFace {
                    Task { await hub.searchHuggingFace(query: q.isEmpty ? "PhysicalAI-Robotics" : q) }
                } else if hubProvider == .github {
                    Task { await hub.searchGitHubURDF(query: q.isEmpty ? "robot" : q) }
                }
            }
            .onAppear {
                hub.syncOfflineStates(from: coordinator.profiles)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showCustomBuilder = true
                        } label: {
                            Label(L10n.t("library.custom_wizard"), systemImage: "plus.square.on.square")
                        }
                        Button {
                            showImporter = true
                        } label: {
                            Label(L10n.t("library.import_urdf"), systemImage: "square.and.arrow.down")
                        }
                        Divider()
                        Button {
                            showAddHubSource = true
                        } label: {
                            Label("添加 GitHub / HuggingFace / URL 源", systemImage: "globe.badge.chevron.backward")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.bleForgeProfile, .xml, .json, .data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        do {
                            try coordinator.importPackageFile(url: url)
                            importError = nil
                            onOpenWorkbench()
                        } catch {
                            importError = "导入失败: \(error.localizedDescription)"
                        }
                    }
                case .failure(let error):
                    importError = "选择文件失败: \(error.localizedDescription)"
                }
            }
            .sheet(item: $editingPackage) { pkg in
                ProfileEditorView(coordinator: coordinator, originalPackage: pkg)
            }
            .sheet(isPresented: $showCustomBuilder) {
                CustomProfileBuilderSheet(coordinator: coordinator)
            }
            .sheet(isPresented: $showAddHubSource) {
                AddCustomHubSourceSheet(hub: hub)
            }
        }
    }

    @ViewBuilder
    private var installedLibraryContent: some View {
        let downloadedCount = coordinator.profiles.filter { $0.manifest.id.hasPrefix("eu.w0x7ce.hub.") }.count
        let totalBytes = hub.totalOfflineBytes()

        // Compact gateway card bridging Installed <-> Online Expansion cleanly
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ForgeTheme.accent.opacity(0.16))
                    .frame(width: 38, height: 38)
                Image(systemName: "globe.americas.fill")
                    .font(.headline)
                    .foregroundStyle(ForgeTheme.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.bi("离线就绪 \(coordinator.profiles.count) 套 · 社区已下 \(downloadedCount) 款", "\(coordinator.profiles.count) Ready Offline · \(downloadedCount) Downloaded"))
                    .font(.caption.weight(.bold))
                Text(downloadedCount > 0
                     ? L10n.bi("离线网格缓存 \(totalBytes >= 1024*1024 ? String(format: "%.1f MB", Double(totalBytes)/(1024*1024)) : "\(max(1, totalBytes/1024)) KB") · 可随时离线 3D 操控", "Offline mesh cache \(totalBytes >= 1024*1024 ? String(format: "%.1f MB", Double(totalBytes)/(1024*1024)) : "\(max(1, totalBytes/1024)) KB") · Ready for 3D control")
                     : L10n.bi("点击右侧探索 NVIDIA Isaac / 百款 URDF / HuggingFace 离线下载", "Browse 120+ NVIDIA Isaac, URDF & HuggingFace robots"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    segment = .discover
                }
                ForgeHaptics.light()
            } label: {
                Text(L10n.bi("下载更多", "Explore"))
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
                .strokeBorder(ForgeTheme.accent.opacity(0.18), lineWidth: 1)
        )
        .padding(.horizontal, 16)

        categoryFilterBar

        if let importError {
            Text(importError)
                .font(.caption)
                .foregroundStyle(ForgeTheme.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
        }

        if groupedProfiles.isEmpty {
            ContentUnavailableView.search(text: searchText)
                .padding(.top, 40)
        } else {
            LazyVStack(spacing: 16, pinnedViews: []) {
                ForEach(groupedProfiles, id: \.category) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(group.category)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(group.items.count) 套")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 4)

                        ForEach(group.items) { pkg in
                            profileCard(pkg)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }

        if !coordinator.reloadEvents.isEmpty {
            reloadHistoryCard
                .padding(.horizontal, 16)
        }
    }

    private var categoryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categoryOrder, id: \.self) { cat in
                    let active = selectedCategory == cat
                    let cnt = count(for: cat)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedCategory = cat
                        }
                        ForgeHaptics.light()
                    } label: {
                        HStack(spacing: 5) {
                            Text(shortCategoryTitle(cat))
                                .font(.caption.weight(.semibold))
                            Text("\(cnt)")
                                .font(.caption2.monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(active ? Color.white.opacity(0.24) : Color.primary.opacity(0.08))
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(active ? ForgeTheme.accent : ForgeTheme.cardBackground)
                        .foregroundStyle(active ? Color.white : Color.primary)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().strokeBorder(Color.primary.opacity(active ? 0 : 0.08), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func shortCategoryTitle(_ cat: String) -> String {
        switch cat {
        case "全部": return L10n.bi("全部", "All")
        case "社区下载": return L10n.bi("社区下载", "Downloaded")
        case "动态 URDF / 自定义结构": return L10n.bi("动态 URDF", "Dynamic URDF")
        case "NVIDIA 开源机器人": return L10n.bi("NVIDIA 机器人", "NVIDIA Robots")
        case "PX4 经典载具": return L10n.bi("PX4 载具", "PX4 Vehicles")
        case "自定义 / 热加载": return L10n.bi("自定义", "Custom")
        case "基础与通用": return L10n.bi("基础与通用", "Generic")
        default: return cat
        }
    }

    private var quickActionsStrip: some View {
        HStack(spacing: 10) {
            Button {
                showCustomBuilder = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.square.on.square")
                    Text(L10n.t("library.custom_wizard"))
                        .font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(ForgeTheme.accent.opacity(0.14))
                .foregroundStyle(ForgeTheme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                showImporter = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.down")
                    Text(L10n.t("library.import_urdf"))
                        .font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(ForgeTheme.cardBackground)
                .foregroundStyle(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func profileCard(_ pkg: ProfilePackage) -> some View {
        let isActive = pkg.manifest.id == coordinator.activePackage.manifest.id
        let exportURL = coordinator.exportTemporaryPackageURL(pkg)
        let cat = categoryName(for: pkg)
        let accent = categoryAccent(cat)
        let jointCount = pkg.effectiveJointSpecs().count

        ForgeCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(accent.opacity(0.16))
                            .frame(width: 44, height: 44)
                        Image(systemName: pkg.manifest.model3D?.symbolName ?? "cpu.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(accent)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(pkg.manifest.name)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                            if isActive {
                                Text("运行中")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(ForgeTheme.success.opacity(0.18))
                                    .foregroundStyle(ForgeTheme.success)
                                    .clipShape(Capsule())
                            }
                        }

                        HStack(spacing: 6) {
                            if let m3d = pkg.manifest.model3D {
                                Label("3D", systemImage: "cube.fill")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(accent.opacity(0.15))
                                    .foregroundStyle(accent)
                                    .clipShape(Capsule())
                                if jointCount > 0 {
                                    Text("\(jointCount) 关节")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(m3d.displayName)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Text(pkg.manifest.runtime.rawValue.uppercased())
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }

                if let desc = pkg.manifest.description, !desc.isEmpty {
                    Text(desc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 8) {
                    Button {
                        ForgeHaptics.medium()
                        _ = coordinator.applyHotReload(pkg, silentBanner: false, persist: false)
                        onOpenWorkbench()
                    } label: {
                        Label(isActive ? L10n.bi("进入工作台", "Open") : L10n.bi("加载控制", "Load 3D"), systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isActive ? ForgeTheme.success : accent)
                    .controlSize(.small)

                    Button(L10n.bi("编辑", "Edit")) {
                        editingPackage = pkg
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Spacer()

                    if pkg.source != .builtin {
                        Button(role: .destructive) {
                            coordinator.deleteProfile(pkg)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private func categoryAccent(_ category: String) -> Color {
        switch category {
        case "社区下载": return ForgeTheme.success
        case "动态 URDF / 自定义结构": return Color(hex: "#06B6D4")
        case "NVIDIA 开源机器人": return Color(hex: "#76B900")
        case "PX4 经典载具": return ForgeTheme.accent
        case "自定义 / 热加载": return ForgeTheme.luaBadge
        default: return ForgeTheme.warning
        }
    }

    private var reloadHistoryCard: some View {
        ForgeCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("最近热重载记录")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                ForEach(coordinator.reloadEvents.prefix(5)) { event in
                    HStack(spacing: 8) {
                        Image(systemName: event.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .font(.caption)
                            .foregroundStyle(event.succeeded ? ForgeTheme.success : ForgeTheme.danger)
                        Text("\(event.profileID) · \(event.source.displayName)")
                            .font(.caption2.monospaced())
                            .lineLimit(1)
                        Spacer()
                    }
                }
            }
        }
    }
}
