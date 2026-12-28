// Created by a

import AppKit
import SwiftUI

struct SummaryPromptSheet: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss
    @AppStorage("aiPromptCustomInstruction") private var customPrompt = ""

    @State private var taskMode: AIPromptTaskMode
    @State private var scope: BatchSummaryScope
    @State private var isShowingMCPConfig = false

    private let scopes: [BatchSummaryScope] = [
        .missingOnly,
        .missingAndStale,
        .allNonManual,
    ]

    init(
        state: AppState,
        initialMode: AIPromptTaskMode? = nil,
        initialScope: BatchSummaryScope = .missingOnly
    ) {
        self.state = state
        let resolvedMode = initialMode
            ?? state.preferredPromptMode
            ?? (state.recentlyAddedSkillIDs.isEmpty ? .summarizeAndGroup : .incrementalSummarizeAndAssign)
        _taskMode = State(initialValue: resolvedMode)
        _scope = State(initialValue: initialScope)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                modeSection
                if taskMode == .incrementalSummarizeAndAssign {
                    incrementalStatusSection
                } else if taskMode != .groupAndCreateProfiles {
                    scopeSection
                } else {
                    groupingStatusSection
                }
                customInstructionSection
                promptSection
                mcpConfigSection
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            footer
        }
        .frame(width: 660, height: 600)
        .onDisappear {
            state.preferredPromptMode = nil
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("AI 简介与智能分组")
                .font(.headline)
            Text("复制提示词到你常用的 AI 工具，通过内置 SkillManager MCP 补全中文简介、智能分组并生成不绑定目标的场景预设。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("任务模式")
                    .font(.headline)
                Spacer(minLength: 8)
                Text("共 \(allSkills.count) 个 Skill · \(state.manifest.profiles.count) 个场景预设")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Picker("任务模式", selection: $taskMode) {
                ForEach(AIPromptTaskMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("任务模式")
        }
    }

    private var scopeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("简介补全范围")
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 8)
                candidateCountBadge
            }
            Picker("简介补全范围", selection: $scope) {
                ForEach(scopes) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("简介补全范围")
        }
    }

    private var incrementalStatusSection: some View {
        HStack(spacing: 8) {
            if !state.recentlyAddedSkillIDs.isEmpty {
                Label(
                    "已锁定本次新增 \(state.recentlyAddedSkillIDs.count) 个 Skill，补简介后仅增量归入最匹配场景（不动其他分组）。",
                    systemImage: "sparkles"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("改为全部未整理") {
                    state.clearRecentlyAddedSkillIDs()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            } else if state.unorganizedSkillIDs.isEmpty {
                Label("全部 \(allSkills.count) 个 Skill 均已有简介且已归入场景预设。", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Spacer(minLength: 0)
            } else {
                Label(
                    "检测到 \(state.unorganizedSkillIDs.count) 个待整理（缺简介或未分组）Skill，将仅增量补简介并归入场景。",
                    systemImage: "tray.and.arrow.down"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
    }

    private var groupingStatusSection: some View {
        HStack(spacing: 8) {
            if missingSummaryCount == 0 {
                Label("全部 \(allSkills.count) 个 Skill 均已有简介，可直接智能分组并生成场景预设（不改动标签）。", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else {
                Label("还有 \(missingSummaryCount) 个 Skill 尚无简介，建议先使用「补简介并分组建预设」。", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var candidateCountBadge: some View {
        if candidates.isEmpty {
            Label("当前范围内均已有简介", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        } else {
            Text("待补简介 \(candidates.count) 个（已排除手写简介）")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var customInstructionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("附加要求（可选）")
                .font(.subheadline.weight(.medium))
            TextField("例如：简介尽量突出适用语言或技术栈；分组控制在 5 个以内", text: $customPrompt)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("提示词预览")
                    .font(.headline)
                Spacer(minLength: 8)
                Text("可直接粘贴到 Claude Code、Cursor、Codex 等 AI 工具")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ScrollView {
                Text(promptText)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(.separator)
            )
        }
    }

    private var mcpConfigSection: some View {
        DisclosureGroup(isExpanded: $isShowingMCPConfig) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    Text("将以下配置加入你的 AI 工具 MCP 设置，AI 写回简介与场景预设后应用会自动刷新。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("复制 MCP 配置") {
                        copyText(mcpConfigJSON, successMessage: "已复制 MCP 配置")
                    }
                    .controlSize(.small)
                }
                ScrollView {
                    Text(mcpConfigJSON)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 108)
                .background(Color(nsColor: .textBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(.separator)
                )
            }
            .padding(.top, 6)
        } label: {
            Label("MCP 客户端配置（首次使用需配置一次）", systemImage: "terminal")
                .font(.subheadline.weight(.medium))
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                state.reloadManifestMetadataFromDisk(showFeedback: true)
            } label: {
                Label("刷新清单", systemImage: "arrow.clockwise")
            }
            .help("从磁盘立即同步 MCP 写回的简介与场景预设")

            Spacer(minLength: 8)

            Button("关闭", action: close)
                .keyboardShortcut(.cancelAction)

            Button {
                copyText(promptText, successMessage: "已复制提示词到剪贴板")
            } label: {
                Label("复制提示词", systemImage: "doc.on.doc")
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }

    private var allSkills: [SkillItem] {
        state.allSkillsSorted
    }

    private var candidates: [SkillItem] {
        state.batchSummaryCandidates(for: scope)
    }

    private var missingSummaryCount: Int {
        state.batchSummaryCandidates(for: .missingOnly).count
    }

    private var promptText: String {
        SummaryPromptBuilder.buildPrompt(
            mode: taskMode,
            allSkills: allSkills,
            candidates: candidates,
            scope: scope,
            vaultRootPath: state.vaultRootPath,
            customPrompt: customPrompt,
            focusSkillIDs: state.recentlyAddedSkillIDs,
            existingProfiles: state.manifest.profiles
        )
    }

    private var mcpConfigJSON: String {
        SummaryPromptBuilder.buildMCPConfigJSON(
            executablePath: SummaryPromptBuilder.recommendedExecutablePath(),
            vaultRootPath: state.vaultRootPath
        )
    }

    private func copyText(_ text: String, successMessage: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(text, forType: .string) {
            state.showToast(successMessage)
        } else {
            state.showToast("复制失败")
        }
    }

    private func close() {
        state.isPresentingBatchSummarySheet = false
        dismiss()
    }
}

#Preview("补简介并分组") {
    SummaryPromptSheet(state: AppState.mock())
}

#Preview("仅智能分组（全有简介）") {
    SummaryPromptSheet(state: allSummarizedPreview(), initialMode: .groupAndCreateProfiles)
}

#Preview("仅补简介（缺失与过期）") {
    SummaryPromptSheet(
        state: staleAndMissingPreview(),
        initialMode: .summarizeOnly,
        initialScope: .missingAndStale
    )
}

@MainActor
private func allSummarizedPreview() -> AppState {
    let state = AppState.mock()
    for (id, var skill) in state.manifest.skills {
        if (skill.userSummary ?? "").isEmpty && (skill.aiSummary ?? "").isEmpty {
            skill.aiSummary = "已有 AI 简介示例"
            skill.summaryBasedOnHash = skill.currentSkillMarkdownHash
            state.manifest.skills[id] = skill
        }
    }
    return state
}

@MainActor
private func staleAndMissingPreview() -> AppState {
    let state = AppState.mock()
    if var skill = state.manifest.skills["api-doc-generator"] {
        skill.currentSkillMarkdownHash = String(repeating: "cd", count: 32)
        state.manifest.skills["api-doc-generator"] = skill
    }
    return state
}
