// Created by a

import SwiftUI

struct ConflictDiffSheet: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var onlyChanges = false
    @State private var selectedPath: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summaryBar
            Divider()
            comparison
            Divider()
            footer
        }
        .frame(width: 780, height: 560)
        .onAppear(perform: selectFirstFileIfNeeded)
        .onChange(of: state.activeConflictDiff) { _, _ in
            selectFirstFileIfNeeded()
        }
        .onChange(of: onlyChanges) { _, _ in
            if let selectedPath, visibleFiles.contains(where: { $0.relativePath == selectedPath }) {
                return
            }
            self.selectedPath = visibleFiles.first?.relativePath
        }
    }

    private var discovery: DiscoveredSkill? {
        guard case .discovery(let id) = state.activeConflictDiffContext else { return nil }
        return state.discoveries.first { $0.id == id }
    }

    private var mountedDrift: (skillID: String, targetID: String, targetName: String)? {
        guard case .mountedDrift(let skillID, let targetID, let targetName) = state.activeConflictDiffContext else {
            return nil
        }
        return (skillID, targetID, targetName)
    }

    private var visibleFiles: [FileDiffEntry] {
        guard let files = state.activeConflictDiff?.files else { return [] }
        if onlyChanges {
            return files.filter { $0.status != .unchanged }
        }
        return files
    }

    private var selectedFile: FileDiffEntry? {
        if let selectedPath, let match = visibleFiles.first(where: { $0.relativePath == selectedPath }) {
            return match
        }
        return visibleFiles.first
    }

    private var summaryBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(titleText)
                    .font(.headline)
                    .lineLimit(1)
                Text(summaryText)
                    .font(.caption)
                    .foregroundStyle(state.activeConflictDiffError == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            Toggle("仅看变更文件", isOn: $onlyChanges)
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(state.activeConflictDiff == nil)
        }
        .padding(16)
    }

    private var titleText: String {
        if let mountedDrift {
            let name = state.activeConflictDiff?.skillFolderName
                ?? state.manifest.skills[mountedDrift.skillID]?.folderName
                ?? mountedDrift.skillID
            return "\(name) · \(mountedDrift.targetName)"
        }
        return state.activeConflictDiff?.skillFolderName ?? discovery?.folderName ?? "目录对比"
    }

    private var summaryText: String {
        if state.isLoadingConflictDiff {
            return "正在读取两侧目录…"
        }
        if let error = state.activeConflictDiffError {
            return error
        }
        guard let diff = state.activeConflictDiff else {
            return "选择一条内容不同的发现项后，在这里对比中心库和外部目录。"
        }
        let delta = diff.tokenDelta
        let sign = delta > 0 ? "+" : ""
        return "+\(diff.addedCount) 新增 · \(diff.modifiedCount) 修改 · -\(diff.removedCount) 删除 · Token \(diff.vaultEstimatedTokens) → \(diff.incomingEstimatedTokens)（\(sign)\(delta)）"
    }

    private var comparison: some View {
        HSplitView {
            fileList
                .frame(minWidth: 200, idealWidth: 240, maxWidth: 300)
            diffPane
                .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var fileList: some View {
        if state.isLoadingConflictDiff {
            ProgressView("正在对比")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visibleFiles.isEmpty {
            ContentUnavailableView {
                Label(onlyChanges ? "没有变更文件" : "没有可对比的文件", systemImage: "doc.text.magnifyingglass")
            } description: {
                Text(onlyChanges ? "两侧文件内容一致，或还没有算出差异。" : "差异结果会列在这里。")
            }
        } else {
            List(selection: $selectedPath) {
                ForEach(visibleFiles) { file in
                    fileRow(file)
                        .tag(file.relativePath)
                }
            }
            .listStyle(.inset)
        }
    }

    private func fileRow(_ file: FileDiffEntry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: statusSymbol(file.status))
                .foregroundStyle(statusStyle(file.status))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.relativePath)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                Text(statusTitle(file.status))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var diffPane: some View {
        if state.isLoadingConflictDiff {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = state.activeConflictDiffError {
            ContentUnavailableView {
                Label("无法对比", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            }
        } else if let file = selectedFile {
            fileDiff(file)
        } else {
            ContentUnavailableView("未选择文件", systemImage: "doc.text", description: Text("从左侧选择一个文件查看行级差异。"))
        }
    }

    @ViewBuilder
    private func fileDiff(_ file: FileDiffEntry) -> some View {
        switch file.textDiff {
        case .none:
            ContentUnavailableView("无文本差异", systemImage: "equal", description: Text(file.relativePath))
        case .identical:
            ContentUnavailableView("内容相同", systemImage: "equal", description: Text(file.relativePath))
        case .binaryOrTooLarge(let reason):
            ContentUnavailableView {
                Label("无法显示文本差异", systemImage: "doc.text")
            } description: {
                Text(reason)
            }
        case .hunks(let hunks):
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(hunks) { hunk in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(hunk.header)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                            ForEach(hunk.lines) { line in
                                diffLine(line)
                            }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private func diffLine(_ line: DiffLine) -> some View {
        HStack(spacing: 8) {
            Text(lineNumber(line.vaultLineNumber))
                .frame(width: 36, alignment: .trailing)
            Text(lineNumber(line.incomingLineNumber))
                .frame(width: 36, alignment: .trailing)
            Text(linePrefix(line.kind) + line.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(.caption, design: .monospaced))
        .foregroundStyle(line.kind == .context ? AnyShapeStyle(.primary) : statusStyle(lineKindStatus(line.kind)))
        .padding(.horizontal, 8)
        .padding(.vertical, 1)
        .background(lineBackground(line.kind))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let mountedDrift {
                Text("覆盖前会自动将旧目录备份进废纸篓。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("用中心库覆盖目标") {
                    state.pushVaultToTarget(skillID: mountedDrift.skillID, targetID: mountedDrift.targetID)
                }
                .disabled(decisionDisabled)
                Button("用目标覆盖中心库") {
                    state.pullTargetToVault(skillID: mountedDrift.skillID, targetID: mountedDrift.targetID)
                }
                .disabled(decisionDisabled)
                Button("关闭") {
                    state.closeConflictDiff()
                }
                .keyboardShortcut(.cancelAction)
            } else {
                Text("只更新纳管策略，不会立刻改磁盘。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("中心库覆盖目标") {
                    apply(.pushVaultToTarget)
                }
                .disabled(decisionDisabled)
                Button("覆盖中心库") {
                    apply(.overwriteVault)
                }
                .disabled(decisionDisabled)
                Button("重命名共存") {
                    let base = discovery?.folderName ?? state.activeConflictDiff?.skillFolderName ?? "skill"
                    apply(.renameCoexist(newName: "\(base)-v2"))
                }
                .disabled(decisionDisabled)
                Button("跳过") {
                    apply(.skip)
                }
                .disabled(decisionDisabled)
                Button("关闭") {
                    state.closeConflictDiff()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
    }

    private var decisionDisabled: Bool {
        state.activeConflictDiffContext == nil || state.isLoadingConflictDiff
    }

    private func apply(_ resolution: ConflictResolution) {
        guard let id = state.activeConflictDiffDiscoveryID else { return }
        state.applyConflictDecision(resolution, for: id)
    }

    private func selectFirstFileIfNeeded() {
        if let selectedPath, visibleFiles.contains(where: { $0.relativePath == selectedPath }) {
            return
        }
        selectedPath = visibleFiles.first?.relativePath
    }

    private func lineNumber(_ number: Int?) -> String {
        guard let number else { return "" }
        return String(number)
    }

    private func linePrefix(_ kind: DiffLineKind) -> String {
        switch kind {
        case .context:
            return "  "
        case .added:
            return "+ "
        case .removed:
            return "- "
        }
    }

    private func lineKindStatus(_ kind: DiffLineKind) -> FileDiffStatus {
        switch kind {
        case .context:
            return .unchanged
        case .added:
            return .added
        case .removed:
            return .removed
        }
    }

    private func statusTitle(_ status: FileDiffStatus) -> String {
        switch status {
        case .added:
            return "新增"
        case .removed:
            return "删除"
        case .modified:
            return "已修改"
        case .unchanged:
            return "未改动"
        }
    }

    private func statusSymbol(_ status: FileDiffStatus) -> String {
        switch status {
        case .added:
            return "plus"
        case .removed:
            return "minus"
        case .modified:
            return "pencil"
        case .unchanged:
            return "equal"
        }
    }

    private func statusStyle(_ status: FileDiffStatus) -> AnyShapeStyle {
        switch status {
        case .added:
            return AnyShapeStyle(.green)
        case .removed:
            return AnyShapeStyle(.red)
        case .modified:
            return AnyShapeStyle(.orange)
        case .unchanged:
            return AnyShapeStyle(.secondary)
        }
    }

    private func lineBackground(_ kind: DiffLineKind) -> Color {
        let opacity = colorScheme == .dark ? 0.24 : 0.14
        switch kind {
        case .added:
            return Color.green.opacity(opacity)
        case .removed:
            return Color.red.opacity(opacity)
        case .context:
            return Color.clear
        }
    }
}

#Preview("内容不同") {
    ConflictDiffSheet(state: conflictContentPreview())
}

#Preview("加载中") {
    ConflictDiffSheet(state: conflictLoadingPreview())
}

#Preview("二进制与未改文件") {
    ConflictDiffSheet(state: conflictBinaryPreview())
}

@MainActor
private func conflictContentPreview() -> AppState {
    let state = AppState.mock()
    state.openConflictDiff(for: MockData.sampleDiscoveries[2].id)
    return state
}

@MainActor
private func conflictLoadingPreview() -> AppState {
    let state = AppState.mock()
    state.activeConflictDiffContext = .discovery(MockData.sampleDiscoveries[2].id)
    state.isLoadingConflictDiff = true
    return state
}

@MainActor
private func conflictBinaryPreview() -> AppState {
    let state = AppState.mock()
    let discovery = MockData.sampleDiscoveries[2]
    state.activeConflictDiffContext = .discovery(discovery.id)
    state.activeConflictDiff = SkillDirectoryDiff(
        skillFolderName: discovery.folderName,
        vaultDirectoryPath: discovery.folderName,
        incomingDirectoryPath: discovery.discoveredPath,
        vaultEstimatedTokens: 420,
        incomingEstimatedTokens: 640,
        files: [
            FileDiffEntry(
                relativePath: "assets/blob.bin",
                status: .modified,
                vaultByteCount: 4096,
                incomingByteCount: 4096,
                textDiff: .binaryOrTooLarge(reason: "文件含有空字节，已跳过行级对比。")
            ),
            FileDiffEntry(
                relativePath: "SKILL.md",
                status: .modified,
                vaultByteCount: 80,
                incomingByteCount: 96,
                textDiff: .hunks([
                    DiffHunk(
                        id: 1,
                        header: "@@ -1,2 +1,2 @@",
                        lines: [
                            DiffLine(id: 1, kind: .context, vaultLineNumber: 1, incomingLineNumber: 1, text: "---"),
                            DiffLine(id: 2, kind: .removed, vaultLineNumber: 2, incomingLineNumber: nil, text: "old"),
                            DiffLine(id: 3, kind: .added, vaultLineNumber: nil, incomingLineNumber: 2, text: "new"),
                        ]
                    ),
                ])
            ),
            FileDiffEntry(
                relativePath: "notes.txt",
                status: .unchanged,
                vaultByteCount: 4,
                incomingByteCount: 4,
                textDiff: nil
            ),
        ]
    )
    return state
}
