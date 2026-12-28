// Created by a

import XCTest
@testable import SkillManager

final class AppStateTests: XCTestCase {
    @MainActor
    func testMockAndEmptyFactories() {
        let mock = AppState.mock()
        XCTAssertEqual(mock.totalCount, 5)
        XCTAssertEqual(mock.activeCount, 4)
        XCTAssertEqual(mock.storedCount, 1)
        XCTAssertEqual(mock.unmanagedCount, 3)
        XCTAssertEqual(mock.discoveries.count, 3)
        XCTAssertEqual(mock.selectedSkillID, "api-doc-generator")
        XCTAssertEqual(mock.selectedSkill?.id, "api-doc-generator")
        XCTAssertEqual(mock.globalTargets.count, 4)
        XCTAssertEqual(mock.projectTargets.count, 2)
        XCTAssertEqual(
            mock.allTags,
            Array(Set(MockData.sampleSkills.flatMap(\.tags))).sorted()
        )
        XCTAssertEqual(mock.allSkillsSorted.map(\.folderName), mock.allSkillsSorted.map(\.folderName).sorted())

        let empty = AppState.empty()
        XCTAssertEqual(empty.totalCount, 0)
        XCTAssertEqual(empty.activeCount, 0)
        XCTAssertEqual(empty.storedCount, 0)
        XCTAssertEqual(empty.unmanagedCount, 0)
        XCTAssertTrue(empty.discoveries.isEmpty)
        XCTAssertNil(empty.selectedSkillID)
        XCTAssertEqual(
            empty.globalTargets.map(\.id),
            ["claude-global", "gemini-global", "cursor-global", "codex-global"]
        )
        XCTAssertTrue(empty.projectTargets.isEmpty)
        XCTAssertTrue(empty.allTags.isEmpty)
        XCTAssertEqual(empty.manifest.version, VaultManifest.currentVersion)
    }

    @MainActor
    func testFilterAndSearch() {
        let state = AppState.mock()

        state.selectedFilter = .active
        XCTAssertEqual(Set(state.filteredSkills.map(\.id)), [
            "pdf-form-filler", "swiftui-hig-auditor", "figma-token-sync", "api-doc-generator",
        ])

        state.selectedFilter = .stored
        XCTAssertEqual(state.filteredSkills.map(\.id), ["git-release-notes"])

        state.selectedFilter = .target("claude-global")
        XCTAssertEqual(Set(state.filteredSkills.map(\.id)), ["pdf-form-filler", "figma-token-sync"])

        state.selectedFilter = .target("project-1ab4c9e0d273")
        XCTAssertTrue(state.filteredSkills.isEmpty)

        state.selectedFilter = .profile("office-mode")
        XCTAssertEqual(state.filteredSkills.map(\.id), ["pdf-form-filler"])

        state.selectedFilter = .profile("dev-mode")
        XCTAssertEqual(state.filteredSkills.map(\.id), ["api-doc-generator", "swiftui-hig-auditor"])

        state.selectedFilter = .profile("missing")
        XCTAssertTrue(state.filteredSkills.isEmpty)

        state.selectedFilter = .tag("PDF")
        XCTAssertEqual(state.filteredSkills.map(\.id), ["pdf-form-filler"])

        state.selectedFilter = .all
        state.searchText = "   "
        XCTAssertEqual(state.filteredSkills.count, 5)

        state.searchText = "swiftui"
        XCTAssertEqual(state.filteredSkills.map(\.id), ["swiftui-hig-auditor"])

        state.searchText = "OCR"
        XCTAssertEqual(state.filteredSkills.map(\.id), ["pdf-form-filler"])

        state.selectedFilter = .active
        state.searchText = "release"
        XCTAssertTrue(state.filteredSkills.isEmpty)

        state.selectedFilter = .unmanaged
        state.searchText = "pdf"
        XCTAssertTrue(state.filteredSkills.isEmpty)
        XCTAssertEqual(state.filteredDiscoveries.map(\.folderName), ["pdf-form-filler"])

        state.searchText = ""
        XCTAssertEqual(
            state.filteredDiscoveries.map(\.folderName),
            ["git-release-notes", "pdf-form-filler", "sql-query-optimizer"]
        )
    }

