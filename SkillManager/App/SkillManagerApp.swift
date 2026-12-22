// Created by a

import Foundation
import SwiftUI

@main
enum SkillManagerEntry {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.contains("--mcp") {
            let code = SkillManagerMCPServer.runCLI(arguments: arguments)
            Foundation.exit(code)
        }
        SkillManagerApp.main()
    }
}

struct SkillManagerApp: App {
    @State private var appState = AppState.live()

    var body: some Scene {
        WindowGroup {
            MainSplitView(state: appState)
                .frame(minWidth: 960, minHeight: 620)
                .task {
                    appState.applyAppearanceToApplication()
                    appState.discoverAdditionalGlobalTargets()
                    appState.scanFromDisk(presentSheetIfDiscoveriesFound: true)
                    appState.startFileWatcherIfNeeded()
                    appState.refreshTrashItems()
                }
        }
        .defaultSize(width: 1180, height: 740)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .newItem) {
                Button("新建场景预设…") {
                    appState.beginCreatingProfile()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("AI 简介与智能分组…") {
                    appState.isPresentingBatchSummarySheet = true
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                Button("重新扫描") {
                    appState.discoverAdditionalGlobalTargets()
                    appState.scanFromDisk(presentSheetIfDiscoveriesFound: true)
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(appState.isScanning)

                Button("修复悬空链接") {
                    appState.isConfirmingHealDangling = true
                }
                .disabled(appState.danglingSymlinks.isEmpty)
            }
            CommandGroup(after: .sidebar) {
                Button("切换内容预览") {
                    appState.previewTab = appState.previewTab == .markdown ? .files : .markdown
                }
                .keyboardShortcut(.return, modifiers: .command)
            }
        }

        Settings {
            SettingsView(state: appState)
        }
    }
}
