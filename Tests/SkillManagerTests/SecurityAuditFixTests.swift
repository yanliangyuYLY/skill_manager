// Created by a

import Foundation
import XCTest
@testable import SkillManager

final class SecurityAuditFixTests: XCTestCase {
    private var sandboxRoot: URL!

    override func setUpWithError() throws {
        sandboxRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("skill-manager-audit-fix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let sandboxRoot, FileManager.default.fileExists(atPath: sandboxRoot.path) {
            try? FileManager.default.removeItem(at: sandboxRoot)
        }
    }

    /// 漏洞 1：覆盖中心库过程中，若新目录复制/移入失败，必须把刚移入 `.trash` 的旧中心库目录回滚复原。
    func testOverwriteVaultFailureRollsBackOriginalVaultDirectory() throws {
        let vaultRoot = sandboxRoot.appendingPathComponent("vault", isDirectory: true)
        let targetRoot = sandboxRoot.appendingPathComponent("claude-skills", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: targetRoot, withIntermediateDirectories: true)

        let existingVaultSkill = vaultRoot.appendingPathComponent("demo-skill", isDirectory: true)
        try writeSkill(at: existingVaultSkill, name: "demo-skill", body: "ORIGINAL-VAULT-CONTENT")

        // 制造一个不可读子目录的新外部目录，使跨卷复制阶段必定抛错，从而触发回滚路径。
        let incomingSkill = targetRoot.appendingPathComponent("demo-skill", isDirectory: true)
        try writeSkill(at: incomingSkill, name: "demo-skill", body: "INCOMING-BROKEN")
        let lockedSubdir = incomingSkill.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedSubdir, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: lockedSubdir.appendingPathComponent("file.txt"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedSubdir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedSubdir.path)
        }

        let service = VaultService(vaultRootURL: vaultRoot)
        var manifest = VaultManifest.defaultEmpty()
        manifest.scanTargets = [
            MountTarget(id: "claude-global", name: "Claude", path: targetRoot.path, type: .global, mountMode: .symlink)
        ]
        let parsed = try SkillMetadataParser.parseSkillDirectory(at: existingVaultSkill)
        manifest.skills["demo-skill"] = SkillItem(
            id: "demo-skill",
            folderName: "demo-skill",
            nativeName: parsed.nativeName,
            nativeDescription: parsed.nativeDescription,
            estimatedTokens: parsed.estimatedTokens,
            updatedAt: Date(),
            currentSkillMarkdownHash: parsed.skillMarkdownHash,
            rawSkillMarkdown: parsed.rawSkillMarkdown,
            fileTree: parsed.fileTree
        )

        let discovery = DiscoveredSkill(
            id: UUID(),
            folderName: "demo-skill",
            discoveredPath: incomingSkill.path,
            sourceTargetID: "claude-global",
            nativeName: "demo-skill",
            nativeDescription: "incoming",
            directoryContentHash: String(repeating: "a", count: 64),
            estimatedTokens: 10,
            conflict: .contentDiffers(existingSkillID: "demo-skill"),
            resolution: .overwriteVault,
            isSelected: true
        )

        XCTAssertThrowsError(try service.adopt(discovery, in: &manifest, forceCrossVolumeCopy: true))

