// Created by a

import Darwin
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
            type: .project,
            mountMode: .copy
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
        XCTAssertEqual(custom.mountMode, .copy)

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

    func testScanClassifiesDiscoveriesCopyModeAndDanglingLink() throws {
        let vault = try makeDirectory("vault")
        let sameMarkdown = skillText(name: "Same", body: "same-body")
        let diffMarkdown = skillText(name: "Diff", body: "vault-body")
        let sameDir = try makeSkill(named: "same", under: vault, markdown: sameMarkdown)
        let diffDir = try makeSkill(named: "diff", under: vault, markdown: diffMarkdown)

        let live = try makeDirectory("live")
        try FileManager.default.createSymbolicLink(
            at: live.appendingPathComponent("diff", isDirectory: false),
            withDestinationURL: diffDir
        )
        let stale = try makeDirectory("stale")
        let brokenDestination = diffDir.deletingLastPathComponent().path + "/missing/../diff"
        try FileManager.default.createSymbolicLink(
            atPath: stale.appendingPathComponent("alias").path,
            withDestinationPath: brokenDestination
        )
        try FileManager.default.createSymbolicLink(
            atPath: stale.appendingPathComponent("nowhere").path,
            withDestinationPath: "/no/such/skill-manager-path"
        )

        let wild = try makeDirectory("wild")
        try FileManager.default.copyItem(at: sameDir, to: wild.appendingPathComponent("same", isDirectory: true))
        _ = try makeSkill(named: "diff", under: wild, markdown: skillText(name: "Diff", body: "wild-body"))
        _ = try makeSkill(named: "fresh", under: wild, markdown: skillText(name: "Fresh", body: "fresh-body"))

        let copies = try makeDirectory("copies")
        try FileManager.default.copyItem(at: sameDir, to: copies.appendingPathComponent("same", isDirectory: true))
        _ = try makeSkill(named: "other", under: copies, markdown: skillText(name: "Other", body: "other-body"))

        let manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [
                MountTarget(id: "live", name: "Live", path: live.path, type: .global, mountMode: .symlink),
                MountTarget(id: "stale", name: "Stale", path: stale.path, type: .global, mountMode: .symlink),
                MountTarget(id: "wild", name: "Wild", path: wild.path, type: .global, mountMode: .symlink),
                MountTarget(id: "copies", name: "Copies", path: copies.path, type: .project, mountMode: .copy),
            ]
        )
        let result = try ScannerService(vaultRootURL: vault).scan(manifest: manifest)

        let byName = Dictionary(uniqueKeysWithValues: result.discoveries.map { ($0.folderName + "@" + ($0.sourceTargetID ?? ""), $0) })
        let fresh = try XCTUnwrap(byName["fresh@wild"])
        XCTAssertEqual(fresh.conflict, .none)
        XCTAssertEqual(fresh.resolution, .adopt)
        XCTAssertTrue(fresh.isSelected)

        let identical = try XCTUnwrap(byName["same@wild"])
        guard case .identicalDuplicate(let identicalID) = identical.conflict else {
            return XCTFail("expected identical duplicate, got \(identical.conflict)")
        }
        XCTAssertEqual(identicalID, "same")
        XCTAssertEqual(identical.resolution, .mergeDeduplicate)
        XCTAssertTrue(identical.isSelected)

        let differed = try XCTUnwrap(byName["diff@wild"])
        guard case .contentDiffers(let differedID) = differed.conflict else {
            return XCTFail("expected content differs, got \(differed.conflict)")
        }
        XCTAssertEqual(differedID, "diff")
        XCTAssertEqual(differed.resolution, .skip)
        XCTAssertFalse(differed.isSelected)

        let other = try XCTUnwrap(byName["other@copies"])
        XCTAssertEqual(other.conflict, .none)
        XCTAssertNil(byName["same@copies"])

        let sameSkill = try XCTUnwrap(result.manifest.skills["same"])
        XCTAssertEqual(sameSkill.mountedTargets, ["copies"])
        XCTAssertEqual(sameSkill.mountHealthByTargetID["copies"], .copySynced)
        XCTAssertEqual(sameSkill.mountHealthByTargetID["wild"], .conflict(reason: "目标路径已存在同名实体目录"))

        let diffSkill = try XCTUnwrap(result.manifest.skills["diff"])
        XCTAssertEqual(diffSkill.mountedTargets, ["live", "stale"])
        XCTAssertEqual(diffSkill.mountHealthByTargetID["live"], .healthy)
        XCTAssertEqual(diffSkill.mountHealthByTargetID["stale"], .dangling)
        XCTAssertEqual(diffSkill.mountHealthByTargetID["wild"], .conflict(reason: "目标路径已存在同名实体目录"))

        let danglingPaths = Set(result.danglingSymlinks.map(\.lastPathComponent))
        XCTAssertEqual(danglingPaths, ["alias", "nowhere"])
        XCTAssertEqual(try skillMarkdownData(sameDir), Data(sameMarkdown.utf8))
        XCTAssertEqual(try skillMarkdownData(diffDir), Data(diffMarkdown.utf8))
    }

    func testManualSymlinkDeletionClearsMountedTargets() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let markdown = skillText(name: "Keeper", body: "keep")
        let mountedSource = try makeSkill(named: "keeper", under: tools, markdown: markdown)
        let original = try skillMarkdownData(mountedSource)
        let service = VaultService(vaultRootURL: vault)
        var manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [MountTarget(id: "tools", name: "Tools", path: tools.path, type: .global, mountMode: .symlink)],
            skills: [:]
        )
        try service.adopt(discovered(folderName: "keeper", path: mountedSource, targetID: "tools"), in: &manifest)

        let link = tools.appendingPathComponent("keeper", isDirectory: false)
        XCTAssertTrue(LStatEntry.isSymbolicLink(link))
        try FileManager.default.removeItem(at: link)
        let scanned = try service.scanAll(currentManifest: manifest)
        let skill = try XCTUnwrap(scanned.manifest.skills["keeper"])
        XCTAssertEqual(skill.mountedTargets, [])
        XCTAssertEqual(skill.mountHealthByTargetID["tools"], .unmounted)
        let stored = try service.loadManifest()
        XCTAssertEqual(stored.skills["keeper"]?.mountedTargets, [])
        XCTAssertEqual(try skillMarkdownData(vault.appendingPathComponent("keeper", isDirectory: true)), original)
    }

    func testAdoptSameVolumePreservesSkillMarkdown() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let markdown = skillText(name: "Notes", body: "do not touch")
        let source = try makeSkill(named: "notes", under: tools, markdown: markdown)
        try Data("side".utf8).write(to: source.appendingPathComponent("guide.txt"))
        let originalMarkdown = try skillMarkdownData(source)
        let originalGuide = try Data(contentsOf: source.appendingPathComponent("guide.txt"))
        let sourceInode = try inode(source.appendingPathComponent("SKILL.md"))

        let service = VaultService(vaultRootURL: vault)
        var manifest = baseManifest(tools: tools)
        let discovery = discovered(folderName: "notes", path: source, targetID: "tools")
        try service.adopt(discovery, in: &manifest)

        let vaultSkill = vault.appendingPathComponent("notes", isDirectory: true)
        guard case .directory = LStatEntry.at(vaultSkill) else {
            return XCTFail("vault skill should be a real directory")
        }
        XCTAssertTrue(LStatEntry.isSymbolicLink(source))
        XCTAssertEqual(try inode(vaultSkill.appendingPathComponent("SKILL.md")), sourceInode)
        XCTAssertEqual(try skillMarkdownData(vaultSkill), originalMarkdown)
        XCTAssertEqual(try Data(contentsOf: vaultSkill.appendingPathComponent("guide.txt")), originalGuide)
        XCTAssertEqual(try skillMarkdownData(source), originalMarkdown)
        XCTAssertEqual(realPath(source), realPath(vaultSkill))
        XCTAssertEqual(manifest.skills["notes"]?.mountedTargets, ["tools"])

        let stored = try service.loadManifest()
        XCTAssertEqual(stored.skills["notes"]?.mountedTargets, ["tools"])
        XCTAssertEqual(stored.skills["notes"]?.nativeName, "Notes")
        XCTAssertNil(stored.skills["notes"]?.rawSkillMarkdown)
        let raw = try String(contentsOf: service.manifestURL, encoding: .utf8)
        XCTAssertFalse(raw.contains("rawSkillMarkdown"))
        XCTAssertFalse(raw.contains("currentSkillMarkdownHash"))
        XCTAssertTrue(raw.contains("mounted_targets"))
    }

    func testAdoptForceCrossVolumeCopyVerifiesHashThenRelinks() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let markdown = skillText(name: "Copied", body: "cross-volume")
        let source = try makeSkill(named: "copied", under: tools, markdown: markdown)
        let original = try skillMarkdownData(source)
        let sourceInode = try inode(source.appendingPathComponent("SKILL.md"))
        let service = VaultService(vaultRootURL: vault)
        var manifest = baseManifest(tools: tools)
        try service.adopt(
            discovered(folderName: "copied", path: source, targetID: "tools"),
            in: &manifest,
            forceCrossVolumeCopy: true
        )

        let vaultSkill = vault.appendingPathComponent("copied", isDirectory: true)
        guard case .directory = LStatEntry.at(vaultSkill) else {
            return XCTFail("copied skill missing from vault")
        }
        XCTAssertTrue(LStatEntry.isSymbolicLink(source))
        XCTAssertNotEqual(try inode(vaultSkill.appendingPathComponent("SKILL.md")), sourceInode)
        XCTAssertEqual(try skillMarkdownData(vaultSkill), original)
        XCTAssertEqual(try skillMarkdownData(source), original)
        XCTAssertEqual(realPath(source), realPath(vaultSkill))
        XCTAssertEqual(manifest.skills["copied"]?.mountedTargets, ["tools"])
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
            guard case SkillServiceError.targetOccupiedByNonSymlink = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        guard case .directory = LStatEntry.at(source) else {
            return XCTFail("failed adopt should keep the source")
        }
        XCTAssertEqual(try skillMarkdownData(source), original)
        XCTAssertEqual(try skillMarkdownData(vault.appendingPathComponent("wild", isDirectory: true)), Data(skillText(name: "Wild", body: "already").utf8))
    }

    func testRenameCoexistRejectsUnsafeFolderName() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let source = try makeSkill(named: "safe", under: tools, markdown: skillText(name: "Safe", body: "body"))
        var manifest = baseManifest(tools: tools)
        var discovery = discovered(folderName: "safe", path: source, targetID: "tools")
        discovery.resolution = .renameCoexist(newName: "../escape")
        XCTAssertThrowsError(try VaultService(vaultRootURL: vault).adopt(discovery, in: &manifest)) { error in
            guard case SkillServiceError.invalidFolderName = error else {
                return XCTFail("unexpected \(error)")
            }
        }
        guard case .directory = LStatEntry.at(source) else {
            return XCTFail("source should stay in place")
        }
    }

    func testMergeDeduplicateMovesOriginalToTrash() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let markdown = skillText(name: "Dup", body: "identical")
        let vaultSkill = try makeSkill(named: "dup", under: vault, markdown: markdown)
        let original = try skillMarkdownData(vaultSkill)
        let wildParent = tools.appendingPathComponent("dup", isDirectory: true)
        try FileManager.default.copyItem(at: vaultSkill, to: wildParent)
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
            path: wildParent,
            targetID: "tools",
            conflict: .identicalDuplicate(existingSkillID: "dup"),
            resolution: .mergeDeduplicate
        )
        try service.adopt(discovery, in: &manifest)

        XCTAssertTrue(LStatEntry.isSymbolicLink(wildParent))
        XCTAssertEqual(realPath(wildParent), realPath(vaultSkill))
        XCTAssertEqual(try skillMarkdownData(vaultSkill), original)
        let trashed = try skillMarkdowns(under: vault.appendingPathComponent(".trash", isDirectory: true))
        XCTAssertTrue(trashed.contains(original))
        XCTAssertEqual(manifest.skills["dup"]?.mountedTargets, ["tools"])
        guard case .directory = LStatEntry.at(vaultSkill) else {
            return XCTFail("vault original should remain")
        }
    }

    func testOverwriteVaultKeepsSidecarMetadataAndMarksSummaryStale() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let oldMarkdown = skillText(name: "Form", body: "version-one")
        let newMarkdown = skillText(name: "Form", body: "version-two")
        let vaultSkill = try makeSkill(named: "pdf", under: vault, markdown: oldMarkdown)
        let oldBytes = try skillMarkdownData(vaultSkill)
        let oldHash = try SkillHashing.skillMarkdownHash(in: vaultSkill)
        let wild = try makeSkill(named: "pdf", under: tools, markdown: newMarkdown)
        let newBytes = try skillMarkdownData(wild)

        var manifest = baseManifest(tools: tools)
        manifest.skills["pdf"] = SkillItem(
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
        )
        let discovery = discovered(
            folderName: "pdf",
            path: wild,
            targetID: "tools",
            conflict: .contentDiffers(existingSkillID: "pdf"),
            resolution: .overwriteVault
        )
        let service = VaultService(vaultRootURL: vault)
        try service.adopt(discovery, in: &manifest)

        let skill = try XCTUnwrap(manifest.skills["pdf"])
        XCTAssertEqual(skill.userSummary, "手写简介")
        XCTAssertEqual(skill.aiSummary, "AI 简介")
        XCTAssertEqual(skill.userNotes, "备注")
        XCTAssertEqual(skill.tags, ["办公"])
        XCTAssertEqual(skill.sourceURL, "https://example.com/skill")
        XCTAssertEqual(skill.summaryBasedOnHash, oldHash)
        XCTAssertNotEqual(skill.currentSkillMarkdownHash, oldHash)
        XCTAssertTrue(skill.isSummaryStale)
        XCTAssertEqual(try skillMarkdownData(vaultSkill), newBytes)
        XCTAssertTrue(LStatEntry.isSymbolicLink(wild))
        let trashed = try skillMarkdowns(under: vault.appendingPathComponent(".trash", isDirectory: true))
        XCTAssertTrue(trashed.contains(oldBytes))
        XCTAssertFalse(trashed.contains(newBytes))

        let scanned = try service.scanAll(currentManifest: manifest)
        XCTAssertTrue(scanned.manifest.skills["pdf"]?.isSummaryStale == true)
        XCTAssertEqual(scanned.manifest.skills["pdf"]?.mountedTargets, ["tools"])
        XCTAssertEqual(scanned.manifest.skills["pdf"]?.mountHealthByTargetID["tools"], .healthy)
    }

    func testRenameCoexistThenDuplicateNativeNameIsRejected() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let originalMarkdown = skillText(name: "PDF Helper", body: "original")
        let renamedMarkdown = skillText(name: "PDF Helper", body: "renamed")
        let vaultSkill = try makeSkill(named: "pdf", under: vault, markdown: originalMarkdown)
        let wild = try makeSkill(named: "pdf", under: tools, markdown: renamedMarkdown)
        let originalBytes = try skillMarkdownData(vaultSkill)
        let renamedBytes = try skillMarkdownData(wild)

        var manifest = baseManifest(tools: tools)
        manifest.skills["pdf"] = SkillItem(
            id: "pdf",
            folderName: "pdf",
            nativeName: "PDF Helper",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let discovery = discovered(
            folderName: "pdf",
            path: wild,
            targetID: "tools",
            conflict: .contentDiffers(existingSkillID: "pdf"),
            resolution: .renameCoexist(newName: "pdf-v2")
        )
        let service = VaultService(vaultRootURL: vault)
        try service.adopt(discovery, in: &manifest)

        let v2 = vault.appendingPathComponent("pdf-v2", isDirectory: true)
        XCTAssertEqual(try skillMarkdownData(vaultSkill), originalBytes)
        XCTAssertEqual(try skillMarkdownData(v2), renamedBytes)
        XCTAssertTrue(LStatEntry.isSymbolicLink(wild))
        XCTAssertEqual(realPath(wild), realPath(v2))
        XCTAssertEqual(manifest.skills["pdf-v2"]?.nativeName, "PDF Helper")
        XCTAssertEqual(manifest.skills["pdf-v2"]?.mountedTargets, ["tools"])
        XCTAssertEqual(manifest.skills["pdf"]?.mountedTargets ?? [], [])

        XCTAssertThrowsError(try service.mount(skillID: "pdf", to: "tools", in: &manifest)) { error in
            guard case SkillServiceError.duplicateNativeNameOnTarget(let nativeName, let existingFolder, let targetName) = error else {
                return XCTFail("unexpected \(error)")
            }
            XCTAssertEqual(nativeName, "PDF Helper")
            XCTAssertEqual(existingFolder, "pdf-v2")
            XCTAssertEqual(targetName, "Tools")
        }
        XCTAssertTrue(LStatEntry.isSymbolicLink(wild))
        XCTAssertEqual(try skillMarkdownData(v2), renamedBytes)
        XCTAssertEqual(manifest.skills["pdf"]?.mountedTargets ?? [], [])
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
        XCTAssertFalse(symlinkManagerExists(source))
        XCTAssertEqual(manifest.skills["round"]?.mountedTargets, [])
        XCTAssertEqual(try skillMarkdownData(vault.appendingPathComponent("round", isDirectory: true)), original)
        var stored = try service.loadManifest()
        XCTAssertEqual(stored.skills["round"]?.mountedTargets, [])

        try service.mount(skillID: "round", to: "tools", in: &manifest)
        XCTAssertTrue(LStatEntry.isSymbolicLink(source))
        XCTAssertEqual(realPath(source), realPath(vault.appendingPathComponent("round", isDirectory: true)))
        XCTAssertEqual(manifest.skills["round"]?.mountedTargets, ["tools"])
        stored = try service.loadManifest()
        XCTAssertEqual(stored.skills["round"]?.mountedTargets, ["tools"])
        XCTAssertEqual(try skillMarkdownData(source), original)
    }

    func testHealDanglingSymlinkLeavesRealDirectories() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        let markdown = skillText(name: "Kept", body: "kept")
        let kept = try makeSkill(named: "kept", under: tools, markdown: markdown)
        let original = try skillMarkdownData(kept)
        let broken = tools.appendingPathComponent("broken", isDirectory: false)
        try FileManager.default.createSymbolicLink(
            atPath: broken.path,
            withDestinationPath: vault.path + "/missing-skill"
        )
        let manifest = baseManifest(tools: tools)
        let service = VaultService(vaultRootURL: vault)
        let removed = try service.healDanglingSymlinks(in: manifest)
        XCTAssertEqual(removed.map(\.lastPathComponent), ["broken"])
        XCTAssertNil(LStatEntry.at(broken))
        guard case .directory = LStatEntry.at(kept) else {
            return XCTFail("real skill directory was removed")
        }
        XCTAssertEqual(try skillMarkdownData(kept), original)
    }

    func testScanAndAdoptExternalSymlinksAcrossTargetsPreservesExternalOriginal() throws {
        let vault = try makeDirectory("vault")
        let externalVault = try makeDirectory("external-vault")
        let markdown = skillText(name: "Shared", body: "external-original")
        let externalSkill = try makeSkill(named: "shared", under: externalVault, markdown: markdown)
        let originalBytes = try skillMarkdownData(externalSkill)

        let claude = try makeDirectory("claude-skills")
        let codex = try makeDirectory("codex-skills")
        let claudeLink = claude.appendingPathComponent("shared", isDirectory: false)
        let codexLink = codex.appendingPathComponent("shared", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: claudeLink, withDestinationURL: externalSkill)
        try FileManager.default.createSymbolicLink(at: codexLink, withDestinationURL: externalSkill)

        let service = VaultService(vaultRootURL: vault)
        var manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [
                MountTarget(id: "claude", name: "Claude", path: claude.path, type: .global, mountMode: .symlink),
                MountTarget(id: "codex", name: "Codex", path: codex.path, type: .global, mountMode: .symlink),
            ]
        )

        let scanned = try service.scanAll(currentManifest: manifest)
        manifest = scanned.manifest
        XCTAssertEqual(scanned.discoveries.count, 2)
        XCTAssertTrue(scanned.discoveries.allSatisfy { $0.isExternalSymlink && $0.resolution == .adopt })

        for discovery in scanned.discoveries {
            try service.adopt(discovery, in: &manifest)
        }

        let vaultSkill = vault.appendingPathComponent("shared", isDirectory: true)
        guard case .directory = LStatEntry.at(vaultSkill) else {
            return XCTFail("external skill should be copied into vault")
        }
        // 原外部真身必须完好无损，绝不能被移动或删除。
        guard case .directory = LStatEntry.at(externalSkill) else {
            return XCTFail("external original must remain untouched")
        }
        XCTAssertEqual(try skillMarkdownData(externalSkill), originalBytes)
        XCTAssertEqual(try skillMarkdownData(vaultSkill), originalBytes)
        XCTAssertTrue(LStatEntry.isSymbolicLink(claudeLink))
        XCTAssertTrue(LStatEntry.isSymbolicLink(codexLink))
        XCTAssertEqual(realPath(claudeLink), realPath(vaultSkill))
        XCTAssertEqual(realPath(codexLink), realPath(vaultSkill))
        XCTAssertEqual(manifest.skills["shared"]?.mountedTargets, ["claude", "codex"])
    }

    func testBatchAdoptIdenticalWildDirectoriesDeduplicatesViaTrash() throws {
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
                MountTarget(id: "a", name: "A", path: dirA.path, type: .global, mountMode: .symlink),
                MountTarget(id: "b", name: "B", path: dirB.path, type: .global, mountMode: .symlink),
            ]
        )

        let scanned = try service.scanAll(currentManifest: manifest)
        manifest = scanned.manifest
        XCTAssertEqual(scanned.discoveries.count, 2)
        for discovery in scanned.discoveries {
            try service.adopt(discovery, in: &manifest)
        }

        let vaultSkill = vault.appendingPathComponent("twin", isDirectory: true)
        XCTAssertTrue(LStatEntry.isSymbolicLink(skillA))
        XCTAssertTrue(LStatEntry.isSymbolicLink(skillB))
        XCTAssertEqual(realPath(skillA), realPath(vaultSkill))
        XCTAssertEqual(realPath(skillB), realPath(vaultSkill))
        XCTAssertEqual(manifest.skills["twin"]?.mountedTargets, ["a", "b"])
        let trashed = try skillMarkdowns(under: vault.appendingPathComponent(".trash", isDirectory: true))
        XCTAssertTrue(trashed.contains(originalBytes))
    }

    // MARK: - 夹具

    private func baseManifest(tools: URL) -> VaultManifest {
        VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [
                MountTarget(id: "tools", name: "Tools", path: tools.path, type: .global, mountMode: .symlink),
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

    private func inode(_ url: URL) throws -> ino_t {
        var info = Darwin.stat()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return fstatat(AT_FDCWD, path, pointer, 0)
            }
        }
        if result != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ENOENT)
        }
        return info.st_ino
    }

    private func realPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private func symlinkManagerExists(_ url: URL) -> Bool {
        LStatEntry.at(url) != nil
    }
}
