// Created by a

import SwiftUI

struct ProfileApplySheet: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var mode: ProfileApplyMode
    @State private var selectedTargetID: String

    init(state: AppState, initialMode: ProfileApplyMode = .exact) {
        self.state = state
        _mode = State(initialValue: initialMode)
        let profile = state.pendingProfileApplyID.flatMap { id in
            state.manifest.profiles.first { $0.id == id }
        }
        let bound = profile?.targetID ?? ""
        let resolved: String
        if !bound.isEmpty, state.manifest.scanTargets.contains(where: { $0.id == bound }) {
            resolved = bound
        } else {
            resolved = state.manifest.scanTargets.first?.id ?? ""
        }
        _selectedTargetID = State(initialValue: resolved)
    }

    var body: some View {
        if let plan {
            planContent(plan)
        } else if let profile = currentProfile, state.manifest.scanTargets.isEmpty {
            ContentUnavailableView {
                Label("没有可用的挂载目标", systemImage: "externaldrive.badge.questionmark")
            } description: {
                Text("请先在设置中配置至少一个全局工具或项目目标，再应用「\(profile.name)」。")
            } actions: {
                Button("关闭") {
                    close()
                }
            }
            .frame(width: 560, height: 480)
        } else {
            ContentUnavailableView {
                Label("无法预览预设", systemImage: "square.stack.3d.up.slash")
            } description: {
                Text("这个场景预设可能已被删除。")
            } actions: {
                Button("关闭") {
                    close()
                }
            }
            .frame(width: 560, height: 480)
        }
    }

    private var currentProfile: SkillProfile? {
        guard let profileID = state.pendingProfileApplyID else { return nil }
        return state.manifest.profiles.first { $0.id == profileID }
    }

    private var plan: ProfileApplyPlan? {
        guard let profileID = state.pendingProfileApplyID, !selectedTargetID.isEmpty else { return nil }
        return state.previewProfileApply(profileID: profileID, mode: mode, targetID: selectedTargetID)
    }

    private func planContent(_ plan: ProfileApplyPlan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(plan.profileName)
                    .font(.headline)
                    .lineLimit(1)
                Picker("应用目标", selection: $selectedTargetID) {
                    ForEach(state.manifest.scanTargets) { target in
                        Text(target.name).tag(target.id)
                    }
                }
                .disabled(state.isApplyingProfile)
                Text(targetPath(for: plan))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Picker("应用方式", selection: $mode) {
                    Text("精确切换").tag(ProfileApplyMode.exact)
                    Text("仅追加挂载").tag(ProfileApplyMode.additive)
                }
                .pickerStyle(.segmented)
                .disabled(state.isApplyingProfile)

                Text("当前 \(tokenText(plan.currentTokens)) → 应用后 \(tokenText(plan.projectedTokens))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(deltaLabel(plan.tokenDelta))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                if !plan.duplicateNativeNameConflicts.isEmpty {
                    Label(
                        "应用后同一目标会出现相同原生名称：\(plan.duplicateNativeNameConflicts.joined(separator: "、"))",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    changeGroup(
                        title: "将挂载 (+\(plan.toMountSkillIDs.count))",
                        systemImage: "plus.circle.fill",
                        tint: .green,
                        skillIDs: plan.toMountSkillIDs,
                        footnote: nil
                    )
                    changeGroup(
                        title: "将卸载 (-\(plan.toUnmountSkillIDs.count))",
                        systemImage: "minus.circle.fill",
                        tint: .orange,
                        skillIDs: plan.toUnmountSkillIDs,
                        footnote: "仅移除与中心库一致的目标副本，保留中心库；已修改的漂移副本自动跳过保护。"
                    )
                    changeGroup(
                        title: "保持不变 (\(plan.unchangedSkillIDs.count))",
                        systemImage: "equal.circle",
                        tint: .secondary,
                        skillIDs: plan.unchangedSkillIDs,
                        footnote: nil
                    )
                    if !plan.missingSkillIDs.isEmpty {
                        changeGroup(
                            title: "中心库已缺失 (\(plan.missingSkillIDs.count))",
                            systemImage: "exclamationmark.triangle.fill",
                            tint: .red,
                            skillIDs: plan.missingSkillIDs,
                            footnote: nil
                        )
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            HStack(spacing: 12) {
                if state.isApplyingProfile {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在应用预设…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(plan.hasChanges ? "有待应用的挂载变更" : "没有需要变更的挂载")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button("取消") {
                    close()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(state.isApplyingProfile)
                Button("应用预设") {
                    guard let profileID = state.pendingProfileApplyID, !selectedTargetID.isEmpty else { return }
                    state.applyProfile(profileID: profileID, mode: mode, targetID: selectedTargetID)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!plan.hasChanges || state.isApplyingProfile)
            }
            .padding(16)
        }
        .frame(width: 560, height: 480)
        .interactiveDismissDisabled(state.isApplyingProfile)
    }

    private func close() {
        state.pendingProfileApplyID = nil
        dismiss()
    }

    private func targetPath(for plan: ProfileApplyPlan) -> String {
        state.manifest.scanTargets.first { $0.id == plan.targetID }?.path ?? ""
    }

    private func tokenText(_ tokens: Int) -> String {
        TokenBudgetSummary(skillCount: 0, totalTokens: tokens).formattedTotalTokens
    }

    private func deltaLabel(_ delta: Int) -> String {
        if delta == 0 {
            return "Token 占用不变"
        }
        let magnitude = TokenBudgetSummary(skillCount: 0, totalTokens: abs(delta)).formattedTotalTokens
        return delta > 0 ? "预计增加 \(magnitude)" : "预计减少 \(magnitude)"
    }

    private func changeGroup(
        title: String,
        systemImage: String,
        tint: Color,
        skillIDs: [String],
        footnote: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .foregroundStyle(tint)
            if let footnote {
                Text(footnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if skillIDs.isEmpty {
                Text("无")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(skillIDs, id: \.self) { skillID in
                    skillRow(skillID)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func skillRow(_ skillID: String) -> some View {
        HStack(spacing: 8) {
            Text(state.manifest.skills[skillID]?.folderName ?? skillID)
                .font(.body)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let skill = state.manifest.skills[skillID] {
                Text(skill.formattedTokenEstimate)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }
}

#Preview("增删变更") {
    let state = AppState.mock()
    state.pendingProfileApplyID = "dev-mode"
    return ProfileApplySheet(state: state)
}

#Preview("仅追加") {
    let state = AppState.mock()
    state.pendingProfileApplyID = "dev-mode"
    return ProfileApplySheet(state: state, initialMode: .additive)
}

#Preview("无变更") {
    let state = AppState.mock()
    let profile = SkillProfile(
        id: "preview-synced",
        name: "已同步预设",
        targetID: "claude-global",
        skillIDs: ["figma-token-sync", "pdf-form-filler"]
    )
    state.manifest.profiles.append(profile)
    state.pendingProfileApplyID = profile.id
    return ProfileApplySheet(state: state)
}

#Preview("不绑定目标") {
    let state = AppState.mock()
    let profile = SkillProfile(
        id: "preview-unbound",
        name: "文档与设计组",
        targetID: "",
        skillIDs: ["figma-token-sync", "api-doc-generator"]
    )
    state.manifest.profiles.append(profile)
    state.pendingProfileApplyID = profile.id
    return ProfileApplySheet(state: state)
}
