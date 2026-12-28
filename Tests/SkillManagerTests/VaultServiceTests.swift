// Created by a

import Foundation
import XCTest
@testable import SkillManager

final class VaultServiceTests: XCTestCase {
    private var sandbox: URL!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SkillManager-Vault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sandbox = root
    }

    override func tearDownWithError() throws {
        if sandbox != nil {
            try? FileManager.default.removeItem(at: sandbox)
        }
        sandbox = nil
    }

    func testLoadMissingManifestIsDefaultAndDoesNotCreateFile() throws {
        let service = VaultService(vaultRootURL: sandbox.appendingPathComponent("vault", isDirectory: true))
        let manifest = try service.loadManifest()
        XCTAssertEqual(
            manifest.scanTargets.map(\.id),
            ["claude-global", "gemini-global", "cursor-global", "codex-global"]
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.manifestURL.path))
    }

    func testScanDiscoversProjectTargetsWithDepthAndIgnores() throws {
        let projects = try makeDirectory("projects")
        let vault = try makeDirectory("vault")
        _ = try makeSkill(named: "root-skill", under: projects.appendingPathComponent(".claude/skills", isDirectory: true), markdown: skillText(name: "Root", body: "root"))
        _ = try makeSkill(named: "alpha", under: projects.appendingPathComponent("app/.claude/skills", isDirectory: true), markdown: skillText(name: "Alpha", body: "alpha"))
        _ = try makeSkill(named: "agent-one", under: projects.appendingPathComponent("app/.agent/skills", isDirectory: true), markdown: skillText(name: "Agent", body: "agent"))
        _ = try makeSkill(named: "beta", under: projects.appendingPathComponent("a/b/.claude/skills", isDirectory: true), markdown: skillText(name: "Beta", body: "beta"))
        _ = try makeSkill(named: "gamma", under: projects.appendingPathComponent("a/b/c/.claude/skills", isDirectory: true), markdown: skillText(name: "Gamma", body: "gamma"))
        _ = try makeSkill(named: "evil", under: projects.appendingPathComponent("app/node_modules/lib/.claude/skills", isDirectory: true), markdown: skillText(name: "Evil", body: "evil"))
        _ = try makeSkill(named: "hid", under: projects.appendingPathComponent(".secret/.claude/skills", isDirectory: true), markdown: skillText(name: "Hid", body: "hid"))

        let outside = try makeDirectory("outside")
        _ = try makeSkill(named: "linked", under: outside.appendingPathComponent(".claude/skills", isDirectory: true), markdown: skillText(name: "Linked", body: "linked"))
        try FileManager.default.createSymbolicLink(
            at: projects.appendingPathComponent("link", isDirectory: false),
            withDestinationURL: outside
        )

        let appSkills = projects.appendingPathComponent("app/.claude/skills", isDirectory: true)
        let preservedID = SkillHashing.stableTargetID(prefix: "project", expandedPath: appSkills.path)
        let preserved = MountTarget(
            id: preservedID,
            name: "Custom",
            path: appSkills.path,
            type: .project
        )
        let root = ScanRoot(
            id: "root-test",
            path: projects.path,
            maxDepth: 2,
            ignoredNames: ScanRoot.defaultIgnoredNames,
            skillDirPatterns: ScanRoot.defaultSkillDirPatterns
        )
        let manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [preserved],
            scanRoots: [root]
        )
        let result = try VaultService(vaultRootURL: vault).scanAll(currentManifest: manifest)

        let custom = try XCTUnwrap(result.manifest.scanTargets.first { $0.id == preservedID })
        XCTAssertEqual(custom.name, "Custom")

        let names = Set(result.discoveries.map(\.folderName))
        XCTAssertEqual(names, ["agent-one", "alpha", "beta", "root-skill"])
        XCTAssertTrue(result.discoveries.allSatisfy { $0.conflict == .none && $0.resolution == .adopt && $0.isSelected })

        let targetPaths = result.manifest.scanTargets.map(\.path).joined(separator: "\n")
        XCTAssertFalse(targetPaths.contains("node_modules"))
        XCTAssertFalse(targetPaths.contains("gamma"))
        XCTAssertFalse(targetPaths.contains(".secret"))
        XCTAssertFalse(names.contains("linked"))

        let stored = try VaultService(vaultRootURL: vault).loadManifest()
        XCTAssertEqual(Set(stored.scanTargets.map(\.id)), Set(result.manifest.scanTargets.map(\.id)))
        XCTAssertNil(stored.skills["alpha"]?.rawSkillMarkdown)
    }

    func testScanMergesVaultSkillsAndDropsStaleEntries() throws {
        let vault = try makeDirectory("vault")
        let markdown = skillText(name: "Real Name", body: "hello vault")
        let realDir = try makeSkill(named: "real", under: vault, markdown: markdown)
        try Data("notes".utf8).write(to: realDir.appendingPathComponent("guide.txt"))
        let realHash = try SkillHashing.skillMarkdownHash(in: realDir)

        var real = SkillItem(
            id: "real",
            folderName: "real",
            nativeName: "stale-name",
            nativeDescription: "old",
            userSummary: "手写",
            userNotes: "保留",
            tags: ["办公"],
            sourceURL: "https://example.com/real",
            mountedTargets: ["missing-target"],
            estimatedTokens: 1,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        real.summaryBasedOnHash = realHash
        let ghost = SkillItem(
            id: "ghost",
            folderName: "ghost",
            nativeName: "Ghost",
            mountedTargets: ["tools"],
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [],
            skills: ["real": real, "ghost": ghost]
        )
        let result = try VaultService(vaultRootURL: vault).scanAll(currentManifest: manifest)
        let skill = try XCTUnwrap(result.manifest.skills["real"])
        XCTAssertNil(result.manifest.skills["ghost"])
        XCTAssertEqual(skill.nativeName, "Real Name")
        XCTAssertEqual(skill.userSummary, "手写")
        XCTAssertEqual(skill.userNotes, "保留")
        XCTAssertEqual(skill.tags, ["办公"])
        XCTAssertEqual(skill.sourceURL, "https://example.com/real")
        XCTAssertEqual(skill.currentSkillMarkdownHash, realHash)
        XCTAssertEqual(skill.rawSkillMarkdown, markdown)
        XCTAssertEqual(skill.mountedTargets, [])
        XCTAssertEqual(skill.estimatedTokens, Int(ceil(Double(markdown.count) / 4.0)))
        XCTAssertTrue(skill.fileTree.contains { $0.name == "SKILL.md" })
        XCTAssertEqual(try skillMarkdownData(realDir), Data(markdown.utf8))
    }

    func testScanClassifiesSyncedDriftedFreshAndLegacySymlinkConflicts() throws {
        let vault = try makeDirectory("vault")
        let sameMarkdown = skillText(name: "Same", body: "same-body")
        let diffMarkdown = skillText(name: "Diff", body: "vault-body")
        let sameDir = try makeSkill(named: "same", under: vault, markdown: sameMarkdown)
        let diffDir = try makeSkill(named: "diff", under: vault, markdown: diffMarkdown)

        let projectA = try makeDirectory("project-a")
        try FileManager.default.copyItem(at: sameDir, to: projectA.appendingPathComponent("same", isDirectory: true))
        _ = try makeSkill(named: "diff", under: projectA, markdown: skillText(name: "Diff", body: "project-edit"))
        _ = try makeSkill(named: "fresh", under: projectA, markdown: skillText(name: "Fresh", body: "fresh-body"))

        let legacyTarget = try makeDirectory("legacy-target")
        try FileManager.default.createSymbolicLink(
            at: legacyTarget.appendingPathComponent("same", isDirectory: false),
            withDestinationURL: sameDir
        )

        let manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [
                MountTarget(id: "project-a", name: "ProjectA", path: projectA.path, type: .project),
                MountTarget(id: "legacy", name: "Legacy", path: legacyTarget.path, type: .global),
            ]
        )
        let result = try ScannerService(vaultRootURL: vault).scan(manifest: manifest)

        let byName = Dictionary(uniqueKeysWithValues: result.discoveries.map { ($0.folderName + "@" + ($0.sourceTargetID ?? ""), $0) })
        XCTAssertNil(byName["same@project-a"])

        let fresh = try XCTUnwrap(byName["fresh@project-a"])
        XCTAssertEqual(fresh.conflict, .none)
        XCTAssertEqual(fresh.resolution, .adopt)
        XCTAssertTrue(fresh.isSelected)

        let drifted = try XCTUnwrap(byName["diff@project-a"])
        XCTAssertEqual(drifted.conflict, .contentDiffers(existingSkillID: "diff"))
        XCTAssertEqual(drifted.resolution, .skip)
        XCTAssertFalse(drifted.isSelected)

        let sameSkill = try XCTUnwrap(result.manifest.skills["same"])
        XCTAssertEqual(sameSkill.mountedTargets, ["project-a"])
        XCTAssertEqual(sameSkill.mountHealthByTargetID["project-a"], .synced)
        if case .conflict = sameSkill.mountHealthByTargetID["legacy"] {
        } else {
            XCTFail("legacy symlink must be marked as conflict")
        }

        let diffSkill = try XCTUnwrap(result.manifest.skills["diff"])
        XCTAssertEqual(diffSkill.mountedTargets, ["project-a"])
        XCTAssertEqual(diffSkill.mountHealthByTargetID["project-a"], .drifted)

        XCTAssertEqual(try skillMarkdownData(sameDir), Data(sameMarkdown.utf8))
        XCTAssertEqual(try skillMarkdownData(diffDir), Data(diffMarkdown.utf8))
    }

    func testManualDirectoryDeletionClearsMountedTargets() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let markdown = skillText(name: "Keeper", body: "keep")
        let source = try makeSkill(named: "keeper", under: tools, markdown: markdown)
        let original = try skillMarkdownData(source)
        let service = VaultService(vaultRootURL: vault)
        var manifest = baseManifest(tools: tools)
        try service.adopt(discovered(folderName: "keeper", path: source, targetID: "tools"), in: &manifest)

        guard case .directory = LStatEntry.at(source) else {
            return XCTFail("adopted source should remain a real directory")
        }
        try FileManager.default.removeItem(at: source)
        let scanned = try service.scanAll(currentManifest: manifest)
        let skill = try XCTUnwrap(scanned.manifest.skills["keeper"])
        XCTAssertEqual(skill.mountedTargets, [])
        XCTAssertEqual(skill.mountHealthByTargetID["tools"], .unmounted)
        let stored = try service.loadManifest()
        XCTAssertEqual(stored.skills["keeper"]?.mountedTargets, [])
        XCTAssertEqual(try skillMarkdownData(vault.appendingPathComponent("keeper", isDirectory: true)), original)
    }

    func testAdoptCopiesIntoVaultAndKeepsSourceAsRealDirectory() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let markdown = skillText(name: "Notes", body: "do not touch")
        let source = try makeSkill(named: "notes", under: tools, markdown: markdown)
        try Data("side".utf8).write(to: source.appendingPathComponent("guide.txt"))
        let originalMarkdown = try skillMarkdownData(source)
        let originalGuide = try Data(contentsOf: source.appendingPathComponent("guide.txt"))

        let service = VaultService(vaultRootURL: vault)
        var manifest = baseManifest(tools: tools)
        let discovery = discovered(folderName: "notes", path: source, targetID: "tools")
        try service.adopt(discovery, in: &manifest)

        let vaultSkill = vault.appendingPathComponent("notes", isDirectory: true)
        guard case .directory = LStatEntry.at(vaultSkill) else {
            return XCTFail("vault skill should be a real directory")
        }
        guard case .directory = LStatEntry.at(source) else {
            return XCTFail("original project skill must remain a real directory")
        }
        XCTAssertFalse(LStatEntry.isSymbolicLink(source))
        XCTAssertEqual(try skillMarkdownData(vaultSkill), originalMarkdown)
        XCTAssertEqual(try Data(contentsOf: vaultSkill.appendingPathComponent("guide.txt")), originalGuide)
        XCTAssertEqual(try skillMarkdownData(source), originalMarkdown)
        XCTAssertEqual(manifest.skills["notes"]?.mountedTargets, ["tools"])
        XCTAssertEqual(manifest.skills["notes"]?.mountHealthByTargetID["tools"], .synced)

        let stored = try service.loadManifest()
        XCTAssertEqual(stored.skills["notes"]?.mountedTargets, ["tools"])
        XCTAssertEqual(stored.skills["notes"]?.nativeName, "Notes")
        XCTAssertNil(stored.skills["notes"]?.rawSkillMarkdown)
        let raw = try String(contentsOf: service.manifestURL, encoding: .utf8)
        XCTAssertFalse(raw.contains("rawSkillMarkdown"))
        XCTAssertFalse(raw.contains("mount_mode"))
    }

    func testAdoptSkipAndOccupiedDestinationLeaveSourceUntouched() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let markdown = skillText(name: "Wild", body: "stay")
        let source = try makeSkill(named: "wild", under: tools, markdown: markdown)
        let original = try skillMarkdownData(source)
        var manifest = baseManifest(tools: tools)
        let service = VaultService(vaultRootURL: vault)

        var skipped = discovered(folderName: "wild", path: source, targetID: "tools")
        skipped.resolution = .skip
        try service.adopt(skipped, in: &manifest)
        guard case .directory = LStatEntry.at(source) else {
            return XCTFail("skip should leave the source directory")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.manifestURL.path))

        _ = try makeSkill(named: "wild", under: vault, markdown: skillText(name: "Wild", body: "already"))
        manifest.skills["wild"] = SkillItem(
            id: "wild",
            folderName: "wild",
            nativeName: "Wild",
            updatedAt: Date()
        )
        var adoptAgain = discovered(folderName: "wild", path: source, targetID: "tools")
        adoptAgain.resolution = .adopt
        XCTAssertThrowsError(try service.adopt(adoptAgain, in: &manifest)) { error in
            guard case SkillServiceError.targetOccupied = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        guard case .directory = LStatEntry.at(source) else {
            return XCTFail("failed adopt should keep the source")
        }
        XCTAssertEqual(try skillMarkdownData(source), original)
        XCTAssertEqual(try skillMarkdownData(vault.appendingPathComponent("wild", isDirectory: true)), Data(skillText(name: "Wild", body: "already").utf8))
    }

    func testRenameCoexistCopiesToVaultWithNewNameAndLeavesProjectDirectoryUntouched() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let originalMarkdown = skillText(name: "PDF Helper", body: "original")
        let renamedMarkdown = skillText(name: "PDF Helper", body: "project-custom")
        let vaultSkill = try makeSkill(named: "pdf", under: vault, markdown: originalMarkdown)
        let projectDir = try makeSkill(named: "pdf", under: tools, markdown: renamedMarkdown)
        let originalBytes = try skillMarkdownData(vaultSkill)
        let renamedBytes = try skillMarkdownData(projectDir)

        var manifest = baseManifest(tools: tools)
        manifest.skills["pdf"] = SkillItem(
            id: "pdf",
            folderName: "pdf",
            nativeName: "PDF Helper",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        var invalid = discovered(folderName: "pdf", path: projectDir, targetID: "tools", conflict: .contentDiffers(existingSkillID: "pdf"), resolution: .renameCoexist(newName: "../escape"))
        XCTAssertThrowsError(try VaultService(vaultRootURL: vault).adopt(invalid, in: &manifest)) { error in
            guard case SkillServiceError.invalidFolderName = error else {
                return XCTFail("unexpected \(error)")
            }
        }

        invalid.resolution = .renameCoexist(newName: "pdf-v2")
        let service = VaultService(vaultRootURL: vault)
        try service.adopt(invalid, in: &manifest)

        let v2 = vault.appendingPathComponent("pdf-v2", isDirectory: true)
        XCTAssertEqual(try skillMarkdownData(vaultSkill), originalBytes)
        XCTAssertEqual(try skillMarkdownData(v2), renamedBytes)
        guard case .directory = LStatEntry.at(projectDir) else {
            return XCTFail("project directory should remain in place as real directory")
        }
        XCTAssertEqual(try skillMarkdownData(projectDir), renamedBytes)
        XCTAssertNil(LStatEntry.at(tools.appendingPathComponent("pdf-v2")))
        XCTAssertEqual(manifest.skills["pdf-v2"]?.nativeName, "PDF Helper")
        XCTAssertEqual(manifest.skills["pdf-v2"]?.mountedTargets, [])
    }

    func testMergeDeduplicateLinksIdenticalRealDirectoryWithoutTouchingDisk() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let markdown = skillText(name: "Dup", body: "identical")
        let vaultSkill = try makeSkill(named: "dup", under: vault, markdown: markdown)
        let original = try skillMarkdownData(vaultSkill)
        let projectCopy = tools.appendingPathComponent("dup", isDirectory: true)
        try FileManager.default.copyItem(at: vaultSkill, to: projectCopy)
        let service = VaultService(vaultRootURL: vault)
        var manifest = baseManifest(tools: tools)
        manifest.skills["dup"] = SkillItem(
            id: "dup",
            folderName: "dup",
            nativeName: "Dup",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let discovery = discovered(
            folderName: "dup",
            path: projectCopy,
            targetID: "tools",
            conflict: .identicalDuplicate(existingSkillID: "dup"),
            resolution: .mergeDeduplicate
        )
        try service.adopt(discovery, in: &manifest)

        guard case .directory = LStatEntry.at(projectCopy) else {
            return XCTFail("project copy should remain real directory")
        }
        XCTAssertFalse(LStatEntry.isSymbolicLink(projectCopy))
        XCTAssertEqual(try skillMarkdownData(projectCopy), original)
        XCTAssertEqual(manifest.skills["dup"]?.mountedTargets, ["tools"])
        XCTAssertEqual(manifest.skills["dup"]?.mountHealthByTargetID["tools"], .synced)
        XCTAssertTrue(try TrashService(vaultRootURL: vault).listItems().isEmpty)
    }

    func testOverwriteVaultAndPushVaultToTargetBidirectionalSync() throws {
        let vault = try makeDirectory("vault")
        let toolsA = try makeDirectory("tools-a")
        let toolsB = try makeDirectory("tools-b")
        let oldMarkdown = skillText(name: "Form", body: "version-one")
        let newMarkdown = skillText(name: "Form", body: "version-two")
        let vaultSkill = try makeSkill(named: "pdf", under: vault, markdown: oldMarkdown)
        let oldBytes = try skillMarkdownData(vaultSkill)
        let oldHash = try SkillHashing.skillMarkdownHash(in: vaultSkill)
        let copyA = try makeSkill(named: "pdf", under: toolsA, markdown: newMarkdown)
        let copyB = try makeSkill(named: "pdf", under: toolsB, markdown: oldMarkdown)
        let newBytes = try skillMarkdownData(copyA)

        var manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [
                MountTarget(id: "tools-a", name: "ToolsA", path: toolsA.path, type: .global),
                MountTarget(id: "tools-b", name: "ToolsB", path: toolsB.path, type: .project),
            ],
            skills: [
                "pdf": SkillItem(
                    id: "pdf",
                    folderName: "pdf",
                    nativeName: "Form",
                    nativeDescription: "old",
                    userSummary: "手写简介",
                    aiSummary: "AI 简介",
                    summaryBasedOnHash: oldHash,
                    userNotes: "备注",
                    tags: ["办公"],
                    sourceURL: "https://example.com/skill",
                    updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
                ),
            ]
        )
        let service = VaultService(vaultRootURL: vault)

        let pullDiscovery = discovered(
            folderName: "pdf",
            path: copyA,
            targetID: "tools-a",
            conflict: .contentDiffers(existingSkillID: "pdf"),
            resolution: .overwriteVault
        )
        try service.adopt(pullDiscovery, in: &manifest)
        let skill = try XCTUnwrap(manifest.skills["pdf"])
        XCTAssertEqual(skill.userSummary, "手写简介")
        XCTAssertEqual(skill.aiSummary, "AI 简介")
        XCTAssertEqual(skill.userNotes, "备注")
        XCTAssertEqual(skill.tags, ["办公"])
        XCTAssertEqual(skill.sourceURL, "https://example.com/skill")
        XCTAssertEqual(skill.summaryBasedOnHash, oldHash)
        XCTAssertTrue(skill.isSummaryStale)
        XCTAssertEqual(try skillMarkdownData(vaultSkill), newBytes)
        XCTAssertFalse(LStatEntry.isSymbolicLink(copyA))

        let scanned = try service.scanAll(currentManifest: manifest)
        manifest = scanned.manifest
        XCTAssertEqual(manifest.skills["pdf"]?.mountHealthByTargetID["tools-a"], .synced)
        XCTAssertEqual(manifest.skills["pdf"]?.mountHealthByTargetID["tools-b"], .drifted)

        try service.pushToTarget(skillID: "pdf", to: "tools-b", in: &manifest)
        XCTAssertEqual(try skillMarkdownData(copyB), newBytes)
        XCTAssertEqual(manifest.skills["pdf"]?.mountHealthByTargetID["tools-b"], .synced)

        let trashed = try skillMarkdowns(under: vault.appendingPathComponent(".trash", isDirectory: true))
        XCTAssertEqual(trashed.filter { $0 == oldBytes }.count, 2)
    }

    func testPullFromTargetDirectlyUpdatesVaultAndKeepsMetadata() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let v1 = skillText(name: "Tool", body: "v1")
        let v2 = skillText(name: "Tool", body: "v2-from-project")
        let vaultSkill = try makeSkill(named: "tool", under: vault, markdown: v1)
        let oldHash = try SkillHashing.skillMarkdownHash(in: vaultSkill)
        let targetSkill = try makeSkill(named: "tool", under: tools, markdown: v2)

        var manifest = baseManifest(tools: tools)
        manifest.skills["tool"] = SkillItem(
            id: "tool",
            folderName: "tool",
            nativeName: "Tool",
            userSummary: "手写简介",
            summaryBasedOnHash: oldHash,
            tags: ["效率"],
            mountedTargets: ["tools"],
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let service = VaultService(vaultRootURL: vault)
        try service.pullFromTarget(skillID: "tool", from: "tools", in: &manifest)

        XCTAssertEqual(try skillMarkdownData(vaultSkill), Data(v2.utf8))
        XCTAssertEqual(try skillMarkdownData(targetSkill), Data(v2.utf8))
        XCTAssertEqual(manifest.skills["tool"]?.userSummary, "手写简介")
        XCTAssertEqual(manifest.skills["tool"]?.tags, ["效率"])
        XCTAssertTrue(manifest.skills["tool"]?.isSummaryStale == true)
        XCTAssertEqual(manifest.skills["tool"]?.mountHealthByTargetID["tools"], .synced)
    }

    func testUnmountAndRemountRoundTripPersistsManifest() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let markdown = skillText(name: "Round", body: "round-trip")
        let source = try makeSkill(named: "round", under: tools, markdown: markdown)
        let original = try skillMarkdownData(source)
        let service = VaultService(vaultRootURL: vault)
        var manifest = baseManifest(tools: tools)
        try service.adopt(discovered(folderName: "round", path: source, targetID: "tools"), in: &manifest)

        try service.unmount(skillID: "round", from: "tools", in: &manifest)
        XCTAssertNil(LStatEntry.at(source))
        XCTAssertEqual(manifest.skills["round"]?.mountedTargets, [])
        XCTAssertEqual(try skillMarkdownData(vault.appendingPathComponent("round", isDirectory: true)), original)
        var stored = try service.loadManifest()
        XCTAssertEqual(stored.skills["round"]?.mountedTargets, [])

        try service.mount(skillID: "round", to: "tools", in: &manifest)
        guard case .directory = LStatEntry.at(source) else {
            return XCTFail("remount must create real directory")
        }
        XCTAssertFalse(LStatEntry.isSymbolicLink(source))
        XCTAssertEqual(manifest.skills["round"]?.mountedTargets, ["tools"])
        stored = try service.loadManifest()
        XCTAssertEqual(stored.skills["round"]?.mountedTargets, ["tools"])
        XCTAssertEqual(try skillMarkdownData(source), original)
    }

    func testImportDeleteSkillAndAutoPruneProfiles() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let external = try makeDirectory("external")
        let service = VaultService(vaultRootURL: vault)

        let alphaSource = try makeSkill(named: "alpha", under: external, markdown: skillText(name: "Alpha", body: "alpha"))
        let betaSource = try makeSkill(named: "beta", under: external, markdown: skillText(name: "Beta", body: "beta"))
        var manifest = baseManifest(tools: tools)

        let alpha = try service.importSkill(from: alphaSource, in: &manifest)
        let beta = try service.importSkill(from: betaSource, in: &manifest)
        XCTAssertEqual(alpha.id, "alpha")
        XCTAssertEqual(beta.id, "beta")
        XCTAssertTrue(FileManager.default.fileExists(atPath: alphaSource.appendingPathComponent("SKILL.md").path))

        let addAlpha = try service.updateProfileMemberships(
            skillID: "alpha",
            addToProfiles: ["共享组", "独占组"],
            in: &manifest
        )
        XCTAssertEqual(addAlpha.createdProfileNames, ["共享组", "独占组"])
        _ = try service.updateProfileMemberships(skillID: "beta", addToProfiles: ["共享组"], in: &manifest)

        try service.mount(skillID: "alpha", to: "tools", in: &manifest)
        let outcome = try service.deleteSkill(skillID: "alpha", in: &manifest)

        XCTAssertNil(manifest.skills["alpha"])
        XCTAssertEqual(outcome.unmountedTargetIDs, ["tools"])
        XCTAssertEqual(outcome.profilePrune.updatedProfileNames, ["共享组"])
        XCTAssertEqual(outcome.profilePrune.removedEmptyProfileNames, ["独占组"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.trashedVaultURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tools.appendingPathComponent("alpha").path))

        let reloaded = try service.loadManifest()
        XCTAssertEqual(reloaded.profiles.map(\.name), ["共享组"])
        XCTAssertEqual(reloaded.profiles.first?.skillIDs, ["beta"])
    }

    func testManualDiskDeletionScanPrunesEmptyProfiles() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let service = VaultService(vaultRootURL: vault)

        let onlyDir = try makeSkill(named: "only-one", under: vault, markdown: skillText(name: "Only", body: "only"))
        _ = try makeSkill(named: "keeper", under: vault, markdown: skillText(name: "Keeper", body: "keep"))

        var manifest = baseManifest(tools: tools)
        manifest = try service.scanAll(currentManifest: manifest).manifest
        _ = try service.updateProfileMemberships(skillID: "only-one", addToProfiles: ["单人组", "多人组"], in: &manifest)
        _ = try service.updateProfileMemberships(skillID: "keeper", addToProfiles: ["多人组"], in: &manifest)

        try FileManager.default.removeItem(at: onlyDir)
        let rescanned = try service.scanAll(currentManifest: manifest)

        XCTAssertNil(rescanned.manifest.skills["only-one"])
        XCTAssertEqual(rescanned.manifest.profiles.map(\.name), ["多人组"])
        XCTAssertEqual(rescanned.manifest.profiles.first?.skillIDs, ["keeper"])
    }

    func testBatchAdoptIdenticalWildDirectoriesReusesVaultWithoutDeletingSources() throws {
        let vault = try makeDirectory("vault")
        let dirA = try makeDirectory("dir-a")
        let dirB = try makeDirectory("dir-b")
        let markdown = skillText(name: "Twin", body: "identical-twin")
        let skillA = try makeSkill(named: "twin", under: dirA, markdown: markdown)
        let skillB = try makeSkill(named: "twin", under: dirB, markdown: markdown)
        let originalBytes = try skillMarkdownData(skillA)

        let service = VaultService(vaultRootURL: vault)
        var manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [
                MountTarget(id: "a", name: "A", path: dirA.path, type: .global),
                MountTarget(id: "b", name: "B", path: dirB.path, type: .global),
            ]
        )

        let scanned = try service.scanAll(currentManifest: manifest)
        manifest = scanned.manifest
        XCTAssertEqual(scanned.discoveries.count, 2)
        for discovery in scanned.discoveries {
            try service.adopt(discovery, in: &manifest)
        }

        let vaultSkill = vault.appendingPathComponent("twin", isDirectory: true)
        XCTAssertFalse(LStatEntry.isSymbolicLink(skillA))
        XCTAssertFalse(LStatEntry.isSymbolicLink(skillB))
        XCTAssertEqual(try skillMarkdownData(vaultSkill), originalBytes)
        XCTAssertEqual(try skillMarkdownData(skillA), originalBytes)
        XCTAssertEqual(try skillMarkdownData(skillB), originalBytes)
        XCTAssertEqual(manifest.skills["twin"]?.mountedTargets, ["a", "b"])
    }

    func testConvertLegacySymlinksToRealDirectories() throws {
        let vault = try makeDirectory("vault")
        let claude = try makeDirectory("claude")
        let cursor = try makeDirectory("cursor")
        let markdown = skillText(name: "Legacy", body: "convert-me")
        let vaultSkill = try makeSkill(named: "legacy", under: vault, markdown: markdown)
        let originalBytes = try skillMarkdownData(vaultSkill)

        let claudeLink = claude.appendingPathComponent("legacy", isDirectory: false)
        let cursorLink = cursor.appendingPathComponent("legacy", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: claudeLink, withDestinationURL: vaultSkill)
        try FileManager.default.createSymbolicLink(at: cursorLink, withDestinationURL: vaultSkill)

        let service = VaultService(vaultRootURL: vault)
        var manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [
                MountTarget(id: "claude", name: "Claude", path: claude.path, type: .global),
                MountTarget(id: "cursor", name: "Cursor", path: cursor.path, type: .global),
            ]
        )
        let initialScan = try service.scanAll(currentManifest: manifest)
        manifest = initialScan.manifest
        if case .conflict = manifest.skills["legacy"]?.mountHealthByTargetID["claude"] {
        } else {
            return XCTFail("expected conflict before conversion")
        }

        let result = service.convertLegacySymlinksToRealDirectories(in: &manifest)
        XCTAssertEqual(result.convertedCount, 2)
        XCTAssertTrue(result.failures.isEmpty)

        guard case .directory = LStatEntry.at(claudeLink), case .directory = LStatEntry.at(cursorLink) else {
            return XCTFail("converted entries must be real directories")
        }
        XCTAssertFalse(LStatEntry.isSymbolicLink(claudeLink))
        XCTAssertFalse(LStatEntry.isSymbolicLink(cursorLink))
        XCTAssertEqual(try skillMarkdownData(claudeLink), originalBytes)
        XCTAssertEqual(try skillMarkdownData(cursorLink), originalBytes)

        let afterScan = try service.scanAll(currentManifest: manifest)
        XCTAssertEqual(afterScan.manifest.skills["legacy"]?.mountedTargets, ["claude", "cursor"])
        XCTAssertEqual(afterScan.manifest.skills["legacy"]?.mountHealthByTargetID["claude"], .synced)
        XCTAssertEqual(afterScan.manifest.skills["legacy"]?.mountHealthByTargetID["cursor"], .synced)
        XCTAssertEqual(try TrashService(vaultRootURL: vault).listItems().count, 2)
    }

    private func baseManifest(tools: URL) -> VaultManifest {
        VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [
                MountTarget(id: "tools", name: "Tools", path: tools.path, type: .global),
            ]
        )
    }

    private func discovered(
        folderName: String,
        path: URL,
        targetID: String,
        conflict: ConflictKind = .none,
        resolution: ConflictResolution = .adopt
    ) -> DiscoveredSkill {
        DiscoveredSkill(
            id: UUID(),
            folderName: folderName,
            discoveredPath: path.path,
            sourceTargetID: targetID,
            nativeName: folderName,
            nativeDescription: "",
            directoryContentHash: "",
            estimatedTokens: 1,
            conflict: conflict,
            resolution: resolution,
            isSelected: resolution != .skip
        )
    }

    private func skillText(name: String, body: String) -> String {
        "---\nname: \(name)\ndescription: \(body)\n---\n\(body)\n"
    }

    private func makeDirectory(_ relativePath: String) throws -> URL {
        let url = sandbox.appendingPathComponent(relativePath, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeSkill(named name: String, under parent: URL, markdown: String) throws -> URL {
        let directory = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(markdown.utf8).write(to: directory.appendingPathComponent("SKILL.md"))
        return directory
    }

    private func skillMarkdownData(_ directory: URL) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent("SKILL.md"))
    }

    private func skillMarkdowns(under root: URL) throws -> [Data] {
        guard LStatEntry.isExistingDirectoryFollowing(root) else {
            return []
        }
        var found: [Data] = []
        let children = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [])
        for child in children {
            if child.lastPathComponent == "SKILL.md", case .regularFile = LStatEntry.at(child) {
                found.append(try Data(contentsOf: child))
            } else if case .directory = LStatEntry.at(child) {
                found.append(contentsOf: try skillMarkdowns(under: child))
            }
        }
        return found
    }
}
