// Created by a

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
                Button {
                    state.isPresentingBatchSummarySheet = true
                } label: {
                    Label("AI 简介与分组", systemImage: "sparkles")
                }
                .help("复制 AI 简介与智能分组提示词")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    state.isConfirmingHealDangling = true
                } label: {
                    Label("修复悬空链接", systemImage: "link.badge.plus")
                }
                .disabled(state.danglingSymlinks.isEmpty)
                .help(state.danglingSymlinks.isEmpty ? "当前无悬空软链" : "清理 \(state.danglingSymlinks.count) 个失效软链")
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
            "仅移除软链",
            isPresented: removeMountsPresented,
            presenting: state.pendingRemoveMountsSkillID
        ) { skillID in
            Button("移除软链", role: .destructive) {
                state.removeAllMounts(skillID: skillID)
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("只删除挂载点上的软链，中心库里的 Skill 会保留。")
        }
        .confirmationDialog(
            "修复悬空软链？",
            isPresented: $state.isConfirmingHealDangling,
            titleVisibility: .visible
        ) {
            Button("清理 \(state.danglingSymlinks.count) 个失效软链", role: .destructive) {
                state.healDanglingSymlinks()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除已经失效的软链本身，不会删除中心库里的 Skill。")
        }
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
            get: { !state.isPresentingScanSheet && state.activeConflictDiffDiscoveryID != nil },
            set: { isPresented in
                if !isPresented {
                    state.closeConflictDiff()
                }
            }
        )
    }

    private var conflictPresented: Binding<Bool> {
        Binding(
            get: { state.pendingConflictAlert != nil },
            set: { isPresented in
                if !isPresented {
                    state.pendingConflictAlert = nil
                }
            }
        )
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { state.pendingErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    state.pendingErrorMessage = nil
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

    private var removeMountsPresented: Binding<Bool> {
        Binding(
            get: { state.pendingRemoveMountsSkillID != nil },
            set: { isPresented in
                if !isPresented {
                    state.pendingRemoveMountsSkillID = nil
                }
            }
        )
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
                    if let externalTarget = discovery.externalSymlinkTargetPath {
                        Label("外部软链 → \(externalTarget)", systemImage: "arrow.triangle.branch")
                            .font(.caption.monospaced())
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                        Text("纳管时将安全复制真身进中心库，仅改指此软链，不删除原外部目录。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
            return "没有冲突，可以直接纳管。"
        case .identicalDuplicate(let existingSkillID):
            return "与中心库中的 \(existingSkillID) 内容相同。"
        case .contentDiffers(let existingSkillID):
            return "与中心库中的 \(existingSkillID) 内容不同。"
        case .targetOccupiedByDirectory:
            return "目标位置已被非软链实体占用。"
        }
    }

    private func resolutionText(_ resolution: ConflictResolution) -> String {
        switch resolution {
        case .adopt:
            return "策略：纳管"
        case .mergeDeduplicate:
            return "策略：合并去重"
        case .renameCoexist(let newName):
            return "策略：重命名为 \(newName)"
        case .overwriteVault:
            return "策略：覆盖中心库"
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
