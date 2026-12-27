import SwiftUI

public struct ProfileEditorView: View {
    @ObservedObject var coordinator: AppCoordinator
    let originalPackage: ProfilePackage
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: Int = 0
    @State private var manifestJSON: String = ""
    @State private var scriptText: String = ""
    @State private var urdfText: String = ""
    @State private var validationMessage: String?
    @State private var validationIsError: Bool = false

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker(L10n.bi("编辑内容", "Edit"), selection: $selectedTab) {
                    Text("Manifest").tag(0)
                    Text(originalPackage.manifest.runtime.rawValue.uppercased()).tag(1)
                    Text("URDF").tag(2)
                    Text(L10n.bi("模型结构", "Inspector")).tag(3)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if let msg = validationMessage {
                    HStack(spacing: 8) {
                        Image(systemName: validationIsError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                        Text(msg)
                            .font(.caption)
                        Spacer()
                    }
                    .padding(10)
                    .foregroundStyle(validationIsError ? ForgeTheme.danger : ForgeTheme.success)
                    .background((validationIsError ? ForgeTheme.danger : ForgeTheme.success).opacity(0.12))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                switch selectedTab {
                case 0:
                    TextEditor(text: $manifestJSON)
                        .font(.system(.caption, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(8)
                case 1:
                    TextEditor(text: $scriptText)
                        .font(.system(.caption, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(8)
                case 2:
                    if urdfText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(spacing: 10) {
                            Spacer()
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text(L10n.bi("当前模型使用内置官方 STL 装配；你也可以粘贴标准 ROS URDF XML 在此热加载为自定义模型。", "This model uses built-in official STLs. You can also paste standard ROS URDF XML here to hot-reload as a custom rig."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                            TextEditor(text: $urdfText)
                                .font(.system(.caption, design: .monospaced))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .frame(minHeight: 220)
                                .padding(8)
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
                                .padding(.horizontal, 16)
                            Spacer()
                        }
                    } else {
                        TextEditor(text: $urdfText)
                            .font(.system(.caption, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .padding(8)
                    }
                default:
                    inspectorList
                }
            }
            .navigationTitle(L10n.bi("编辑与查看配置", "Inspect & Edit Config"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.bi("关闭", "Close")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.bi("校验", "Validate")) {
                        _ = buildAndValidate()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.bi("热加载", "Hot-Reload")) {
                        if let pkg = buildAndValidate() {
                            if case .success = coordinator.applyHotReload(pkg) {
                                dismiss()
                            }
                        }
                    }
                }
            }
            .onAppear {
                if let data = try? ProfilePackage.jsonEncoder.encode(originalPackage.manifest),
                   let str = String(data: data, encoding: .utf8) {
                    manifestJSON = str
                }
                scriptText = originalPackage.script
                urdfText = originalPackage.urdf ?? ""
            }
        }
    }

    private var inspectorList: some View {
        let rig = (!urdfText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (try? URDFParser.parse(xmlString: urdfText))
            : nil) ?? originalPackage.resolvedCustomRig()
        let assets = originalPackage.assets ?? [:]
        let jointSpecs = originalPackage.effectiveJointSpecs()

        return List {
            Section(L10n.bi("模型资产与网格 (保留真实 STL/OBJ/DAE)", "3D Mesh Assets (Real STL/OBJ/DAE)")) {
                LabeledContent(L10n.bi("嵌入资产数", "Embedded Assets"), value: "\(assets.count)")
                if let rig {
                    let totalMass = rig.links.reduce(0.0) { $0 + ($1.inertial?.mass ?? 0) }
                    LabeledContent(L10n.bi("连杆 / 关节数", "Links / Joints"), value: "\(rig.links.count) / \(rig.joints.count)")
                    if totalMass > 0 {
                        LabeledContent(L10n.bi("总质量 (URDF Inertial)", "Total Mass (Inertial)"), value: String(format: "%.2f kg", totalMass))
                    }
                    LabeledContent(L10n.bi("碰撞体定义", "Collision Shapes"), value: "\(rig.links.reduce(0) { $0 + ($1.collisions?.count ?? 0) })")
                } else {
                    LabeledContent(L10n.bi("内置模型类型", "Built-in Model"), value: originalPackage.manifest.model3D?.displayName ?? "None")
                }
                ForEach(assets.keys.sorted(), id: \.self) { key in
                    let bytes = assets[key]?.count ?? 0
                    HStack {
                        Text(key).font(.caption.monospaced())
                        Spacer()
                        Text(bytes >= 1024 ? "\(bytes / 1024) KB" : "\(bytes) B")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section(L10n.bi("可控关节与限位 (\(jointSpecs.count))", "Controllable Joints & Limits (\(jointSpecs.count))")) {
                ForEach(jointSpecs) { j in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(j.label).font(.caption.weight(.semibold))
                            Text(j.id).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(String(format: "[%.2f .. %.2f] %@", j.min, j.max, j.unit ?? "°"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func buildAndValidate() -> ProfilePackage? {
        do {
            guard let data = manifestJSON.data(using: .utf8) else {
                throw ManifestValidationError.emptyField("manifestJSON")
            }
            var manifest = try ProfilePackage.jsonDecoder.decode(ProfileManifest.self, from: data)
            try ManifestValidator.validate(manifest)

            switch manifest.runtime {
            case .lua:
                try LuaScriptEngine().validateSyntax(scriptText)
            case .js:
                try JSScriptEngine().validateSyntax(scriptText)
            case .none:
                break
            }

            let trimmedURDF = urdfText.trimmingCharacters(in: .whitespacesAndNewlines)
            var finalURDF: String? = nil
            if !trimmedURDF.isEmpty {
                _ = try URDFParser.parse(xmlString: trimmedURDF)
                finalURDF = trimmedURDF
                if manifest.model3D == nil {
                    manifest.model3D = .custom
                }
            }

            // Preserve downloaded STL/OBJ/DAE assets & customRig when editing!
            let updated = ProfilePackage(
                formatVersion: originalPackage.formatVersion,
                manifest: manifest,
                script: scriptText,
                urdf: finalURDF,
                assets: originalPackage.assets,
                revision: ProfilePackage.makeRevision(),
                updatedAt: Date(),
                source: .editor
            )
            validationIsError = false
            validationMessage = L10n.bi(
                "校验通过（已完整保留 \(originalPackage.assets?.count ?? 0) 个 3D 网格资产）",
                "Validated (preserved \(originalPackage.assets?.count ?? 0) 3D mesh assets)"
            )
            return updated
        } catch {
            validationIsError = true
            validationMessage = error.localizedDescription
            return nil
        }
    }
}