        // 验证原中心库目录已被自动回滚，内容完好，且废纸篓未残留原备份。
        let restoredContent = try String(contentsOf: existingVaultSkill.appendingPathComponent("SKILL.md"), encoding: .utf8)
        XCTAssertTrue(restoredContent.contains("ORIGINAL-VAULT-CONTENT"))
        let trashItems = try TrashService(vaultRootURL: vaultRoot).listItems()
        XCTAssertTrue(trashItems.isEmpty)
    }

    /// 漏洞 2：后台扫描进行中，用户在主线程修改手写简介、备注、标签和新增预设，扫描回主线程后不能覆盖丢失。
    @MainActor
    func testConcurrentEditsDuringBackgroundScanArePreserved() async throws {
        let vaultRoot = sandboxRoot.appendingPathComponent("vault-merge", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)
        try writeSkill(
            at: vaultRoot.appendingPathComponent("alpha", isDirectory: true),
            name: "alpha",
            body: "Alpha body"
        )

        let service = VaultService(vaultRootURL: vaultRoot)
        let suiteName = "SecurityAuditFixTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = AppState(
            vaultService: service,
            secretStore: InMemorySecretStore(),
            userDefaults: defaults,
            fileWatcher: NoOpFileWatcher()
        )
        // 先跑一次初始扫描，让 alpha 进 manifest。
        state.scanFromDisk(presentSheetIfDiscoveriesFound: false)
        try await waitUntil { !state.isScanning && state.manifest.skills["alpha"] != nil }

        // 启动第二次后台扫描，并立刻在主线程并发修改简介、备注、标签和新建预设。
        state.scanFromDisk(presentSheetIfDiscoveriesFound: false)
        state.updateUserSummary("我的并发手写简介", for: "alpha")
        state.updateUserNotes("并发个人备注", for: "alpha")
        state.addTag("important", to: "alpha")
        _ = state.saveProfile(
            editingProfileID: nil,
            name: "并发新建预设",
            targetID: state.manifest.scanTargets[0].id,
            skillIDs: ["alpha"]
        )

        try await waitUntil { !state.isScanning }

        // 内存和磁盘 manifest 都必须保留期间所有用户编辑。
        XCTAssertEqual(state.manifest.skills["alpha"]?.userSummary, "我的并发手写简介")
        XCTAssertEqual(state.manifest.skills["alpha"]?.userNotes, "并发个人备注")
        XCTAssertEqual(state.manifest.skills["alpha"]?.tags, ["important"])
        XCTAssertTrue(state.manifest.profiles.contains { $0.name == "并发新建预设" })

        let persisted = try service.loadManifest()
        XCTAssertEqual(persisted.skills["alpha"]?.userSummary, "我的并发手写简介")
        XCTAssertEqual(persisted.skills["alpha"]?.userNotes, "并发个人备注")
        XCTAssertEqual(persisted.skills["alpha"]?.tags, ["important"])
        XCTAssertTrue(persisted.profiles.contains { $0.name == "并发新建预设" })
    }

    /// 漏洞 4：切换中心库必须使用注入的 UserDefaults、刷新废纸篓列表，并作废旧中心库的异步 AI/批量任务与弹窗状态。
    @MainActor
    func testUpdateVaultRootPathResetsOldStateAndUsesInjectedDefaults() async throws {
        let vaultA = sandboxRoot.appendingPathComponent("vault-a", isDirectory: true)
        let vaultB = sandboxRoot.appendingPathComponent("vault-b", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultA.appendingPathComponent(".trash", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vaultB, withIntermediateDirectories: true)
        try writeSkill(at: vaultA.appendingPathComponent("alpha", isDirectory: true), name: "alpha", body: "A")
        try writeSkill(at: vaultA.appendingPathComponent(".trash/20261210-120000-old", isDirectory: true), name: "old", body: "OLD")
        try writeSkill(at: vaultB.appendingPathComponent("alpha", isDirectory: true), name: "alpha", body: "B")

        let suiteName = "SecurityAuditFixTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let slowTransport = DelayedSummaryTransport(delayNanoseconds: 250_000_000, replyText: "旧中心库生成的简介")
        var aiSettings = AISummarySettings()
        aiSettings.isEnabled = true
        aiSettings.baseURL = "http://localhost:11434/v1"

        let state = AppState(
            vaultService: VaultService(vaultRootURL: vaultA),
            secretStore: InMemorySecretStore(),
            aiSummaryService: AISummaryService(transport: slowTransport),
            userDefaults: defaults,
            aiSettings: aiSettings,
            fileWatcher: NoOpFileWatcher()
        )
        state.scanFromDisk(presentSheetIfDiscoveriesFound: false)
        try await waitUntil { !state.isScanning && state.manifest.skills["alpha"] != nil }
        state.refreshTrashItems()
        XCTAssertEqual(state.trashItems.count, 1)

        // 启动旧中心库的单条 AI 简介请求与 Diff 弹窗状态。
        state.generateAISummary(for: "alpha", strategy: .replaceManual)
        state.activeConflictDiffDiscoveryID = UUID()
        XCTAssertTrue(state.generatingSummarySkillIDs.contains("alpha"))

        // 切换到新中心库 vaultB（不传 userDefaults 参数，应落入注入的 defaults）。
        state.updateVaultRootPath(vaultB.path)
        XCTAssertEqual(defaults.string(forKey: AppState.vaultRootDefaultsKey), vaultB.path)
        XCTAssertTrue(state.trashItems.isEmpty)
        XCTAssertNil(state.activeConflictDiffDiscoveryID)
        XCTAssertTrue(state.generatingSummarySkillIDs.isEmpty)

        // 等待旧中心库的慢 AI 请求返回，确认绝不会污染新中心库的同名 Skill。
        try await Task.sleep(nanoseconds: 350_000_000)
        try await waitUntil { !state.isScanning }
        XCTAssertNil(state.manifest.skills["alpha"]?.aiSummary)
    }

    /// 漏洞 5：moveToTrash 跨卷模式执行“复制 → 哈希比对 → 删源”，校验成功后源删除且备份完整。
    func testMoveToTrashCrossVolumeVerifiesDirectoryAndFileHashes() throws {
        let vaultRoot = sandboxRoot.appendingPathComponent("vault-trash-xv", isDirectory: true)
        let externalRoot = sandboxRoot.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalRoot, withIntermediateDirectories: true)

        let dirSource = externalRoot.appendingPathComponent("sample-skill", isDirectory: true)
        try writeSkill(at: dirSource, name: "sample-skill", body: "Cross volume content")
        let expectedDirHash = try SkillHashing.directoryContentHash(at: dirSource)

        let fileSource = externalRoot.appendingPathComponent("loose.txt", isDirectory: false)
        let fileData = Data("hello cross volume".utf8)
        try fileData.write(to: fileSource)

        let manager = SymlinkManager(vaultRootURL: vaultRoot)
        let trashedDir = try manager.moveToTrash(itemAt: dirSource, forceCrossVolumeCopy: true)
        XCTAssertNil(LStatEntry.at(dirSource))
        XCTAssertEqual(try SkillHashing.directoryContentHash(at: trashedDir), expectedDirHash)

        let trashedFile = try manager.moveToTrash(itemAt: fileSource, forceCrossVolumeCopy: true)
        XCTAssertNil(LStatEntry.at(fileSource))
        XCTAssertEqual(try Data(contentsOf: trashedFile), fileData)
    }

    /// 漏洞 6：`.trash` 目录尚未创建时点击 `openTrashInFinder()` 弹出友好 Toast，而非静默失败。
    @MainActor
    func testOpenTrashInFinderShowsToastWhenTrashDirectoryDoesNotExist() throws {
        let vaultRoot = sandboxRoot.appendingPathComponent("vault-no-trash", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)

        let state = AppState(
            vaultService: VaultService(vaultRootURL: vaultRoot),
            secretStore: InMemorySecretStore(),
            fileWatcher: NoOpFileWatcher()
        )
        state.openTrashInFinder()
        XCTAssertEqual(state.toastMessage, "废纸篓目前为空，尚未生成目录")
        XCTAssertNil(LStatEntry.at(vaultRoot.appendingPathComponent(".trash", isDirectory: true)))
    }

    /// 动态全局目标清理：磁盘目录已不存在且无挂载/预设引用时自动清理；手动移除会记录 dismissed 防止重启复活。
    @MainActor
    func testDiscoverPrunesMissingUnusedGlobalTargetAndRespectsDismissed() throws {
        let vaultRoot = sandboxRoot.appendingPathComponent("vault-prune-targets", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)

        let suiteName = "SecurityAuditFixTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = VaultService(vaultRootURL: vaultRoot)
        var initialManifest = VaultManifest.defaultEmpty()
        let missingGeminiPath = sandboxRoot.appendingPathComponent("uninstalled-gemini", isDirectory: true).path
        let missingCursorPath = sandboxRoot.appendingPathComponent("uninstalled-cursor", isDirectory: true).path
        initialManifest.scanTargets = [
            MountTarget(id: "gemini-global", name: "Gemini CLI (Global)", path: missingGeminiPath, type: .global, mountMode: .symlink),
            MountTarget(id: "cursor-global", name: "Cursor (Global)", path: missingCursorPath, type: .global, mountMode: .symlink),
        ]
        initialManifest.profiles = [
            SkillProfile(id: "p1", name: "Keep Cursor", targetID: "cursor-global", skillIDs: [])
        ]
        try service.saveManifest(initialManifest)

        let state = AppState(
            vaultService: service,
            secretStore: InMemorySecretStore(),
            userDefaults: defaults,
            fileWatcher: NoOpFileWatcher()
        )
        // 先标记所有其余内置目录为已手动移除，避免受测试机本机目录干扰。
        defaults.set(
            ["claude-global", "gemini-global", "cursor-global", "codex-global", "gemini-config-global", "agents-global", "grok-global"],
            forKey: AppState.dismissedGlobalTargetIDsDefaultsKey
        )

        state.discoverAdditionalGlobalTargets()
        // 未被引用的失效 gemini-global 已被清理；被 Profile 引用的 cursor-global 保留；已 dismissed 的本机目录不会复活。
        XCTAssertFalse(state.manifest.scanTargets.contains { $0.id == "gemini-global" })
        XCTAssertTrue(state.manifest.scanTargets.contains { $0.id == "cursor-global" })

        state.removeTarget(id: "cursor-global")
        XCTAssertFalse(state.manifest.scanTargets.contains { $0.id == "cursor-global" })
        let dismissed = Set(defaults.stringArray(forKey: AppState.dismissedGlobalTargetIDsDefaultsKey) ?? [])
        XCTAssertTrue(dismissed.contains("cursor-global"))
    }

    // MARK: - Helpers

    private func writeSkill(at dir: URL, name: String, body: String) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let markdown = "---\nname: \(name)\ndescription: Test skill \(name)\n---\n\n\(body)\n"
        try Data(markdown.utf8).write(to: dir.appendingPathComponent("SKILL.md"))
    }

    @MainActor
    private func waitUntil(timeoutSeconds: TimeInterval = 5.0, condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while !condition() {
            if Date() > deadline {
                XCTFail("等待条件超时")
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

private struct DelayedSummaryTransport: AISummaryTransportProtocol {
    let delayNanoseconds: UInt64
    let replyText: String

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(nanoseconds: delayNanoseconds)
        let json = """
        {"choices":[{"message":{"content":"\(replyText)"}}]}
        """
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "http://localhost:11434/v1/chat/completions")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )!
        return (Data(json.utf8), response)
    }
}
