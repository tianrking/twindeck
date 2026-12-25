import SwiftUI

public struct ProfileEditorView: View {
    @ObservedObject var coordinator: AppCoordinator
    let originalPackage: ProfilePackage
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: Int = 0
    @State private var manifestJSON: String = ""
    @State private var scriptText: String = ""
    @State private var validationMessage: String?
    @State private var validationIsError: Bool = false

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("编辑内容", selection: $selectedTab) {
                    Text("Manifest JSON").tag(0)
                    Text("脚本 (\(originalPackage.manifest.runtime.rawValue.uppercased()))").tag(1)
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

                if selectedTab == 0 {
                    TextEditor(text: $manifestJSON)
                        .font(.system(.caption, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(8)
                } else {
                    TextEditor(text: $scriptText)
                        .font(.system(.caption, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(8)
                }
            }
            .navigationTitle("编辑配置包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("校验") {
                        _ = buildAndValidate()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("热加载") {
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
            }
        }
    }

    private func buildAndValidate() -> ProfilePackage? {
        do {
            guard let data = manifestJSON.data(using: .utf8) else {
                throw ManifestValidationError.emptyField("manifestJSON")
            }
            let manifest = try ProfilePackage.jsonDecoder.decode(ProfileManifest.self, from: data)
            try ManifestValidator.validate(manifest)

            switch manifest.runtime {
            case .lua:
                try LuaScriptEngine().validateSyntax(scriptText)
            case .js:
                try JSScriptEngine().validateSyntax(scriptText)
            case .none:
                break
            }

            let updated = ProfilePackage(
                formatVersion: 1,
                manifest: manifest,
                script: scriptText,
                revision: ProfilePackage.makeRevision(),
                updatedAt: Date(),
                source: .editor
            )
            validationIsError = false
            validationMessage = "校验通过（Schema 与脚本语法均无误）"
            return updated
        } catch {
            validationIsError = true
            validationMessage = error.localizedDescription
            return nil
        }
    }
}
