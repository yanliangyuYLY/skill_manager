// Created by a

import AppKit
import SwiftUI

struct SkillSidebarView: View {
    @Bindable var state: AppState

    var body: some View {
        let stats = state.sidebarStats
        let structureID = SidebarStructureIdentity(
            targetIDs: state.manifest.scanTargets.map(\.id),
            profileIDs: state.manifest.profiles.map(\.id),
            tags: stats.allTags
        )
        List(selection: $state.selectedFilter) {
            Section("Library") {
                libraryRow("全部 Skills", systemImage: "books.vertical", filter: .all, count: stats.totalCount)
                libraryRow("已挂载", systemImage: "checkmark.circle", filter: .active, count: stats.activeCount)
                libraryRow("仅存底", systemImage: "archivebox", filter: .stored, count: stats.storedCount)
                unmanagedRow
            }

            Section("全局工具") {
                if state.globalTargets.isEmpty {
                    Text("没有全局工具")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(state.globalTargets) { target in
                        targetRow(
                            target,
                            systemImage: symbol(for: target),
                            badgeCount: stats.mountedCountsByTargetID[target.id, default: 0]
                        )
                    }
                }
            }

            Section("本地项目") {
                if state.projectTargets.isEmpty {
                    Text("没有本地项目")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(state.projectTargets) { target in
                        localProjectRow(
                            target,
                            badgeCount: stats.mountedCountsByTargetID[target.id, default: 0]
                        )
                    }
                }
                Button("添加本地项目", systemImage: "plus") {
                    chooseLocalProjectDirectory()
                }
                .buttonStyle(.borderless)
            }

            Section("Profiles") {
                if state.manifest.profiles.isEmpty {
                    Text("没有场景预设")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(state.manifest.profiles) { profile in
                        profileRow(profile)
                    }
                }
                Button("新建预设", systemImage: "plus") {
                    state.beginCreatingProfile()
                }
                .buttonStyle(.borderless)
            }

            Section("Tags") {
                if stats.allTags.isEmpty {
                    Text("没有标签")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(stats.allTags, id: \.self) { tag in
                        Label(tag, systemImage: "tag")
                            .tag(SidebarFilter.tag(tag))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .animation(nil, value: structureID)
        .id(structureID)
    }

    private func targetRow(_ target: MountTarget, systemImage: String, badgeCount: Int) -> some View {
        Label(target.name, systemImage: systemImage)
            .badge(badgeCount)
            .help(target.path)
            .contextMenu {
                Button("存为场景预设…") {
                    state.beginCreatingProfile(fromTargetID: target.id)
                }
                Button("在 Finder 中显示") {
                    state.revealTargetInFinder(id: target.id)
                }
            }
            .tag(SidebarFilter.target(target.id))
    }

    private func localProjectRow(_ target: MountTarget, badgeCount: Int) -> some View {
        Label(target.name, systemImage: "folder")
            .badge(badgeCount)
            .help(target.path)
            .contextMenu {
                Button("存为场景预设…") {
                    state.beginCreatingProfile(fromTargetID: target.id)
                }
                Button("在 Finder 中显示") {
                    state.revealTargetInFinder(id: target.id)
                }
                Divider()
                Button("移除本地项目", role: .destructive) {
                    state.removeLocalProject(id: target.id)
                }
            }
            .tag(SidebarFilter.target(target.id))
    }

    private func chooseLocalProjectDirectory() {
        let panel = NSOpenPanel()
        panel.prompt = "选择项目目录"
        panel.message = "选择本地项目根目录，自动识别并扫描其中的 skills 目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        state.beginAddingLocalProject(at: url)
    }

    private func profileRow(_ profile: SkillProfile) -> some View {
        Label(profile.name, systemImage: "square.stack.3d.up")
            .badge(profile.skillIDs.count)
            .contextMenu {
                Button("应用预设…") {
                    state.pendingProfileApplyID = profile.id
                }
                Button("编辑预设…") {
                    state.beginEditingProfile(id: profile.id)
                }
                Button("复制预设") {
                    state.duplicateProfile(id: profile.id)
                }
                Button("删除预设", role: .destructive) {
                    state.deleteProfile(id: profile.id)
                }
            }
            .tag(SidebarFilter.profile(profile.id))
    }

    private func libraryRow(_ title: String, systemImage: String, filter: SidebarFilter, count: Int) -> some View {
        Label(title, systemImage: systemImage)
            .badge(count)
            .tag(filter)
    }

    private var unmanagedRow: some View {
        Label {
            Text("待纳管")
        } icon: {
            Image(systemName: "tray.and.arrow.down.fill")
                .foregroundStyle(.orange)
        }
        .badge(state.unmanagedCount)
        .tag(SidebarFilter.unmanaged)
    }

    private func symbol(for target: MountTarget) -> String {
        if target.id.contains("gemini") || target.id.contains("cursor") {
            return "sparkles"
        }
        return "terminal"
    }
}

private struct SidebarStructureIdentity: Hashable {
    let targetIDs: [String]
    let profileIDs: [String]
    let tags: [String]
}

#Preview("正常") {
    SkillSidebarView(state: AppState.mock())
        .frame(width: 240, height: 640)
}

#Preview("空") {
    SkillSidebarView(state: AppState.empty())
        .frame(width: 240, height: 640)
}

#Preview("过期") {
    SkillSidebarView(state: sidebarPreview(filter: .tag("审计")))
        .frame(width: 240, height: 640)
}

#Preview("冲突") {
    SkillSidebarView(state: sidebarPreview(filter: .tag("设计")))
        .frame(width: 240, height: 640)
}

@MainActor
private func sidebarPreview(filter: SidebarFilter) -> AppState {
    let state = AppState.mock()
    state.selectedFilter = filter
    return state
}
