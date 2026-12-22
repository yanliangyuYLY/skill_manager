// Created by a

import XCTest
@testable import SkillManager

final class LiveAppStateTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("skill-manager-live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
        root = nil
    }

    @MainActor
    func testMockAndEmptyStayInMemory() {
        let mock = AppState.mock()
        XCTAssertNil(mock.vaultService)
        XCTAssertFalse(mock.isLiveMode)
        XCTAssertEqual(mock.vaultRootPath, "~/.skill-vault")
        XCTAssertTrue(mock.danglingSymlinks.isEmpty)

        mock.revealInFinder(skillID: "pdf-form-filler")
        XCTAssertEqual(mock.toastMessage, "将在 M4 接入 Finder 打开")
        mock.openInEditor(skillID: "pdf-form-filler")
        XCTAssertEqual(mock.toastMessage, "将在 M4 接入编辑器打开")
        mock.openVaultInFinder()
        mock.openTrashInFinder()
        mock.healDanglingSymlinks()
        XCTAssertEqual(mock.toastMessage, "内存态无法修复软链")
        XCTAssertEqual(mock.manifest.skills.count, 5)

        let empty = AppState.empty()
        XCTAssertNil(empty.vaultService)
        XCTAssertFalse(empty.isLiveMode)
        XCTAssertEqual(empty.skillDirectoryURL(for: "missing"), nil)
    }

    @MainActor
    func testLiveFactoryAndCorruptManifest() throws {
        let vault = root.appendingPathComponent("vault-live", isDirectory: true)
        let suite = "skill-manager-live-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var quiet = VaultManifest.defaultEmpty()
        quiet.scanTargets = []
        quiet.scanRoots = []
        let service = VaultService(vaultRootURL: vault)
        try service.ensureVaultDirectory()
        try service.saveManifest(quiet)

        defaults.set(vault.path, forKey: AppState.vaultRootDefaultsKey)
        let live = AppState.live(userDefaults: defaults)
        XCTAssertTrue(live.isLiveMode)
        XCTAssertNotNil(live.vaultService)
        XCTAssertEqual(live.vaultRootPath, vault.path)
        XCTAssertFalse(live.isScanning)
        XCTAssertTrue(live.manifest.scanTargets.isEmpty)
        XCTAssertEqual(
            live.vaultDirectoryURL.standardizedFileURL.path,
            vault.standardizedFileURL.path
        )
        XCTAssertEqual(live.trashDirectoryURL.lastPathComponent, ".trash")

        let broken = root.appendingPathComponent("vault-broken", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: broken.appendingPathComponent("vault-manifest.json"))
        let failed = AppState(vaultService: VaultService(vaultRootURL: broken), vaultRootPath: broken.path)
        XCTAssertNotNil(failed.pendingErrorMessage)
        XCTAssertEqual(failed.manifest.version, VaultManifest.currentVersion)
        XCTAssertTrue(failed.isLiveMode)
    }

    @MainActor
    func testIngestMountPersistHealAndConflicts() async throws {
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        let tools = root.appendingPathComponent("tools", isDirectory: true)
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        let source = tools.appendingPathComponent("demo", isDirectory: true)
        let markdown = try writeSkill(at: source, name: "demo", body: "keep-me")
        try Data("extra".utf8).write(to: source.appendingPathComponent("notes.txt"))

        let state = try makeState(vault: vault, target: tools)
        state.scanFromDisk(presentSheetIfDiscoveriesFound: true)
        await waitUntilIdle(state)
        XCTAssertFalse(state.isScanning, state.pendingErrorMessage ?? "")
        XCTAssertTrue(state.isPresentingScanSheet)
        XCTAssertEqual(state.discoveries.map(\.folderName), ["demo"])
        XCTAssertEqual(state.discoveries.first?.resolution, .adopt)
        XCTAssertTrue(state.discoveries.first?.isSelected == true)

        let originalMarkdown = try Data(contentsOf: source.appendingPathComponent("SKILL.md"))
        state.applySelectedDiscoveries()
        await waitUntilIdle(state)
        XCTAssertNil(state.pendingErrorMessage)
        XCTAssertNotNil(state.manifest.skills["demo"])
        XCTAssertTrue(state.discoveries.isEmpty)
        XCTAssertEqual(state.selectedSkillID, "demo")

        let vaultSkill = vault.appendingPathComponent("demo", isDirectory: true)
        let vaultMarkdown = try Data(contentsOf: vaultSkill.appendingPathComponent("SKILL.md"))
        XCTAssertEqual(vaultMarkdown, originalMarkdown)
        XCTAssertEqual(try String(contentsOf: vaultSkill.appendingPathComponent("SKILL.md"), encoding: .utf8), markdown)
        XCTAssertEqual(try String(contentsOf: vaultSkill.appendingPathComponent("notes.txt"), encoding: .utf8), "extra")
        let links = SymlinkManager(vaultRootURL: vault)
        XCTAssertTrue(links.isSymbolicLink(at: source))
        XCTAssertTrue(state.manifest.skills["demo"]?.mountedTargets.contains("tools") == true)

        state.updateUserSummary("  沙箱简介  ", for: "demo")
        state.updateUserNotes("  先看备注  ", for: "demo")
        state.addTag(" 办公 ", to: "demo")
        let saved = try VaultService(vaultRootURL: vault).loadManifest()
        XCTAssertEqual(saved.skills["demo"]?.userSummary, "沙箱简介")
        XCTAssertEqual(saved.skills["demo"]?.userNotes, "先看备注")
        XCTAssertEqual(saved.skills["demo"]?.tags, ["办公"])
        XCTAssertFalse(state.manifest.skills["demo"]?.isSummaryStale == true)

        state.toggleMount(skillID: "demo", targetID: "tools")
        XCTAssertNil(state.pendingConflictAlert)
        XCTAssertFalse(state.manifest.skills["demo"]?.mountedTargets.contains("tools") == true)
        XCTAssertFalse(links.itemExistsIncludingDanglingSymlink(at: source))
        XCTAssertTrue(FileManager.default.fileExists(atPath: vaultSkill.appendingPathComponent("SKILL.md").path))
        XCTAssertEqual(state.toastMessage, "已从 Tools 卸载")

        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("stay".utf8).write(to: source.appendingPathComponent("keep.txt"))
        state.toggleMount(skillID: "demo", targetID: "tools")
        XCTAssertEqual(state.pendingConflictAlert?.skillID, "demo")
        XCTAssertEqual(state.pendingConflictAlert?.targetID, "tools")
        XCTAssertFalse(state.manifest.skills["demo"]?.mountedTargets.contains("tools") == true)
        XCTAssertEqual(try String(contentsOf: source.appendingPathComponent("keep.txt"), encoding: .utf8), "stay")
        try FileManager.default.removeItem(at: source)

        state.pendingConflictAlert = nil
        state.toggleMount(skillID: "demo", targetID: "tools")
        XCTAssertNil(state.pendingConflictAlert)
        XCTAssertTrue(links.isSymbolicLink(at: source))
        XCTAssertEqual(state.toastMessage, "已同步至 Tools")

        state.toggleMount(skillID: "demo", targetID: "missing-target")
        XCTAssertNil(state.pendingConflictAlert)
        XCTAssertNotNil(state.pendingErrorMessage)
        state.pendingErrorMessage = nil

        let dangling = tools.appendingPathComponent("broken")
        try FileManager.default.createSymbolicLink(
            at: dangling,
            withDestinationURL: root.appendingPathComponent("missing-skill")
        )
        state.scanFromDisk(presentSheetIfDiscoveriesFound: false)
        await waitUntilIdle(state)
        XCTAssertTrue(state.danglingSymlinks.contains { $0.lastPathComponent == "broken" })
        state.healDanglingSymlinks()
        XCTAssertEqual(state.toastMessage, "已清理 1 个悬空软链")
        await waitUntilIdle(state)
        XCTAssertFalse(links.itemExistsIncludingDanglingSymlink(at: dangling))
        XCTAssertFalse(state.danglingSymlinks.contains { $0.lastPathComponent == "broken" })
        XCTAssertTrue(FileManager.default.fileExists(atPath: vaultSkill.appendingPathComponent("SKILL.md").path))

        state.removeAllMounts(skillID: "demo")
        XCTAssertEqual(state.toastMessage, "已移除 1 处软链")
        XCTAssertTrue(state.manifest.skills["demo"]?.mountedTargets.isEmpty == true)
        XCTAssertFalse(links.itemExistsIncludingDanglingSymlink(at: source))
        XCTAssertEqual(try String(contentsOf: vaultSkill.appendingPathComponent("notes.txt"), encoding: .utf8), "extra")

        let projects = root.appendingPathComponent("Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        state.addScanRoot(path: projects.path, maxDepth: 2)
        state.addScanRoot(path: projects.path, maxDepth: 6)
        XCTAssertEqual(state.manifest.scanRoots.count, 1)
        XCTAssertEqual(state.manifest.scanRoots[0].maxDepth, 2)
        XCTAssertEqual(state.toastMessage, "扫描目录已存在")
        let rootID = try XCTUnwrap(state.manifest.scanRoots.first?.id)
        XCTAssertTrue(rootID.hasPrefix("root-"))
        state.updateScanRootDepth(id: rootID, maxDepth: 4)
        XCTAssertEqual(state.manifest.scanRoots[0].maxDepth, 4)

        let customTools = root.appendingPathComponent("custom-tools", isDirectory: true)
        try FileManager.default.createDirectory(at: customTools, withIntermediateDirectories: true)
        state.addCustomGlobalTarget(name: "Local Tools", path: customTools.path, mountMode: .copy)
        let custom = try XCTUnwrap(state.manifest.scanTargets.first { $0.name == "Local Tools" })
        XCTAssertEqual(custom.type, .global)
        XCTAssertEqual(custom.mountMode, .copy)
        XCTAssertTrue(custom.id.hasPrefix("global-"))
        state.updateTargetMountMode(id: custom.id, mode: .symlink)
        XCTAssertEqual(state.manifest.scanTargets.first { $0.id == custom.id }?.mountMode, .symlink)
        state.selectedFilter = .target(custom.id)
        state.removeTarget(id: custom.id)
        XCTAssertFalse(state.manifest.scanTargets.contains { $0.id == custom.id })
        XCTAssertEqual(state.selectedFilter, .all)
        state.removeScanRoot(id: rootID)
        XCTAssertTrue(state.manifest.scanRoots.isEmpty)

        let disk = try VaultService(vaultRootURL: vault).loadManifest()
        XCTAssertTrue(disk.scanRoots.isEmpty)
        XCTAssertEqual(disk.skills["demo"]?.userSummary, "沙箱简介")
        XCTAssertFalse(disk.scanTargets.contains { $0.name == "Local Tools" })

        let suite = "skill-manager-switch-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vaultB = root.appendingPathComponent("vault-b", isDirectory: true)
        var quiet = VaultManifest.defaultEmpty()
        quiet.scanTargets = []
        quiet.scanRoots = []
        let serviceB = VaultService(vaultRootURL: vaultB)
        try serviceB.ensureVaultDirectory()
        try serviceB.saveManifest(quiet)
        state.updateVaultRootPath(vaultB.path, userDefaults: defaults)
        await waitUntilIdle(state)
        XCTAssertEqual(defaults.string(forKey: AppState.vaultRootDefaultsKey), vaultB.path)
        XCTAssertEqual(state.vaultRootPath, vaultB.path)
        XCTAssertEqual(state.vaultService?.vaultRootURL.standardizedFileURL.path, vaultB.standardizedFileURL.path)
        XCTAssertTrue(state.manifest.skills.isEmpty)
        XCTAssertTrue(state.manifest.scanTargets.isEmpty)
        XCTAssertNil(state.pendingErrorMessage)
    }

    @MainActor
    func testDuplicateNativeNameAndCopyDrift() async throws {
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        let tools = root.appendingPathComponent("tools", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        _ = try writeSkill(at: vault.appendingPathComponent("alpha"), name: "same", body: "alpha")
        _ = try writeSkill(at: vault.appendingPathComponent("beta"), name: "same", body: "beta")

        let state = try makeState(vault: vault, target: tools)
        state.scanFromDisk()
        await waitUntilIdle(state)
        XCTAssertNotNil(state.manifest.skills["alpha"])
        XCTAssertNotNil(state.manifest.skills["beta"])
        XCTAssertEqual(state.manifest.skills["alpha"]?.nativeName, "same")

        state.toggleMount(skillID: "alpha", targetID: "tools")
        XCTAssertNil(state.pendingConflictAlert)
        XCTAssertTrue(state.manifest.skills["alpha"]?.mountedTargets.contains("tools") == true)

        state.toggleMount(skillID: "beta", targetID: "tools")
        XCTAssertEqual(state.pendingConflictAlert?.targetName, "Tools")
        XCTAssertTrue(state.pendingConflictAlert?.reason.contains("alpha") == true)
        XCTAssertFalse(state.manifest.skills["beta"]?.mountedTargets.contains("tools") == true)
        let betaLink = tools.appendingPathComponent("beta")
        XCTAssertFalse(SymlinkManager(vaultRootURL: vault).itemExistsIncludingDanglingSymlink(at: betaLink))

        state.pendingConflictAlert = nil
        state.toggleMount(skillID: "alpha", targetID: "tools")
        guard let index = state.manifest.scanTargets.firstIndex(where: { $0.id == "tools" }) else {
            return XCTFail("missing target")
        }
        state.manifest.scanTargets[index].mountMode = .copy
        try state.vaultService?.saveManifest(state.manifest)
        state.toggleMount(skillID: "alpha", targetID: "tools")
        XCTAssertNil(state.pendingConflictAlert)
        XCTAssertEqual(state.manifest.skills["alpha"]?.mountHealthByTargetID["tools"], .copySynced)
        let copyMarkdown = tools.appendingPathComponent("alpha").appendingPathComponent("SKILL.md")
        try Data("---\nname: same\n---\nchanged\n".utf8).write(to: copyMarkdown)
        let vaultMarkdown = try String(
            contentsOf: vault.appendingPathComponent("alpha").appendingPathComponent("SKILL.md"),
            encoding: .utf8
        )
        state.toggleMount(skillID: "alpha", targetID: "tools")
        XCTAssertNotNil(state.pendingConflictAlert)
        XCTAssertTrue(state.pendingConflictAlert?.reason.contains("不一致") == true)
        XCTAssertTrue(state.manifest.skills["alpha"]?.mountedTargets.contains("tools") == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copyMarkdown.path))
        XCTAssertTrue(vaultMarkdown.contains("alpha"))
    }

    func testUnmountRemovesRenameCoexistAlias() throws {
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        let tools = root.appendingPathComponent("tools", isDirectory: true)
        let skill = vault.appendingPathComponent("pdf-v2", isDirectory: true)
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        let markdown = "---\nname: pdf\n---\noriginal\n"
        try markdown.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let alias = tools.appendingPathComponent("pdf")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: skill)
        let outside = tools.appendingPathComponent("outside")
        try FileManager.default.createSymbolicLink(at: outside, withDestinationURL: root)
        let named = tools.appendingPathComponent("pdf-v2")

        let manager = SymlinkManager(vaultRootURL: vault)
        let target = MountTarget(
            id: "tools",
            name: "Tools",
            path: tools.path,
            type: .project,
            mountMode: .symlink
        )
        XCTAssertFalse(manager.itemExistsIncludingDanglingSymlink(at: named))
        try manager.unmount(skillFolderName: "pdf-v2", from: target)
        XCTAssertFalse(manager.itemExistsIncludingDanglingSymlink(at: alias))
        XCTAssertTrue(manager.isSymbolicLink(at: outside))
        XCTAssertEqual(try String(contentsOf: skill.appendingPathComponent("SKILL.md"), encoding: .utf8), markdown)

        try manager.unmount(skillFolderName: "pdf-v2", from: target)
        XCTAssertTrue(manager.isSymbolicLink(at: outside))
    }

    @MainActor
    func testAddLocalProjectAutoDetectsSingleAndMultipleSkillDirsAndScans() async throws {
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        let tools = root.appendingPathComponent("tools", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)

        // 1. 单目录项目：含 .claude/skills 下的一个 Skill
        let webApp = root.appendingPathComponent("web-app", isDirectory: true)
        let webSkillDir = webApp.appendingPathComponent(".claude/skills/web-helper", isDirectory: true)
        let originalMarkdown = try writeSkill(at: webSkillDir, name: "web-helper", body: "project skill")

        let state = try makeState(vault: vault, target: tools)
        state.beginAddingLocalProject(at: webApp)
        await waitUntilIdle(state)

        XCTAssertNil(state.pendingLocalProjectSetup)
        XCTAssertEqual(state.projectTargets.count, 1)
        let webTarget = try XCTUnwrap(state.projectTargets.first)
        XCTAssertEqual(webTarget.name, "web-app")
        XCTAssertEqual(state.selectedFilter, .target(webTarget.id))
        XCTAssertEqual(state.discoveries.map(\.folderName), ["web-helper"])
        XCTAssertTrue(state.isPresentingScanSheet)

        // 重复添加同一项目不重复写入
        state.isPresentingScanSheet = false
        state.beginAddingLocalProject(at: webApp)
        await waitUntilIdle(state)
        XCTAssertEqual(state.projectTargets.count, 1)
        XCTAssertEqual(state.toastMessage, "该本地项目已在列表中")

        // 2. 多目录项目：同时含 .claude/skills 与 .cursor/skills
        let multiApp = root.appendingPathComponent("multi-app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: multiApp.appendingPathComponent(".claude/skills", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: multiApp.appendingPathComponent(".cursor/skills", isDirectory: true),
            withIntermediateDirectories: true
        )
        state.beginAddingLocalProject(at: multiApp)
        await waitUntilIdle(state)

        let multiNames = Set(state.projectTargets.filter { $0.name.hasPrefix("multi-app") }.map(\.name))
        XCTAssertEqual(multiNames, ["multi-app (Claude Code)", "multi-app (Cursor)"])

        // 3. 直接选中某个 skills 目录本身也能识别并反推项目名
        let directAppSkills = root.appendingPathComponent("direct-app/.codex/skills", isDirectory: true)
        try FileManager.default.createDirectory(at: directAppSkills, withIntermediateDirectories: true)
        state.beginAddingLocalProject(at: directAppSkills)
        await waitUntilIdle(state)
        XCTAssertTrue(state.projectTargets.contains { $0.name == "direct-app" && $0.path == directAppSkills.standardizedFileURL.path })

        // 4. 移除本地项目只移除配置，绝不删除磁盘目录与 SKILL.md
        state.removeLocalProject(id: webTarget.id)
        XCTAssertFalse(state.projectTargets.contains { $0.id == webTarget.id })
        XCTAssertEqual(
            try String(contentsOf: webSkillDir.appendingPathComponent("SKILL.md"), encoding: .utf8),
            originalMarkdown
        )
        let disk = try VaultService(vaultRootURL: vault).loadManifest()
        XCTAssertFalse(disk.scanTargets.contains { $0.id == webTarget.id })
    }

    @MainActor
    func testAddLocalProjectPromptsCreatesDirectoryAndGuardsPaths() async throws {
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        let tools = root.appendingPathComponent("tools", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        _ = try writeSkill(at: vault.appendingPathComponent("alpha"), name: "alpha", body: "alpha")

        let state = try makeState(vault: vault, target: tools)
        state.scanFromDisk(presentSheetIfDiscoveriesFound: false)
        await waitUntilIdle(state)

        // 拒绝添加中心库或其子目录
        state.beginAddingLocalProject(at: vault)
        XCTAssertNil(state.pendingLocalProjectSetup)
        XCTAssertTrue(state.projectTargets.isEmpty)
        XCTAssertEqual(state.toastMessage, LocalProjectDirectoryError.insideVault.localizedDescription)

        // 选中无 skills 目录的空项目 -> 弹出创建配置
        let emptyApp = root.appendingPathComponent("empty-app", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyApp, withIntermediateDirectories: true)
        state.beginAddingLocalProject(at: emptyApp)
        let setup = try XCTUnwrap(state.pendingLocalProjectSetup)
        XCTAssertEqual(setup.projectName, "empty-app")

        // 拒绝越界路径与绝对路径
        XCTAssertFalse(state.confirmAddingLocalProject(projectURL: emptyApp, relativePath: "../escape", toolLabel: nil))
        XCTAssertNotNil(state.pendingErrorMessage)
        state.pendingErrorMessage = nil
        XCTAssertFalse(state.confirmAddingLocalProject(projectURL: emptyApp, relativePath: "/tmp/abs", toolLabel: nil))
        XCTAssertNotNil(state.pendingErrorMessage)
        state.pendingErrorMessage = nil

        // 默认预设为 .agents/skills，确认创建后可直接挂载中心库里的 Skill
        XCTAssertEqual(LocalProjectSkillDirectoryPreset.all.first?.relativePath, ".agents/skills")
        XCTAssertTrue(state.confirmAddingLocalProject(projectURL: emptyApp, relativePath: ".agents/skills", toolLabel: "Agents"))
        await waitUntilIdle(state)
        XCTAssertNil(state.pendingLocalProjectSetup)

        let expectedDir = emptyApp.appendingPathComponent(".agents/skills", isDirectory: true)
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedDir.path, isDirectory: &isDir) && isDir.boolValue)

        let projectTarget = try XCTUnwrap(state.projectTargets.first)
        XCTAssertEqual(projectTarget.name, "empty-app")
        XCTAssertEqual(state.selectedFilter, .target(projectTarget.id))

        state.toggleMount(skillID: "alpha", targetID: projectTarget.id)
        XCTAssertTrue(state.manifest.skills["alpha"]?.mountedTargets.contains(projectTarget.id) == true)
        let mountedLink = expectedDir.appendingPathComponent("alpha")
        XCTAssertTrue(SymlinkManager(vaultRootURL: vault).isSymbolicLink(at: mountedLink))
    }

    @MainActor
    private func makeState(vault: URL, target: URL) throws -> AppState {
        let service = VaultService(vaultRootURL: vault)
        let state = AppState(vaultService: service, vaultRootPath: vault.path)
        state.manifest.scanTargets = [
            MountTarget(
                id: "tools",
                name: "Tools",
                path: target.path,
                type: .global,
                mountMode: .symlink
            ),
        ]
        state.manifest.scanRoots = []
        try service.saveManifest(state.manifest)
        return state
    }

    @MainActor
    private func waitUntilIdle(_ state: AppState, timeout: TimeInterval = 8) async {
        let start = Date()
        while state.isScanning {
            if Date().timeIntervalSince(start) > timeout {
                XCTFail("扫描超时：\(state.pendingErrorMessage ?? "无错误信息")")
                return
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func writeSkill(at directory: URL, name: String, body: String) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let markdown = "---\nname: \(name)\ndescription: hello\n---\n\(body)\n"
        try markdown.write(to: directory.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        return markdown
    }
}