    @MainActor
    func testEditSummaryNotesAndTags() {
        let state = AppState.mock()
        let before = state.manifest.skills["swiftui-hig-auditor"]!

        state.updateUserSummary("  新的简介  ", for: "swiftui-hig-auditor")
        let updated = state.manifest.skills["swiftui-hig-auditor"]!
        XCTAssertEqual(updated.userSummary, "新的简介")
        XCTAssertEqual(updated.summaryBasedOnHash, before.currentSkillMarkdownHash)
        XCTAssertGreaterThanOrEqual(updated.updatedAt, before.updatedAt)
        XCTAssertFalse(updated.isSummaryStale)

        state.updateUserSummary("   \n", for: "swiftui-hig-auditor")
        XCTAssertNil(state.manifest.skills["swiftui-hig-auditor"]?.userSummary)

        let notesBefore = state.manifest.skills["pdf-form-filler"]!.updatedAt
        state.updateUserNotes("  先做 OCR  ", for: "pdf-form-filler")
        XCTAssertEqual(state.manifest.skills["pdf-form-filler"]?.userNotes, "先做 OCR")
        XCTAssertGreaterThanOrEqual(state.manifest.skills["pdf-form-filler"]!.updatedAt, notesBefore)

        state.updateUserNotes("   ", for: "git-release-notes")
        XCTAssertNil(state.manifest.skills["git-release-notes"]?.userNotes)

        let tagCount = state.manifest.skills["pdf-form-filler"]!.tags.count
        state.addTag("  ", to: "pdf-form-filler")
        state.addTag("PDF", to: "pdf-form-filler")
        XCTAssertEqual(state.manifest.skills["pdf-form-filler"]!.tags.filter { $0 == "PDF" }.count, 1)
        XCTAssertEqual(state.manifest.skills["pdf-form-filler"]!.tags.count, tagCount)
        state.addTag(" 归档 ", to: "pdf-form-filler")
        XCTAssertTrue(state.manifest.skills["pdf-form-filler"]!.tags.contains("归档"))
        state.removeTag("归档", from: "pdf-form-filler")
        XCTAssertFalse(state.manifest.skills["pdf-form-filler"]!.tags.contains("归档"))
        state.removeTag("不存在", from: "pdf-form-filler")
        XCTAssertEqual(state.manifest.skills["pdf-form-filler"]!.tags.count, tagCount)
    }

