import SwiftUI
import UniformTypeIdentifiers

public struct ProfileLibraryView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var showImporter = false
    @State private var editingPackage: ProfilePackage?
    @State private var importError: String?

    public var body: some View {
        NavigationStack {
            List {
                Section("通道 3：单文件 .blepkg / AirDrop / iCloud") {
                    HStack {
                        Label(
                            coordinator.iCloudSyncAvailable ? "iCloud Drive 自动同步已启用" : "本地文件库 (支持文件 App 共享)",
                            systemImage: coordinator.iCloudSyncAvailable ? "icloud.fill" : "folder.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(coordinator.iCloudSyncAvailable ? ForgeTheme.success : .secondary)
                        Spacer()
                    }

                    Button {
                        showImporter = true
                    } label: {
                        Label("从文件 App 导入 .blepkg / .json", systemImage: "square.and.arrow.down")
                    }

                    if let importError {
                        Text(importError)
                            .font(.caption)
                            .foregroundStyle(ForgeTheme.danger)
                    }
                }

                Section("已加载的配置方案 (\(coordinator.profiles.count))") {
                    ForEach(coordinator.profiles) { pkg in
                        profileRow(pkg)
                    }
                }

                if !coordinator.reloadEvents.isEmpty {
                    Section("最近热重载记录") {
                        ForEach(coordinator.reloadEvents.prefix(10)) { event in
                            HStack(spacing: 10) {
                                Image(systemName: event.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                    .foregroundStyle(event.succeeded ? ForgeTheme.success : ForgeTheme.danger)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(event.profileID) · \(event.revision)")
                                        .font(.caption.monospaced())
                                        .lineLimit(1)
                                    Text(event.succeeded ? "来源: \(event.source.displayName)" : (event.errorMessage ?? "失败"))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("配置库")
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.bleForgeProfile, .json, .data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        do {
                            try coordinator.importPackageFile(url: url)
                            importError = nil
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
        }
    }

    @ViewBuilder
    private func profileRow(_ pkg: ProfilePackage) -> some View {
        let isActive = pkg.manifest.id == coordinator.activePackage.manifest.id
        let exportURL = coordinator.exportTemporaryPackageURL(pkg)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(pkg.manifest.name)
                            .font(.subheadline.weight(.semibold))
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
                    Text("\(pkg.manifest.runtime.rawValue.uppercased()) · rev \(pkg.revision) · \(pkg.source.displayName)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    if let desc = pkg.manifest.description, !desc.isEmpty {
                        Text(desc)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
            }

            HStack(spacing: 10) {
                Button(isActive ? "重新热加载" : "启用面板") {
                    coordinator.applyHotReload(pkg)
                }
                .buttonStyle(.borderedProminent)
                .tint(isActive ? ForgeTheme.success : ForgeTheme.accent)
                .controlSize(.mini)

                Button("编辑") {
                    editingPackage = pkg
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("AirDrop / 导出", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Spacer()

                if pkg.source != .builtin {
                    Button(role: .destructive) {
                        coordinator.deleteProfile(pkg)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
