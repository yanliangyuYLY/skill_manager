// Created by a

import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var state: AppState
    @AppStorage(AppState.defaultMountModeDefaultsKey) private var defaultMountModeRaw = MountMode.symlink.rawValue
    @State private var vaultDraft = ""
    @State private var globalName = ""
    @State private var globalPath = ""
    @State private var copiedMCPFeedback: String?

    var body: some View {
        TabView {
            vaultTab
                .tabItem {
                    Label("Vault", systemImage: "archivebox")
                }
            pathsTab
                .tabItem {
                    Label("Paths", systemImage: "folder.badge.gearshape")
                }
            mcpTab
                .tabItem {
                    Label("MCP", systemImage: "puzzlepiece.extension")
                }
        }
        .frame(width: 560, height: 600)
        .onAppear {
            vaultDraft = state.vaultRootPath
        }
        .onChange(of: state.vaultRootPath) { _, newValue in
            vaultDraft = newValue
        }
    }

    private var vaultTab: some View {
        Form {
            Section("外观") {
                Picker("外观模式", selection: appearanceBinding) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text("也可以直接在主窗口右上角工具栏随时切换深浅模式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("中心库") {
                TextField("中心库路径", text: $vaultDraft)
                    .onSubmit(applyVaultPath)
                HStack {
                    Button("选择文件夹…") {
                        chooseDirectory(prompt: "选择中心库") { url in
                            vaultDraft = url.path
                            state.updateVaultRootPath(url.path)
                        }
                    }
                    Button("应用", action: applyVaultPath)
                    Spacer()
                }
                Text("路径只保存在本机偏好设置中。清单文件仍放在中心库内。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("默认挂载模式") {
                Picker("新建目标的默认模式", selection: $defaultMountModeRaw) {
                    Text("软链").tag(MountMode.symlink.rawValue)
                    Text("副本").tag(MountMode.copy.rawValue)
                }
                Text("只影响之后新加的全局目标。已经挂上的链接不会自动改写。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("自动监听") {
                Toggle("自动监听", isOn: fileWatcherEnabled)
                Text(watcherStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("废纸篓") {
                Text("\(state.trashItems.count) 项 · \(state.formattedTrashTotalSize)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("管理废纸篓…") {
                    state.refreshTrashItems()
                    state.isPresentingTrashSheet = true
                }
                Button("在 Finder 中显示废纸篓") {
                    state.openTrashInFinder()
                }
            }

            Section("打开") {
                Button("在 Finder 中显示中心库") {
                    state.openVaultInFinder()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            state.refreshTrashItems()
        }
        .sheet(isPresented: $state.isPresentingTrashSheet) {
            TrashManagerSheet(state: state)
        }
    }

    private var appearanceBinding: Binding<AppAppearanceMode> {
        Binding(
            get: { state.appearanceMode },
            set: { state.setAppearanceMode($0) }
        )
    }

    private var fileWatcherEnabled: Binding<Bool> {
        Binding(
            get: { state.isFileWatcherEnabled },
            set: { state.setFileWatcherEnabled($0) }
        )
    }

    private var watcherStatusText: String {
        if !state.isFileWatcherEnabled {
            return "已关闭。中心库和挂载目录的外部改动不会自动刷新。"
        }
        if state.isFileWatcherActive {
            return "正在监听 \(state.watchedDirectoryCount) 个目录。外部改动会静默刷新，不会自动弹出纳管窗口。"
        }
        return "已开启，等待开始监听。"
    }

    private var pathsTab: some View {
        Form {
            Section("全局工具") {
                if state.globalTargets.isEmpty {
                    Text("没有全局工具")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(state.globalTargets) { target in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(target.name)
                                if !state.targetDirectoryExists(for: target) {
                                    Text("目录不存在")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                                Spacer(minLength: 8)
                                Button("移除") {
                                    state.removeTarget(id: target.id)
                                }
                            }
                            Text(target.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Picker("挂载模式", selection: modeBinding(target)) {
                                Text("软链").tag(MountMode.symlink)
                                Text("副本").tag(MountMode.copy)
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                        }
                        .padding(.vertical, 4)
                    }
                }
                Button("重新探测本机常见 Agent 目录") {
                    let count = state.discoverAdditionalGlobalTargets(includeDismissed: true)
                    if count > 0 {
                        state.showToast("已新增 \(count) 个本机 Agent 目录")
                        state.scanFromDisk(presentSheetIfDiscoveriesFound: false)
                    } else {
                        state.showToast("未发现新的常见 Agent 目录")
                    }
                }
            }

            Section("添加全局目标") {
                TextField("名称", text: $globalName)
                TextField("路径", text: $globalPath)
                HStack {
                    Button("选择文件夹…") {
                        chooseDirectory(prompt: "选择挂载目录") { url in
                            globalPath = url.path
                        }
                    }
                    Button("添加") {
                        state.addCustomGlobalTarget(
                            name: globalName,
                            path: globalPath,
                            mountMode: MountMode(rawValue: defaultMountModeRaw) ?? .symlink
                        )
                        globalName = ""
                        globalPath = ""
                    }
                    .disabled(globalName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || globalPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var mcpTab: some View {
        let executablePath = SummaryPromptBuilder.recommendedExecutablePath()
        let configJSON = SummaryPromptBuilder.buildMCPConfigJSON(
            executablePath: executablePath,
            vaultRootPath: state.vaultRootPath
        )
        let cliCommand = mcpLaunchCommand(executablePath: executablePath)

        return Form {
            Section("服务信息") {
                LabeledContent("服务名称") {
                    Text(SkillManagerMCPServer.serverName)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                }
                LabeledContent("通信协议") {
                    Text("stdio (JSON-RPC 2.0)")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("服务版本") {
                    Text("v\(SkillManagerMCPServer.serverVersion)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                LabeledContent("工具数量") {
                    Text("\(SkillManagerMCPServer.toolCatalog.count) 项")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Section("客户端连接配置") {
                Text(configJSON)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(.separator)
                    )

                HStack {
                    Button("复制 MCP 配置 JSON") {
                        copyToPasteboard(configJSON, feedback: "已复制 MCP 配置 JSON")
                    }
                    Button("复制启动命令") {
                        copyToPasteboard(cliCommand, feedback: "已复制启动命令")
                    }
                    Spacer()
                    if let copiedMCPFeedback {
                        Text(copiedMCPFeedback)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }

                Text("支持 Claude Code、Cursor、Codex、Antigravity 等标准 MCP 客户端。修改会实时同步到本地磁盘，桌面端自动刷新。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(MCPToolCategory.allCases) { category in
                let items = SkillManagerMCPServer.toolCatalog.filter { $0.category == category }
                Section("\(category.title)（\(items.count)）") {
                    ForEach(items) { tool in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(tool.title)
                                    .font(.body.weight(.medium))
                                Spacer(minLength: 8)
                                Text(tool.isReadOnly ? "只读" : "变更")
                                    .font(.caption2)
                                    .foregroundStyle(tool.isReadOnly ? Color.secondary : Color.orange)
                            }
                            Text(tool.name)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            Text(tool.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Section("安全边界") {
                Text("MCP 服务只通过安全软链与 vault-manifest.json 工作，绝不修改任何原始 SKILL.md；一键卸载只卸载受中心库管理的挂载项，中心库真身完整保留，目标目录中未纳管的本地目录会自动跳过保护。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func mcpLaunchCommand(executablePath: String) -> String {
        let trimmedVault = state.vaultRootPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedVault.isEmpty, trimmedVault != "~/.skill-vault" {
            return "\"\(executablePath)\" --mcp --vault \"\(trimmedVault)\""
        }
        return "\"\(executablePath)\" --mcp"
    }

    private func copyToPasteboard(_ text: String, feedback: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        copiedMCPFeedback = feedback
        state.showToast(feedback)
    }

    private func applyVaultPath() {
        state.updateVaultRootPath(vaultDraft)
    }

    private func modeBinding(_ target: MountTarget) -> Binding<MountMode> {
        Binding(
            get: {
                state.manifest.scanTargets.first { $0.id == target.id }?.mountMode ?? target.mountMode
            },
            set: { mode in
                state.updateTargetMountMode(id: target.id, mode: mode)
            }
        )
    }

    private func chooseDirectory(prompt: String, onPick: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.prompt = prompt
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = state.vaultDirectoryURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        onPick(url)
    }
}

#Preview("正常") {
    SettingsView(state: AppState.mock())
}

#Preview("空") {
    SettingsView(state: AppState.empty())
}

#Preview("深色") {
    SettingsView(state: AppState.mock())
        .preferredColorScheme(.dark)
}
