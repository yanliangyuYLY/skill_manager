// Created by a

import SwiftUI

struct BatchSummarySheet: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var scope: BatchSummaryScope
    @State private var selectedIDs: Set<String> = []
    
    @State private var pinnedIDs: [String] = []

    init(state: AppState, initialScope: BatchSummaryScope = .missingAndStale) {
        self.state = state
        _scope = State(initialValue: initialScope)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if !state.aiSettings.isEnabled {
                disabledGuidance
                Divider()
            }
            scopeControls
            Divider()
            candidateList
            Divider()
            footer
        }
        .frame(width: 560, height: 500)
        .onAppear(perform: seedSelectionIfNeeded)
        .onChange(of: scope) { _, newScope in
            guard !state.isRunningBatchSummary else { return }
            pinnedIDs = []
            selectedIDs = Set(state.batchSummaryCandidates(for: newScope).map(\.id))
        }
        .interactiveDismissDisabled(state.isRunningBatchSummary)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("批量 AI 简介")
                .font(.headline)
            Text("只处理没有手写简介的 Skill。生成结果写入简介字段，不改动原始说明。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var disabledGuidance: some View {
        Label("请先在设置的 Summary 中启用 AI 简介，并填写服务商。", systemImage: "sparkles")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var scopeControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("范围")
                .font(.headline)
            Picker("范围", selection: $scope) {
                ForEach(BatchSummaryScope.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("范围")
            .disabled(state.isRunningBatchSummary)

            HStack(spacing: 12) {
                Toggle("全选", isOn: selectAllBinding)
                    .toggleStyle(.checkbox)
                    .disabled(state.isRunningBatchSummary || listedSkills.isEmpty)
                Spacer(minLength: 8)
                Text("\(selectedCount) / \(listedSkills.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var candidateList: some View {
        if listedSkills.isEmpty {
            ContentUnavailableView {
                Label("没有可生成的 Skill", systemImage: "checkmark.circle")
            } description: {
                Text("手写简介不会进入批量生成。可以换一个范围再看。")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(listedSkills) { skill in
                    candidateRow(skill)
                }
            }
            .listStyle(.inset)
            
            .transaction { $0.animation = nil }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            progressLabel
            Spacer(minLength: 8)
            Button("取消", action: close)
                .keyboardShortcut(.cancelAction)
                .disabled(state.isRunningBatchSummary)
            Button("停止生成") {
                state.cancelBatchSummary()
            }
            .disabled(!state.isRunningBatchSummary)
            Button("开始生成", action: start)
                .keyboardShortcut(.defaultAction)
                .disabled(!canStart)
        }
        .padding(16)
    }

    @ViewBuilder
    private var progressLabel: some View {
        if trackedStates.isEmpty {
            Text(listedSkills.isEmpty ? "当前范围没有候选" : "已选 \(selectedCount) 个")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            HStack(spacing: 8) {
                ProgressView(value: Double(finishedCount), total: Double(trackedStates.count))
                    .frame(width: 120)
                Text("\(finishedCount) / \(trackedStates.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private func candidateRow(_ skill: SkillItem) -> some View {
        Toggle(isOn: selectionBinding(for: skill.id)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(skill.folderName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    statusSymbol(for: skill)
                    Text(statusText(for: skill))
                        .font(.caption)
                        .foregroundStyle(statusColor(for: skill))
                        .lineLimit(2)
                }
            }
        }
        .toggleStyle(.checkbox)
        .disabled(state.isRunningBatchSummary)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func statusSymbol(for skill: SkillItem) -> some View {
        switch state.batchSummaryStates[skill.id] {
        case .running:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("正在生成")
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "minus.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .pending:
            Image(systemName: "clock")
                .font(.caption)
                .foregroundStyle(.secondary)
        case nil:
            if skill.isSummaryStale {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
            } else {
                Image(systemName: "circle")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var candidates: [SkillItem] {
        state.batchSummaryCandidates(for: scope)
    }

    private var listedSkills: [SkillItem] {
        if pinnedIDs.isEmpty {
            return candidates
        }
        return pinnedIDs.compactMap { state.manifest.skills[$0] }
            .sorted { $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending }
    }

    private var selectedCount: Int {
        listedSkills.filter { selectedIDs.contains($0.id) }.count
    }

    private var trackedStates: [BatchSummaryItemState] {
        listedSkills.compactMap { state.batchSummaryStates[$0.id] }
    }

    private var finishedCount: Int {
        trackedStates.reduce(into: 0) { count, item in
            switch item {
            case .succeeded, .failed, .cancelled:
                count += 1
            case .pending, .running:
                break
            }
        }
    }

    private var canStart: Bool {
        state.aiSettings.isEnabled && !state.isRunningBatchSummary && selectedCount > 0
    }

    private var selectAllBinding: Binding<Bool> {
        Binding(
            get: {
                !listedSkills.isEmpty && listedSkills.allSatisfy { selectedIDs.contains($0.id) }
            },
            set: { isOn in
                if isOn {
                    selectedIDs.formUnion(listedSkills.map(\.id))
                } else {
                    let visible = Set(listedSkills.map(\.id))
                    selectedIDs.subtract(visible)
                }
            }
        )
    }

    private func selectionBinding(for skillID: String) -> Binding<Bool> {
        Binding(
            get: { selectedIDs.contains(skillID) },
            set: { isOn in
                if isOn {
                    selectedIDs.insert(skillID)
                } else {
                    selectedIDs.remove(skillID)
                }
            }
        )
    }

    private func statusText(for skill: SkillItem) -> String {
        switch state.batchSummaryStates[skill.id] {
        case .pending:
            return "等待中"
        case .running:
            return "正在生成…"
        case .succeeded(let summary):
            return summary
        case .failed(let reason):
            return reason
        case .cancelled:
            return "已取消"
        case nil:
            if skill.isSummaryStale {
                return "简介可能已过期"
            }
            let ai = skill.aiSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ai.isEmpty ? "尚无简介" : skill.effectiveSummary
        }
    }

    private func statusColor(for skill: SkillItem) -> Color {
        switch state.batchSummaryStates[skill.id] {
        case .succeeded:
            return .green
        case .failed:
            return .red
        case .cancelled, .pending, .running:
            return .secondary
        case nil:
            return skill.isSummaryStale ? .yellow : .secondary
        }
    }

    private func seedSelectionIfNeeded() {
        guard selectedIDs.isEmpty else { return }
        let ids = state.batchSummaryCandidates(for: scope).map(\.id)
        selectedIDs = Set(ids)
        if state.isRunningBatchSummary {
            pinnedIDs = ids
        }
    }

    private func start() {
        let ids = listedSkills.map(\.id).filter { selectedIDs.contains($0) }
        guard !ids.isEmpty else { return }
        pinnedIDs = ids
        state.startBatchSummary(skillIDs: ids)
    }

    private func close() {
        guard !state.isRunningBatchSummary else { return }
        state.isPresentingBatchSummarySheet = false
        dismiss()
    }
}

#Preview("候选列表") {
    BatchSummarySheet(state: batchCandidatesPreview())
}

#Preview("运行中") {
    BatchSummarySheet(state: batchRunningPreview(), initialScope: .allNonManual)
}

#Preview("未启用") {
    BatchSummarySheet(state: AppState.mock())
}

@MainActor
private func batchCandidatesPreview() -> AppState {
    let state = AppState.mock()
    state.aiSettings.isEnabled = true
    if var skill = state.manifest.skills["api-doc-generator"] {
        skill.currentSkillMarkdownHash = String(repeating: "ab", count: 32)
        state.manifest.skills["api-doc-generator"] = skill
    }
    return state
}

@MainActor
private func batchRunningPreview() -> AppState {
    let state = AppState.mock()
    state.aiSettings.isEnabled = true
    for id in ["pdf-form-filler", "swiftui-hig-auditor", "figma-token-sync"] {
        guard var skill = state.manifest.skills[id] else { continue }
        skill.userSummary = nil
        state.manifest.skills[id] = skill
    }
    state.isRunningBatchSummary = true
    state.batchSummaryStates = [
        "api-doc-generator": .succeeded(summary: "根据源码注释生成 API 文档草稿"),
        "figma-token-sync": .cancelled,
        "git-release-notes": .failed(reason: "请求失败（HTTP 429）：额度不足"),
        "pdf-form-filler": .pending,
        "swiftui-hig-auditor": .running,
    ]
    return state
}
