// Created by a

import SwiftUI

struct AddLocalProjectSheet: View {
    @Bindable var state: AppState
    let setup: PendingLocalProjectSetup
    @Environment(\.dismiss) private var dismiss

    private static let customTag = "__custom__"

    @State private var selectedOption: String = LocalProjectSkillDirectoryPreset.all.first?.relativePath ?? ".agents/skills"
    @State private var customRelativePath: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("添加本地项目")
                    .font(.headline)
                Text("该目录下尚未发现已有的 skills 目录，请选择要关联并自动创建的子目录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            Form {
                Section("项目目录") {
                    LabeledContent("项目名称") {
                        Text(setup.projectName)
                    }
                    LabeledContent("项目路径") {
                        Text(setup.projectURL.path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }

                Section("Skills 目录") {
                    Picker("目录类型", selection: $selectedOption) {
                        ForEach(LocalProjectSkillDirectoryPreset.all) { preset in
                            Text("\(preset.label)（\(preset.relativePath)）")
                                .tag(preset.relativePath)
                        }
                        Divider()
                        Text("自定义相对路径…")
                            .tag(Self.customTag)
                    }

                    if selectedOption == Self.customTag {
                        TextField("相对路径", text: $customRelativePath, prompt: Text("例如 .opencode/skills"))
                            .font(.body.monospaced())
                    }

                    LabeledContent("将创建并关联") {
                        Text(previewTargetPath)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消") {
                    cancel()
                }
                .keyboardShortcut(.cancelAction)
                Button("创建并添加") {
                    confirm()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(effectiveRelativePath.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 480, height: 390)
    }

    private var effectiveRelativePath: String {
        if selectedOption == Self.customTag {
            return customRelativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return selectedOption
    }

    private var selectedToolLabel: String? {
        LocalProjectSkillDirectoryPreset.all.first { $0.relativePath == selectedOption }?.label
    }

    private var previewTargetPath: String {
        let base = setup.projectURL.path
        guard !effectiveRelativePath.isEmpty else {
            return base
        }
        return "\(base)/\(effectiveRelativePath)"
    }

    private func cancel() {
        state.pendingLocalProjectSetup = nil
        dismiss()
    }

    private func confirm() {
        let succeeded = state.confirmAddingLocalProject(
            projectURL: setup.projectURL,
            relativePath: effectiveRelativePath,
            toolLabel: selectedToolLabel
        )
        if succeeded {
            dismiss()
        }
    }
}

#Preview("默认预设") {
    AddLocalProjectSheet(
        state: AppState.mock(),
        setup: PendingLocalProjectSetup(projectURL: URL(fileURLWithPath: "/Users/demo/Projects/web-app", isDirectory: true))
    )
}

#Preview("空状态") {
    AddLocalProjectSheet(
        state: AppState.empty(),
        setup: PendingLocalProjectSetup(projectURL: URL(fileURLWithPath: "/Users/demo/Projects/new-app", isDirectory: true))
    )
}
