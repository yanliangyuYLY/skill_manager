// Created by a

import AppKit
import SwiftUI

struct MainSplitView: View {
    @Bindable var state: AppState
    @State private var editSummaryID: String?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SkillSidebarView(state: state)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
        } content: {
            contentColumn
                .navigationSplitViewColumnWidth(min: 280, ideal: 340)
        } detail: {
            detailColumn
                .navigationSplitViewColumnWidth(min: 420, ideal: 560)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("排序", selection: $state.sortOrder) {
                        ForEach(SkillSortOrder.allCases) { order in
                            Text(order.title).tag(order)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("排序", systemImage: "arrow.up.arrow.down")
                }
                .disabled(state.selectedFilter == .unmanaged)
                .help("排序")
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: pickLocalSkillDirectoryToImport) {
                    Label("导入本地 Skill", systemImage: "folder.badge.plus")
                }
                .disabled(!state.isLiveMode || state.isScanning || state.isAdopting)
                .help("从本地目录导入一个新的 Skill 到中心库")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    state.isPresentingBatchSummarySheet = true
                } label: {
                    Label("AI 简介与分组", systemImage: "sparkles")
                }
                .help("复制 AI 简介与智能分组提示词")
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: rescan) {
                    if state.isScanning {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("重新扫描", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(state.isScanning)
                .help(state.isScanning ? "正在扫描" : "重新扫描")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("外观", selection: appearanceBinding) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbolName)
                                .tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("外观", systemImage: state.appearanceMode.symbolName)
                }
                .help("切换外观（当前：\(state.appearanceMode.title)）")
            }
        }
        .searchable(text: $state.searchText, placement: .toolbar, prompt: "搜索名称、简介、标签")
        .sheet(isPresented: $state.isPresentingScanSheet) {
            ScanIngestSheet(state: state)
        }
        .sheet(isPresented: mainConflictDiffPresented) {
            ConflictDiffSheet(state: state)
        }
        .sheet(isPresented: $state.isPresentingBatchSummarySheet) {
            SummaryPromptSheet(state: state)
        }
        .sheet(item: $state.profileEditorContext) { context in
            ProfileEditorSheet(state: state, context: context)
        }
        .sheet(isPresented: profileApplyPresented) {
            ProfileApplySheet(state: state)
        }
        .sheet(item: $state.pendingLocalProjectSetup) { setup in
            AddLocalProjectSheet(state: state, setup: setup)
        }
        .modifier(MainSplitAlertsModifier(state: state))
        .overlay(alignment: .bottom) {
            Group {
                if let message = state.toastMessage {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(.separator)
                        )
                        .padding(.bottom, 24)
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: state.toastMessage)
        }
    }

    private var appearanceBinding: Binding<AppAppearanceMode> {
        Binding(
            get: { state.appearanceMode },
            set: { state.setAppearanceMode($0) }
        )
    }

    private var mainConflictDiffPresented: Binding<Bool> {
        Binding(
            get: { !state.isPresentingScanSheet && state.activeConflictDiffContext != nil },
            set: { isPresented in
                if !isPresented {
                    state.closeConflictDiff()
                }
            }
        )
    }

    private var profileApplyPresented: Binding<Bool> {
        Binding(
            get: { state.pendingProfileApplyID != nil },
            set: { isPresented in
                if !isPresented {
                    state.pendingProfileApplyID = nil
                }
            }
        )
    }

    private func pickLocalSkillDirectoryToImport() {
        let panel = NSOpenPanel()
        panel.prompt = "导入 Skill"
        panel.message = "选择包含 SKILL.md 的本地 Skill 文件夹（将复制并校验后收入中心库）"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            state.importLocalSkillDirectory(from: url)
        }
    }

    private func rescan() {
        if state.isLiveMode {
            state.discoverAdditionalGlobalTargets()
            state.scanFromDisk(presentSheetIfDiscoveriesFound: true)
        } else {
            state.triggerMockScan()
        }
    }

    private var contentColumn: some View {
        VStack(spacing: 0) {
            ContentBudgetBar(state: state)
            if state.legacySymlinkConflictCount > 0 {
                Divider()
                LegacySymlinkMigrationBar(state: state)
            }
            if !state.recentlyAddedSkillIDs.isEmpty {
                Divider()
                RecentlyAddedSkillsBar(state: state)
            }
            Divider()
            Group {
                if state.selectedFilter == .unmanaged {
                    discoveryList
                } else {
                    skillList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(contentTitle)
    }

    private var detailColumn: some View {
        ZStack {
            if state.selectedFilter == .unmanaged {
                DiscoveryDetailView(state: state)
            } else {
                SkillDetailView(state: state, editRequestID: $editSummaryID)
                    .id(state.selectedSkillID ?? "none")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var skillList: some View {
        let skills = state.filteredSkills
        if skills.isEmpty {
            if state.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if case .target = state.selectedFilter {
                    ContentUnavailableView {
                        Label("尚未挂载 Skill", systemImage: "folder")
                    } description: {
                        Text("可以在「全部 Skills」中打开该目录的挂载开关，或重新扫描目录中已有的 Skill。")
                    } actions: {
                        Button("查看全部 Skills") {
                            state.selectedFilter = .all
                        }
                        Button("重新扫描") {
                            rescan()
                        }
                    }
                } else {
                    ContentUnavailableView {
                        Label("没有 Skill", systemImage: "puzzlepiece.extension")
                    } description: {
                        Text("扫描本机以发现尚未纳管的 Skill。")
                    } actions: {
                        Button("扫描本机 Skills") {
                            rescan()
                        }
                    }
                }
            } else {
                ContentUnavailableView.search(text: state.searchText)
            }
        } else {
            let rowIDs = skills.map(\.id)
            List(selection: $state.selectedSkillID) {
                ForEach(skills) { skill in
                    SkillListRow(
                        skill: skill,
                        onRevealInFinder: {
                            state.revealInFinder(skillID: skill.id)
                        },
                        onEditSummary: {
                            state.selectedSkillID = skill.id
                            editSummaryID = skill.id
                        },
                        onRefreshStatus: {
                            if state.isLiveMode {
                                state.scanFromDisk(presentSheetIfDiscoveriesFound: false)
                            } else {
                                state.showToast("已刷新状态（内存态）")
                            }
                        },
                        onMoveLinksToTrash: {
                            state.pendingRemoveMountsSkillID = skill.id
                        },
                        onDeleteSkill: {
                            state.requestDeleteSkill(skillID: skill.id)
                        }
                    )
                    .tag(skill.id)
                }
            }
            .listStyle(.inset)
            .animation(nil, value: rowIDs)
            .id(rowIDs)
        }
    }

    @ViewBuilder
    private var discoveryList: some View {
        let items = state.filteredDiscoveries
        if items.isEmpty {
            if state.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContentUnavailableView {
                    Label("没有待纳管的 Skill", systemImage: "tray")
                } description: {
                    Text("扫描完成后，新发现的 Skill 会显示在这里。")
                } actions: {
                    Button("扫描本机 Skills") {
                        rescan()
                    }
                }
            } else {
                ContentUnavailableView.search(text: state.searchText)
            }
        } else {
            let rowIDs = items.map(\.id)
            List(selection: $state.selectedDiscoveryID) {
                ForEach(items) { discovery in
                    DiscoveredSkillRow(discovery: discovery)
                        .tag(discovery.id)
                }
            }
            .listStyle(.inset)
            .animation(nil, value: rowIDs)
            .id(rowIDs)
        }
    }

    private var contentTitle: String {
        switch state.selectedFilter {
        case .all:
            return "全部 Skills"
        case .active:
            return "已挂载"
        case .stored:
            return "仅存底"
        case .unmanaged:
            return "待纳管"
        case .target(let id):
            return state.manifest.scanTargets.first { $0.id == id }?.name ?? "目标"
        case .profile(let id):
            return state.manifest.profiles.first { $0.id == id }?.name ?? "预设"
        case .tag(let tag):
            return tag
        }
    }
}

private struct MainSplitAlertsModifier: ViewModifier {
    @Bindable var state: AppState

    func body(content: Content) -> some View {
        content
            .alert(
                "无法挂载",
                isPresented: conflictPresented,
                presenting: state.pendingConflictAlert
            ) { _ in
                Button("好", role: .cancel) {}
            } message: { alert in
                Text("「\(alert.targetName)」：\(alert.reason)")
            }
            .alert(
                "操作失败",
                isPresented: errorPresented,
                presenting: state.pendingErrorMessage
            ) { _ in
                Button("好", role: .cancel) {}
            } message: { message in
                Text(message)
            }
            .alert(
                "目录内容已修改",
                isPresented: driftedUnmountPresented,
                presenting: state.pendingDriftedUnmount
            ) { alert in
                Button("对比差异") {
                    state.pendingDriftedUnmount = nil
                    state.openMountedDriftDiff(skillID: alert.skillID, targetID: alert.targetID)
                }
                Button("移入废纸篓并卸载", role: .destructive) {
                    state.confirmTrashAndUnmount(skillID: alert.skillID, targetID: alert.targetID)
                }
                Button("取消", role: .cancel) {}
            } message: { alert in
                Text("「\(alert.targetName)」：\(alert.reason)")
            }
            .alert(
                "卸载全部目标副本",
                isPresented: removeMountsPresented,
                presenting: state.pendingRemoveMountsSkillID
            ) { skillID in
                Button("卸载全部副本", role: .destructive) {
                    state.removeAllMounts(skillID: skillID)
                }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("只移除与中心库一致的目标目录副本，中心库里的 Skill 会完整保留；已修改的漂移副本会自动跳过保护。")
            }
            .alert(
                "移入废纸篓（删除 Skill）",
                isPresented: deleteSkillPresented,
                presenting: state.pendingDeleteSkillPlan
            ) { plan in
                if plan.hasDriftedTargets {
                    if let firstDrifted = plan.driftedTargetIDs.first {
                        Button("对比差异") {
                            state.pendingDeleteSkillPlan = nil
                            state.openMountedDriftDiff(skillID: plan.skillID, targetID: firstDrifted)
                        }
                    }
                    Button("连同漂移副本移入废纸篓", role: .destructive) {
                        state.confirmDeleteSkill(skillID: plan.skillID, trashDriftedTargets: true)
                    }
                } else {
                    Button("移入废纸篓", role: .destructive) {
                        state.confirmDeleteSkill(skillID: plan.skillID, trashDriftedTargets: false)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: { plan in
                Text(deleteSkillAlertMessage(for: plan))
            }
    }

    private var driftedUnmountPresented: Binding<Bool> {
        Binding(
            get: { state.pendingDriftedUnmount != nil },
            set: { if !$0 { state.pendingDriftedUnmount = nil } }
        )
    }

    private var conflictPresented: Binding<Bool> {
        Binding(
            get: { state.pendingConflictAlert != nil },
            set: { if !$0 { state.pendingConflictAlert = nil } }
        )
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { state.pendingErrorMessage != nil },
            set: { if !$0 { state.pendingErrorMessage = nil } }
        )
    }

    private var removeMountsPresented: Binding<Bool> {
        Binding(
            get: { state.pendingRemoveMountsSkillID != nil },
            set: { if !$0 { state.pendingRemoveMountsSkillID = nil } }
        )
    }

    private var deleteSkillPresented: Binding<Bool> {
        Binding(
            get: { state.pendingDeleteSkillPlan != nil },
            set: { if !$0 { state.pendingDeleteSkillPlan = nil } }
        )
    }

    private func deleteSkillAlertMessage(for plan: DeleteSkillPlan) -> String {
        var lines: [String] = []
        lines.append("「\(plan.folderName)」将被安全移入中心库废纸篓（可随时还原）。")
        if !plan.mountedTargetIDs.isEmpty {
            lines.append("• 将卸载 \(plan.mountedTargetIDs.count) 处目标目录副本。")
        }
        if !plan.driftedTargetIDs.isEmpty {
            let names = plan.driftedTargetIDs.map { id in
                state.manifest.scanTargets.first(where: { $0.id == id })?.name ?? id
            }
            lines.append("• 注意：\(names.joined(separator: "、")) 存在本地未同步修改，默认受保护；确认后将一并移入废纸篓。")
        }
        if !plan.affectedProfileNames.isEmpty {
            lines.append("• 将从场景预设中移除引用：\(plan.affectedProfileNames.joined(separator: "、"))。")
        }
        if !plan.profilesToDeleteIfEmptyNames.isEmpty {
            lines.append("• 以下场景预设将因变空而被自动删除：\(plan.profilesToDeleteIfEmptyNames.joined(separator: "、"))。")
        }
        return lines.joined(separator: "\n")
    }
}

private struct RecentlyAddedSkillsBar: View {
    @Bindable var state: AppState

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.caption)
                .foregroundStyle(.tint)
            Text("刚新增 \(state.recentlyAddedSkillIDs.count) 个 Skill，待补简介与场景归类")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("补简介并归类") {
                state.openIncrementalSummaryPrompt()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            Button {
                state.clearRecentlyAddedSkillIDs()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
            .help("稍后再整理")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

private struct LegacySymlinkMigrationBar: View {
    @Bindable var state: AppState

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Text("发现 \(state.legacySymlinkConflictCount) 处历史遗留软链")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                state.convertAllLegacySymlinksToRealDirectories()
            } label: {
                if state.isConvertingLegacySymlinks {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("一键转为真实目录")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .disabled(state.isConvertingLegacySymlinks)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

private struct ContentBudgetBar: View {
    @Bindable var state: AppState

    private var budget: TokenBudgetSummary {
        state.currentTokenBudget
    }

    var body: some View {
        HStack(spacing: 8) {
            if budget.isHighLoad {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help("当前上下文 Token 占用较高，建议按场景切换预设")
            }
            Text("\(budget.skillCount) 个 · \(budget.formattedTotalTokens)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            budgetActions
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var budgetActions: some View {
        switch state.selectedFilter {
        case .target(let id):
            Button("存为预设") {
                state.beginCreatingProfile(fromTargetID: id)
            }
            .controlSize(.small)
        case .profile(let id):
            Button("编辑") {
                state.beginEditingProfile(id: id)
            }
            .controlSize(.small)
            Button("应用预设") {
                state.pendingProfileApplyID = id
            }
            .controlSize(.small)
        default:
            EmptyView()
        }
    }
}

private struct DiscoveryDetailView: View {
    @Bindable var state: AppState

    var body: some View {
        if let discovery = state.selectedDiscovery {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(discovery.folderName)
                        .font(.title2.weight(.semibold))
                    Text(discovery.discoveredPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text(discovery.nativeDescription)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(conflictText(discovery.conflict))
                        .font(.body)
                    Text(resolutionText(discovery.resolution))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("~\(discovery.estimatedTokens) tokens")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    if case .contentDiffers = discovery.conflict {
                        Button("对比差异…") {
                            state.openConflictDiff(for: discovery.id)
                        }
                    }
                    Button("打开扫描与纳管弹窗") {
                        state.isPresentingScanSheet = true
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        } else {
            ContentUnavailableView {
                Label("未选择待纳管 Skill", systemImage: "tray.and.arrow.down")
            } description: {
                Text("从列表选择一条扫描结果，或打开扫描与纳管弹窗。")
            } actions: {
                Button("打开扫描与纳管弹窗") {
                    state.isPresentingScanSheet = true
                }
            }
        }
    }

    private func conflictText(_ conflict: ConflictKind) -> String {
        switch conflict {
        case .none:
            return "没有冲突，可以直接复制到中心库留底。"
        case .identicalDuplicate(let existingSkillID):
            return "与中心库中的 \(existingSkillID) 内容相同。"
        case .contentDiffers(let existingSkillID):
            return "与中心库中的 \(existingSkillID) 内容不同。"
        }
    }

    private func resolutionText(_ resolution: ConflictResolution) -> String {
        switch resolution {
        case .adopt:
            return "策略：纳管到中心库"
        case .mergeDeduplicate:
            return "策略：关联已同步副本"
        case .renameCoexist(let newName):
            return "策略：中心库另存为 \(newName)（原目录不动）"
        case .overwriteVault:
            return "策略：用目标覆盖中心库"
        case .pushVaultToTarget:
            return "策略：用中心库覆盖目标"
        case .skip:
            return "策略：跳过"
        }
    }
}

#Preview("正常") {
    MainSplitView(state: AppState.mock())
        .frame(width: 1180, height: 740)
}

#Preview("深色") {
    MainSplitView(state: AppState.mock())
        .frame(width: 1180, height: 740)
        .preferredColorScheme(.dark)
}

#Preview("空") {
    MainSplitView(state: AppState.empty())
        .frame(width: 1180, height: 740)
}

#Preview("过期") {
    MainSplitView(state: splitPreview(skillID: "swiftui-hig-auditor"))
        .frame(width: 1180, height: 740)
}

#Preview("冲突") {
    MainSplitView(state: splitPreview(skillID: "figma-token-sync"))
        .frame(width: 1180, height: 740)
}

#Preview("待纳管") {
    MainSplitView(state: unmanagedPreview())
        .frame(width: 1180, height: 740)
}

@MainActor
private func splitPreview(skillID: String) -> AppState {
    let state = AppState.mock()
    state.selectedSkillID = skillID
    return state
}

@MainActor
private func unmanagedPreview() -> AppState {
    let state = AppState.mock()
    state.selectedFilter = .unmanaged
    state.selectedDiscoveryID = MockData.sampleDiscoveries[2].id
    return state
}