    @MainActor
    func testToggleMountAndConflicts() {
        let state = AppState.mock()

        state.toggleMount(skillID: "pdf-form-filler", targetID: "claude-global")
        let unloaded = state.manifest.skills["pdf-form-filler"]!
        XCTAssertEqual(unloaded.mountedTargets, ["project-3f9a1c2b7d4e"])
        XCTAssertEqual(unloaded.mountHealthByTargetID["claude-global"], .unmounted)
        XCTAssertEqual(unloaded.mountHealthByTargetID["project-3f9a1c2b7d4e"], .synced)
        XCTAssertEqual(state.toastMessage, "已从 Claude Code (Global) 卸载")

        state.toggleMount(skillID: "git-release-notes", targetID: "gemini-global")
        let mounted = state.manifest.skills["git-release-notes"]!
        XCTAssertEqual(mounted.mountedTargets, ["gemini-global"])
        XCTAssertEqual(mounted.mountHealthByTargetID["gemini-global"], .synced)
        XCTAssertEqual(state.toastMessage, "已复制到 Gemini CLI (Global)")
        XCTAssertNil(state.pendingConflictAlert)

        state.toggleMount(skillID: "figma-token-sync", targetID: "claude-global")
        XCTAssertEqual(state.pendingDriftedUnmount?.skillID, "figma-token-sync")
        XCTAssertEqual(state.pendingDriftedUnmount?.targetID, "claude-global")
        XCTAssertTrue(state.manifest.skills["figma-token-sync"]!.mountedTargets.contains("claude-global"))
        state.confirmTrashAndUnmount(skillID: "figma-token-sync", targetID: "claude-global")
        XCTAssertNil(state.pendingDriftedUnmount)
        XCTAssertFalse(state.manifest.skills["figma-token-sync"]!.mountedTargets.contains("claude-global"))
        XCTAssertEqual(state.manifest.skills["figma-token-sync"]?.mountHealthByTargetID["claude-global"], .unmounted)

        state.pushVaultToTarget(skillID: "figma-token-sync", targetID: "claude-global")
        XCTAssertEqual(state.manifest.skills["figma-token-sync"]?.mountHealthByTargetID["claude-global"], .synced)
        state.pullTargetToVault(skillID: "figma-token-sync", targetID: "claude-global")
        XCTAssertEqual(state.manifest.skills["figma-token-sync"]?.mountHealthByTargetID["claude-global"], .synced)

        var blocked = state.manifest.skills["git-release-notes"]!
        blocked.mountedTargets.removeAll { $0 == "claude-global" }
        blocked.mountHealthByTargetID["claude-global"] = .conflict(reason: "目标路径已被非目录文件占用")
        state.manifest.skills[blocked.id] = blocked
        let beforeTargets = state.manifest.skills[blocked.id]!.mountedTargets
        state.pendingConflictAlert = nil
        state.toggleMount(skillID: blocked.id, targetID: "claude-global")
        XCTAssertEqual(state.manifest.skills[blocked.id]?.mountedTargets, beforeTargets)
        XCTAssertEqual(state.pendingConflictAlert?.targetID, "claude-global")
        XCTAssertEqual(state.pendingConflictAlert?.reason, "目标路径已被非目录文件占用")
        XCTAssertEqual(state.pendingConflictAlert?.skillID, blocked.id)

        let clone = SkillItem(
            id: "pdf-form-filler-v2",
            folderName: "pdf-form-filler-v2",
            nativeName: "pdf-form-filler",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        state.manifest.skills[clone.id] = clone
        state.pendingConflictAlert = nil
        state.toggleMount(skillID: clone.id, targetID: "project-3f9a1c2b7d4e")
        XCTAssertTrue(state.manifest.skills[clone.id]!.mountedTargets.isEmpty)
        XCTAssertEqual(state.pendingConflictAlert?.targetName, "web-app")
        XCTAssertTrue(state.pendingConflictAlert?.reason.contains("pdf-form-filler") == true)

        state.pendingConflictAlert = nil
        state.toggleMount(skillID: clone.id, targetID: "gemini-global")
        XCTAssertEqual(state.manifest.skills[clone.id]?.mountedTargets, ["gemini-global"])
        XCTAssertNil(state.pendingConflictAlert)

        let projectTarget = MountTarget(
            id: "copy-target",
            name: "Copy Target",
            path: "~/copy",
            type: .project
        )
        state.manifest.scanTargets.append(projectTarget)
        state.toggleMount(skillID: clone.id, targetID: projectTarget.id)
        XCTAssertEqual(state.manifest.skills[clone.id]?.mountHealthByTargetID[projectTarget.id], .synced)
        XCTAssertEqual(state.toastMessage, "已复制到 Copy Target")
        state.toggleMount(skillID: clone.id, targetID: projectTarget.id)
        XCTAssertEqual(state.manifest.skills[clone.id]?.mountHealthByTargetID[projectTarget.id], .unmounted)

        state.removeAllMounts(skillID: "figma-token-sync")
        let figma = state.manifest.skills["figma-token-sync"]!
        XCTAssertTrue(figma.mountedTargets.isEmpty)
        XCTAssertEqual(figma.mountHealthByTargetID["claude-global"], .unmounted)
        XCTAssertEqual(figma.mountHealthByTargetID["cursor-global"], .unmounted)
        XCTAssertEqual(figma.assetStatus, .stored)
        XCTAssertEqual(state.toastMessage, "已卸载所有目标副本（内存态）")
    }

    @MainActor
    func testApplySelectedDiscoveries() {
        let state = AppState.mock()
        state.applySelectedDiscoveries()
        XCTAssertNotNil(state.manifest.skills["sql-query-optimizer"])
        XCTAssertEqual(
            state.manifest.skills["sql-query-optimizer"]?.nativeDescription,
            "Rewrite slow SQL into an equivalent, faster query."
        )
        XCTAssertEqual(
            state.manifest.skills["pdf-form-filler"]?.mountedTargets.filter { $0 == "project-3f9a1c2b7d4e" }.count,
            1
        )
        XCTAssertEqual(state.discoveries.map(\.folderName), ["git-release-notes"])
        XCTAssertEqual(state.totalCount, 6)
        XCTAssertEqual(state.unmanagedCount, 1)
        XCTAssertEqual(state.toastMessage, "已在内存中完成纳管")

        let rename = AppState.mock()
        rename.discoveries = rename.discoveries.map { item in
            var copy = item
            copy.isSelected = item.folderName == "sql-query-optimizer"
            if item.folderName == "sql-query-optimizer" {
                copy.resolution = .renameCoexist(newName: "sql-v2")
            }
            return copy
        }
        rename.applySelectedDiscoveries()
        XCTAssertNil(rename.manifest.skills["sql-query-optimizer"])
        XCTAssertEqual(rename.manifest.skills["sql-v2"]?.folderName, "sql-v2")
        XCTAssertEqual(rename.manifest.skills["sql-v2"]?.nativeName, "sql-query-optimizer")
        XCTAssertTrue(rename.manifest.skills["sql-v2"]?.mountedTargets.isEmpty == true)
        XCTAssertFalse(rename.discoveries.contains { $0.folderName == "sql-query-optimizer" })

        let invalid = AppState.mock()
        invalid.discoveries = invalid.discoveries.map { item in
            var copy = item
            copy.isSelected = item.folderName == "sql-query-optimizer"
            if item.folderName == "sql-query-optimizer" {
                copy.resolution = .renameCoexist(newName: "../evil")
            }
            return copy
        }
        invalid.applySelectedDiscoveries()
        XCTAssertNil(invalid.manifest.skills["../evil"])
        XCTAssertTrue(invalid.discoveries.contains { $0.folderName == "sql-query-optimizer" })

        let overwrite = AppState.mock()
        overwrite.discoveries = overwrite.discoveries.map { item in
            var copy = item
            if item.folderName == "git-release-notes" {
                copy.isSelected = true
                copy.resolution = .overwriteVault
            } else {
                copy.isSelected = false
            }
            return copy
        }
        overwrite.applySelectedDiscoveries()
        XCTAssertEqual(overwrite.manifest.skills["git-release-notes"]?.estimatedTokens, 640)
        XCTAssertFalse(overwrite.discoveries.contains { $0.folderName == "git-release-notes" })
        XCTAssertEqual(overwrite.discoveries.count, 2)

        let merge = AppState.mock()
        var pdf = merge.manifest.skills["pdf-form-filler"]!
        pdf.mountedTargets = []
        pdf.mountHealthByTargetID = [:]
        merge.manifest.skills[pdf.id] = pdf
        merge.discoveries = merge.discoveries.map { item in
            var copy = item
            copy.isSelected = item.folderName == "pdf-form-filler"
            return copy
        }
        merge.applySelectedDiscoveries()
        XCTAssertEqual(merge.manifest.skills["pdf-form-filler"]?.mountedTargets, ["project-3f9a1c2b7d4e"])
        XCTAssertEqual(
            merge.manifest.skills["pdf-form-filler"]?.mountHealthByTargetID["project-3f9a1c2b7d4e"],
            .synced
        )

        let duplicate = AppState.mock()
        duplicate.manifest.skills["sql-query-optimizer"] = SkillItem(
            id: "sql-query-optimizer",
            folderName: "sql-query-optimizer",
            nativeName: "already",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        duplicate.discoveries = [MockData.sampleDiscoveries[0]]
        duplicate.applySelectedDiscoveries()
        XCTAssertEqual(duplicate.discoveries.count, 1)
        XCTAssertEqual(duplicate.manifest.skills["sql-query-optimizer"]?.nativeName, "already")

        let none = AppState.empty()
        none.applySelectedDiscoveries()
        XCTAssertEqual(none.toastMessage, "请先选择要纳管的 Skill")
    }

    @MainActor
    func testTriggerMockScan() {
        let state = AppState.empty()
        XCTAssertFalse(state.isPresentingScanSheet)
        XCTAssertFalse(state.isScanning)
        state.triggerMockScan()
        XCTAssertTrue(state.isPresentingScanSheet)
        XCTAssertTrue(state.isScanning)
    }

    @MainActor
    func testShowToastOverridesTimer() async throws {
        let state = AppState.empty()
        state.showToast("第一")
        try await Task.sleep(nanoseconds: 1_200_000_000)
        state.showToast("第二")
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertEqual(state.toastMessage, "第二")
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertNil(state.toastMessage)
    }

    @MainActor
    func testAppearanceModeMappingAndPersistence() throws {
        XCTAssertNil(AppAppearanceMode.system.preferredColorScheme)
        XCTAssertEqual(AppAppearanceMode.light.preferredColorScheme, .light)
        XCTAssertEqual(AppAppearanceMode.dark.preferredColorScheme, .dark)
        XCTAssertNil(AppAppearanceMode.system.nsAppearance)
        XCTAssertEqual(AppAppearanceMode.light.nsAppearance?.name, .aqua)
        XCTAssertEqual(AppAppearanceMode.dark.nsAppearance?.name, .darkAqua)

        let suite = "skill-manager-appearance-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("SkillManager-Appearance-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempVault) }

        let live = AppState(vaultService: VaultService(vaultRootURL: tempVault), userDefaults: defaults)
        XCTAssertEqual(live.appearanceMode, .system)

        live.setAppearanceMode(.dark)
        XCTAssertEqual(live.appearanceMode, .dark)
        XCTAssertEqual(defaults.string(forKey: AppState.appearanceModeDefaultsKey), "dark")

        let reloaded = AppState(vaultService: VaultService(vaultRootURL: tempVault), userDefaults: defaults)
        XCTAssertEqual(reloaded.appearanceMode, .dark)

        reloaded.setAppearanceMode(.system)
        XCTAssertEqual(defaults.string(forKey: AppState.appearanceModeDefaultsKey), "system")
    }
}
