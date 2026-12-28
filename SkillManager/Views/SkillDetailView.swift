// Created by a

import AppKit
import SwiftUI

struct SkillDetailView: View {
    @Bindable var state: AppState
    @Binding var editRequestID: String?

    @State private var summaryDraft = ""
    @State private var summaryEditInitialDraft = ""
    @State private var notesDraft = ""
    @State private var tagDraft = ""
    @State private var newProfileDraft = ""
    @State private var isEditingSummary = false
    @State private var loadedSkillID: String?
    @FocusState private var summaryFocused: Bool
    @FocusState private var notesFocused: Bool

    var body: some View {
        if let skill = state.selectedSkill {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    header(skill)
                        .padding(.horizontal, 20)
                    summaryBlock(skill)
                        .padding(.horizontal, 20)
                    notesBlock(skill)
                        .padding(.horizontal, 20)
                    tagsBlock(skill)
                        .padding(.horizontal, 20)
                    profilesBlock(skill)
                        .padding(.horizontal, 20)
                    MountMatrixSection(state: state)
                    previewBlock(skill)
                        .padding(.horizontal, 20)
                }
                .padding(.vertical, 20)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .onAppear {
                load(from: skill)
                consumeEditRequest()
            }
            .onDisappear {
                commitNotes(for: loadedSkillID)
                if isEditingSummary, let loadedSkillID {
                    commitSummary(for: loadedSkillID)
                }
            }
            .onChange(of: editRequestID) { _, _ in
                consumeEditRequest()
            }
            .onChange(of: summaryFocused) { _, focused in
                if !focused, isEditingSummary, let loadedSkillID {
                    commitSummary(for: loadedSkillID)
                }
            }
            .onChange(of: notesFocused) { _, focused in
                if !focused {
                    commitNotes(for: loadedSkillID)
                }
            }
            .onChange(of: isEditingSummary) { _, editing in
                if editing {
                    summaryFocused = true
                }
            }
        } else {
            ContentUnavailableView(
                "未选择 Skill",
                systemImage: "puzzlepiece.extension",
                description: Text("从左侧列表选择一个 Skill 查看简介并管理挂载路径。")
            )
        }
    }

    private func header(_ skill: SkillItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(skill.folderName)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                if skill.nativeName != skill.folderName {
                    Text(skill.nativeName)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                HStack(spacing: 8) {
                    Text(vaultSkillPath(skill))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                    Button {
                        if copyToPasteboard(vaultSkillPath(skill)) {
                            state.showToast("已复制路径")
                        }
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("复制路径")
                }
                if let sourceURL = skill.sourceURL, !sourceURL.isEmpty {
                    Text(sourceURL)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                Button {
                    state.revealInFinder(skillID: skill.id)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("在 Finder 中打开")

                Button {
                    state.openInEditor(skillID: skill.id)
                } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                }
                .buttonStyle(.borderless)
                .help("在编辑器中打开")

                Button(role: .destructive) {
                    state.requestDeleteSkill(skillID: skill.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("将此 Skill 移入废纸篓并清理场景引用")
            }
        }
    }

    private func summaryBlock(_ skill: SkillItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("一句话简介")
                    .font(.headline)
                if skill.isSummaryStale {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.yellow)
                        .help("原 SKILL.md 已更新，简介可能已过时")
                }
                Spacer()
            }

            Text(sourceCaption(skill))
                .font(.caption)
                .foregroundStyle(.secondary)

            if isEditingSummary {
                TextField("一句话简介", text: $summaryDraft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .lineLimit(2...4)
                    .focused($summaryFocused)
                    .onSubmit {
                        if let loadedSkillID {
                            commitSummary(for: loadedSkillID)
                        }
                    }
                    .onExitCommand {
                        cancelSummaryEdit()
                    }
            } else {
                Button {
                    beginSummaryEdit(skill)
                } label: {
                    Text(skill.effectiveSummary.isEmpty ? "点击添加简介" : skill.effectiveSummary)
                        .font(.subheadline)
                        .foregroundStyle(skill.effectiveSummary.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func notesBlock(_ skill: SkillItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("个人备注")
                .font(.headline)
            ZStack(alignment: .topLeading) {
                if notesDraft.isEmpty {
                    Text("记录使用技巧、依赖的 MCP 或避坑说明...")
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .padding(.leading, 6)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $notesDraft)
                    .font(.body)
                    .focused($notesFocused)
                    .scrollContentBackground(.hidden)
                    .frame(height: 88)
            }
            .padding(4)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(.separator)
            )
            .accessibilityLabel("个人备注")
            .onChange(of: skill.id) { _, _ in
                load(from: skill)
            }
            .onChange(of: skill.userNotes) { _, newValue in
                if !notesFocused {
                    notesDraft = newValue ?? ""
                }
            }
        }
    }

    private func tagsBlock(_ skill: SkillItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("标签")
                .font(.headline)
            if skill.tags.isEmpty {
                tagInputField(skillID: skill.id)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(skill.tags, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Text(tag)
                                .font(.caption)
                            Button {
                                state.removeTag(tag, from: skill.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("移除标签")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    }
                    tagInputField(skillID: skill.id)
                }
            }
        }
    }

    private func profilesBlock(_ skill: SkillItem) -> some View {
        let memberProfiles = state.profilesContaining(skillID: skill.id)
        let memberIDs = Set(memberProfiles.map(\.id))
        let availableProfiles = state.manifest.profiles.filter { !memberIDs.contains($0.id) }
        let needsSummary = (skill.userSummary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && (skill.aiSummary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("所属场景预设")
                    .font(.headline)
                Spacer(minLength: 8)
                if needsSummary || memberProfiles.isEmpty {
                    Button {
                        state.openIncrementalSummaryPrompt(for: [skill.id])
                    } label: {
                        Label("AI 补简介并归类", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("生成增量整理提示词，补全中文简介并归入最匹配场景")
                }
            }

            FlowLayout(spacing: 8) {
                ForEach(memberProfiles) { profile in
                    HStack(spacing: 4) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(profile.name)
                            .font(.caption)
                        Button {
                            state.toggleSkillProfileMembership(skillID: skill.id, profileID: profile.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("从场景「\(profile.name)」移出（若变空将自动清理）")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }

                if !availableProfiles.isEmpty {
                    Menu {
                        ForEach(availableProfiles) { profile in
                            Button(profile.name) {
                                state.toggleSkillProfileMembership(skillID: skill.id, profileID: profile.id)
                            }
                        }
                    } label: {
                        Label("加入场景", systemImage: "plus")
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                TextField("新建并加入场景", text: $newProfileDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                    .onSubmit {
                        let name = newProfileDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        state.addSkill(skill.id, toProfileNamed: name)
                        newProfileDraft = ""
                    }
            }

            if memberProfiles.isEmpty {
                Text("尚未归入任何场景预设；可选择已有场景、输入新场景名，或点击右上角让 AI 增量归类。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func tagInputField(skillID: String) -> some View {
        TextField("添加标签", text: $tagDraft)
            .textFieldStyle(.roundedBorder)
            .frame(width: 140)
            .onSubmit {
                state.addTag(tagDraft, to: skillID)
                tagDraft = ""
            }
    }

    private func previewBlock(_ skill: SkillItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("原生内容")
                    .font(.headline)
                Spacer()
                if state.previewTab == .markdown,
                   let raw = skill.rawSkillMarkdown,
                   !raw.isEmpty {
                    Button {
                        if copyToPasteboard(raw) {
                            state.showToast("已复制")
                        }
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("复制内容")
                }
            }

            Picker("", selection: $state.previewTab) {
                ForEach(SkillPreviewTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch state.previewTab {
                case .markdown:
                    markdownPreview(skill)
                case .files:
                    filePreview(skill)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading)
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.separator)
            )
        }
    }

    @ViewBuilder
    private func markdownPreview(_ skill: SkillItem) -> some View {
        if let raw = skill.rawSkillMarkdown, !raw.isEmpty {
            let chunks = markdownChunks(raw)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(chunks.enumerated()), id: \.offset) { _, chunk in
                    Text(chunk)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            ContentUnavailableView(
                "没有预览内容",
                systemImage: "doc.text",
                description: Text("扫描后会在这里显示原生说明。")
            )
        }
    }

    private func markdownChunks(_ raw: String, linesPerChunk: Int = 16) -> [String] {
        let lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.count <= linesPerChunk {
            return [raw]
        }
        var result: [String] = []
        result.reserveCapacity((lines.count + linesPerChunk - 1) / linesPerChunk)
        var start = 0
        while start < lines.count {
            let end = min(start + linesPerChunk, lines.count)
            result.append(lines[start..<end].joined(separator: "\n"))
            start = end
        }
        return result
    }

    @ViewBuilder
    private func filePreview(_ skill: SkillItem) -> some View {
        if skill.fileTree.isEmpty {
            ContentUnavailableView(
                "没有文件",
                systemImage: "doc",
                description: Text("扫描后会显示目录结构。")
            )
        } else {
            OutlineGroup(skill.fileTree, children: \.children) { node in
                HStack(spacing: 8) {
                    Image(systemName: node.isDirectory ? "folder" : "doc")
                        .foregroundStyle(.secondary)
                    Text(node.name)
                        .font(.body.monospaced())
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let sizeBytes = node.sizeBytes {
                        Text(ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private func vaultSkillPath(_ skill: SkillItem) -> String {
        let root = state.vaultRootPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = root.hasSuffix("/") ? String(root.dropLast()) : root
        return "\(normalized)/\(skill.folderName)"
    }

    private func sourceCaption(_ skill: SkillItem) -> String {
        switch skill.summarySource {
        case .manual:
            return "手写简介"
        case .ai:
            return "AI 简介"
        case .native:
            return "原生描述"
        }
    }

    private func load(from skill: SkillItem) {
        loadedSkillID = skill.id
        summaryDraft = skill.userSummary ?? ""
        summaryEditInitialDraft = summaryDraft
        notesDraft = skill.userNotes ?? ""
        tagDraft = ""
        isEditingSummary = false
    }

    private func beginSummaryEdit(_ skill: SkillItem) {
        let initial = skill.userSummary ?? skill.effectiveSummary
        summaryDraft = initial
        summaryEditInitialDraft = initial
        isEditingSummary = true
    }

    private func cancelSummaryEdit() {
        summaryDraft = summaryEditInitialDraft
        isEditingSummary = false
        summaryFocused = false
    }

    private func consumeEditRequest() {
        guard editRequestID == loadedSkillID, let skill = state.selectedSkill else { return }
        beginSummaryEdit(skill)
        editRequestID = nil
    }

    private func commitSummary(for skillID: String) {
        guard state.manifest.skills[skillID] != nil else {
            isEditingSummary = false
            return
        }
        let trimmed = summaryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let initialTrimmed = summaryEditInitialDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == initialTrimmed {
            isEditingSummary = false
            return
        }
        state.updateUserSummary(summaryDraft, for: skillID)
        state.showToast("已更新简介")
        isEditingSummary = false
    }

    private func commitNotes(for skillID: String?) {
        guard let skillID else { return }
        state.updateUserNotes(notesDraft, for: skillID)
    }

    private func copyToPasteboard(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        let rows = arrange(maxWidth: maxWidth, subviews: subviews)
        let width = proposal.width ?? rows.map(\.width).max() ?? 0
        let height = rows.last.map { $0.y + $0.height } ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let rows = arrange(maxWidth: bounds.width, subviews: subviews)
        for row in rows {
            for item in row.items {
                item.subview.place(
                    at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + row.y),
                    proposal: ProposedViewSize(width: item.width, height: item.height)
                )
            }
        }
    }

    private struct Item {
        let subview: LayoutSubview
        let x: CGFloat
        let width: CGFloat
        let height: CGFloat
    }

    private struct Row {
        var items: [Item] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        var x: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                rows.append(current)
                current = Row(y: (rows.last.map { $0.y + $0.height + spacing } ?? 0))
                x = 0
            }
            current.items.append(Item(subview: subview, x: x, width: size.width, height: size.height))
            x += size.width + spacing
            current.width = x
            current.height = max(current.height, size.height)
        }
        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

#Preview("正常") {
    SkillDetailView(state: detailPreview(skillID: "pdf-form-filler"), editRequestID: .constant(nil))
        .frame(width: 560, height: 760)
}

#Preview("空") {
    SkillDetailView(state: AppState.empty(), editRequestID: .constant(nil))
        .frame(width: 560, height: 420)
}

#Preview("过期") {
    SkillDetailView(state: detailPreview(skillID: "swiftui-hig-auditor"), editRequestID: .constant(nil))
        .frame(width: 560, height: 760)
}

#Preview("冲突") {
    SkillDetailView(state: detailPreview(skillID: "figma-token-sync"), editRequestID: .constant(nil))
        .frame(width: 560, height: 760)
}

@MainActor
private func detailPreview(skillID: String) -> AppState {
    let state = AppState.mock()
    state.selectedSkillID = skillID
    return state
}
