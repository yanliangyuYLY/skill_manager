// Created by a

import SwiftUI

struct ProfileEditorSheet: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss

    let context: ProfileEditorContext

    @State private var name: String
    @State private var targetID: String
    @State private var selectedSkillIDs: Set<String>
    @State private var skillQuery = ""

    init(state: AppState, context: ProfileEditorContext) {
        self.state = state
        self.context = context
        _name = State(initialValue: context.initialName)
        let resolvedTargetID: String
        if context.initialTargetID.isEmpty {
            resolvedTargetID = ""
        } else if state.manifest.scanTargets.contains(where: { $0.id == context.initialTargetID }) {
            resolvedTargetID = context.initialTargetID
        } else {
            resolvedTargetID = ""
        }
        _targetID = State(initialValue: resolvedTargetID)
        _selectedSkillIDs = State(initialValue: Set(context.initialSkillIDs))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(context.editingProfileID == nil ? "新建场景预设" : "编辑场景预设")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)

            Divider()

            Form {
                Section("基本信息") {
                    TextField("名称", text: $name, prompt: Text("例如：日常办公组"))
                    Picker("绑定目标", selection: $targetID) {
                        Text("不绑定目标（应用时选择）").tag("")
                        ForEach(state.manifest.scanTargets) { target in
                            Text(target.name).tag(target.id)
                        }
                    }
                }

                Section("包含的 Skills") {
                    Text("已选 \(selectedSummary.skillCount) 个 · \(selectedSummary.formattedTotalTokens)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !duplicateNativeNames.isEmpty {
                        Label(
                            "已选 Skill 的原生名称重复：\(duplicateNativeNames.joined(separator: "、"))",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }

                    TextField("过滤", text: $skillQuery, prompt: Text("过滤名称、简介或标签"))

                    if state.manifest.skills.isEmpty {
                        Text("中心库还没有 Skill")
                            .foregroundStyle(.secondary)
                    } else if visibleSkills.isEmpty {
                        Text("没有匹配的 Skill")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(visibleSkills) { skill in
                            Toggle(isOn: selectionBinding(for: skill.id)) {
                                skillChoiceLabel(skill)
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack(spacing: 12) {
                Text("已选 \(selectedSummary.skillCount) 个 · \(selectedSummary.formattedTotalTokens)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("取消") {
                    state.profileEditorContext = nil
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("保存预设") {
                    state.saveProfile(
                        editingProfileID: context.editingProfileID,
                        name: name,
                        targetID: targetID,
                        skillIDs: Array(selectedSkillIDs)
                    )
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding(16)
        }
        .frame(width: 540, height: 560)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && (targetID.isEmpty || state.manifest.scanTargets.contains { $0.id == targetID })
    }

    private var librarySkills: [SkillItem] {
        state.manifest.skills.values.sorted {
            $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending
        }
    }

    private var visibleSkills: [SkillItem] {
        let query = skillQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return librarySkills }
        return librarySkills.filter { $0.matches(query: query) }
    }

    private var selectedSkills: [SkillItem] {
        librarySkills.filter { selectedSkillIDs.contains($0.id) }
    }

    private var selectedSummary: TokenBudgetSummary {
        TokenBudgetSummary(
            skillCount: selectedSkills.count,
            totalTokens: selectedSkills.reduce(0) { $0 + $1.estimatedTokens }
        )
    }

    private var duplicateNativeNames: [String] {
        var foldersByName: [String: Set<String>] = [:]
        for skill in selectedSkills {
            foldersByName[skill.nativeName, default: []].insert(skill.folderName)
        }
        return foldersByName.compactMap { name, folders in
            folders.count > 1 ? name : nil
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func selectionBinding(for skillID: String) -> Binding<Bool> {
        Binding(
            get: { selectedSkillIDs.contains(skillID) },
            set: { isSelected in
                if isSelected {
                    selectedSkillIDs.insert(skillID)
                } else {
                    selectedSkillIDs.remove(skillID)
                }
            }
        )
    }

    private func skillChoiceLabel(_ skill: SkillItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(skill.folderName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(skill.formattedTokenEstimate)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            if !skill.effectiveSummary.isEmpty {
                Text(skill.effectiveSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

#Preview("新建") {
    let state = AppState.mock()
    let context = ProfileEditorContext(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000011")!,
        editingProfileID: nil,
        initialName: "发布检查预设",
        initialTargetID: "claude-global",
        initialSkillIDs: ["pdf-form-filler"]
    )
    return ProfileEditorSheet(state: state, context: context)
}

#Preview("编辑") {
    let state = AppState.mock()
    state.beginEditingProfile(id: "dev-mode")
    let context = state.profileEditorContext ?? ProfileEditorContext(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000012")!,
        editingProfileID: "dev-mode",
        initialName: "开发工具组",
        initialTargetID: "cursor-global",
        initialSkillIDs: ["swiftui-hig-auditor", "api-doc-generator"]
    )
    return ProfileEditorSheet(state: state, context: context)
}

#Preview("空中心库") {
    let state = AppState.empty()
    let context = ProfileEditorContext(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000013")!,
        editingProfileID: nil,
        initialName: "",
        initialTargetID: state.manifest.scanTargets.first?.id ?? "",
        initialSkillIDs: []
    )
    return ProfileEditorSheet(state: state, context: context)
}
