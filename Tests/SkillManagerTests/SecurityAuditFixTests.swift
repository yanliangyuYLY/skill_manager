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

    func testOverwriteVaultFailureRollsBackOriginalVaultDirectory() throws {
        let vaultRoot = sandboxRoot.appendingPathComponent("vault", isDirectory: true)
        let targetRoot = sandboxRoot.appendingPathComponent("claude-skills", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: targetRoot, withIntermediateDirectories: true)

        let existingVaultSkill = vaultRoot.appendingPathComponent("demo-skill", isDirectory: true)
        try writeSkill(at: existingVaultSkill, name: "demo-skill", body: "ORIGINAL-VAULT-CONTENT")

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
            MountTarget(id: "claude-global", name: "Claude", path: targetRoot.path, type: .global)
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

        XCTAssertThrowsError(try service.adopt(discovery, in: &manifest))

        let restoredContent = try String(contentsOf: existingVaultSkill.appendingPathComponent("SKILL.md"), encoding: .utf8)
        XCTAssertTrue(restoredContent.contains("ORIGINAL-VAULT-CONTENT"))
        let trashItems = try TrashService(vaultRootURL: vaultRoot).listItems()
        XCTAssertTrue(trashItems.isEmpty)
    }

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
            userDefaults: defaults,
            fileWatcher: NoOpFileWatcher()
        )
        state.scanFromDisk(presentSheetIfDiscoveriesFound: false)
        try await waitUntil { !state.isScanning && state.manifest.skills["alpha"] != nil }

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

        let state = AppState(
            vaultService: VaultService(vaultRootURL: vaultA),
            userDefaults: defaults,
            fileWatcher: NoOpFileWatcher()
        )
        state.scanFromDisk(presentSheetIfDiscoveriesFound: false)
        try await waitUntil { !state.isScanning && state.manifest.skills["alpha"] != nil }
        state.refreshTrashItems()
        XCTAssertEqual(state.trashItems.count, 1)

        state.activeConflictDiffContext = .discovery(UUID())
        state.pendingDriftedUnmount = DriftedUnmountAlert(
            id: UUID(),
            skillID: "alpha",
            targetID: "tools",
            targetName: "Tools",
            reason: "drifted"
        )

        state.updateVaultRootPath(vaultB.path)
        XCTAssertEqual(defaults.string(forKey: AppState.vaultRootDefaultsKey), vaultB.path)
        XCTAssertTrue(state.trashItems.isEmpty)
        XCTAssertNil(state.activeConflictDiffContext)
        XCTAssertNil(state.pendingDriftedUnmount)

        try await waitUntil { !state.isScanning }
        XCTAssertTrue(state.manifest.skills["alpha"]?.rawSkillMarkdown?.contains("B") == true)
    }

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

        let manager = DirectoryMountManager(vaultRootURL: vaultRoot)
        let trashedDir = try manager.moveToTrash(itemAt: dirSource, forceCrossVolumeCopy: true)
        XCTAssertNil(LStatEntry.at(dirSource))
        XCTAssertEqual(try SkillHashing.directoryContentHash(at: trashedDir), expectedDirHash)

        let trashedFile = try manager.moveToTrash(itemAt: fileSource, forceCrossVolumeCopy: true)
        XCTAssertNil(LStatEntry.at(fileSource))
        XCTAssertEqual(try Data(contentsOf: trashedFile), fileData)
    }

    @MainActor
    func testOpenTrashInFinderShowsToastWhenTrashDirectoryDoesNotExist() throws {
        let vaultRoot = sandboxRoot.appendingPathComponent("vault-no-trash", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)

        let state = AppState(
            vaultService: VaultService(vaultRootURL: vaultRoot),
            fileWatcher: NoOpFileWatcher()
        )
        state.openTrashInFinder()
        XCTAssertEqual(state.toastMessage, "废纸篓目前为空，尚未生成目录")
        XCTAssertNil(LStatEntry.at(vaultRoot.appendingPathComponent(".trash", isDirectory: true)))
    }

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
            MountTarget(id: "gemini-global", name: "Gemini CLI (Global)", path: missingGeminiPath, type: .global),
            MountTarget(id: "cursor-global", name: "Cursor (Global)", path: missingCursorPath, type: .global),
        ]
        initialManifest.profiles = [
            SkillProfile(id: "p1", name: "Keep Cursor", targetID: "cursor-global", skillIDs: [])
        ]
        try service.saveManifest(initialManifest)

        let state = AppState(
            vaultService: service,
            userDefaults: defaults,
            fileWatcher: NoOpFileWatcher()
        )
        defaults.set(
            ["claude-global", "gemini-global", "cursor-global", "codex-global", "gemini-config-global", "agents-global", "grok-global"],
            forKey: AppState.dismissedGlobalTargetIDsDefaultsKey
        )

        state.discoverAdditionalGlobalTargets()
        XCTAssertFalse(state.manifest.scanTargets.contains { $0.id == "gemini-global" })
        XCTAssertTrue(state.manifest.scanTargets.contains { $0.id == "cursor-global" })

        state.removeTarget(id: "cursor-global")
        XCTAssertFalse(state.manifest.scanTargets.contains { $0.id == "cursor-global" })
        let dismissed = Set(defaults.stringArray(forKey: AppState.dismissedGlobalTargetIDsDefaultsKey) ?? [])
        XCTAssertTrue(dismissed.contains("cursor-global"))
    }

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
