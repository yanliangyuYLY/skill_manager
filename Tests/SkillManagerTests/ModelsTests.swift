// Created by a

import XCTest
@testable import SkillManager

/// ARCHITECTURE.md 第 6.3 节的数据层契约测试。
final class ModelsTests: XCTestCase {
    func testSampleManifestJSONRoundTrip() throws {
        let first = try decode(MockData.sampleManifestJSON)
        XCTAssertEqual(first.version, VaultManifest.currentVersion)
        XCTAssertEqual(first.skills.count, 2)

        let encoded = try VaultManifestCodec.encode(first)
        let second = try VaultManifestCodec.decode(from: encoded)
        XCTAssertEqual(first, second)

        let pdf = try XCTUnwrap(second.skills["pdf-form-filler"])
        XCTAssertEqual(pdf.userSummary, "自动识别并填充 PDF 表单字段，适合处理报销单和申请表")
        XCTAssertEqual(pdf.estimatedTokens, 1450)
        XCTAssertEqual(pdf.mountedTargets, ["claude-global", "project-3f9a1c2b7d4e"])
        XCTAssertEqual(pdf.summarySource, .manual)
    }

    func testMissingKeysUseDefaultsAndLegacyKeysAreIgnored() throws {
        let manifest = try decode(MockData.sampleManifestJSON)
        let legacy = try XCTUnwrap(manifest.skills["legacy-minimal"])
        XCTAssertNil(legacy.aiSummary)
        XCTAssertEqual(legacy.tags, [])
        XCTAssertEqual(legacy.mountedTargets, [])
        XCTAssertEqual(legacy.estimatedTokens, 0)
        XCTAssertEqual(legacy.nativeDescription, "")
        XCTAssertNil(legacy.userSummary)
        XCTAssertNil(legacy.summaryBasedOnHash)
        XCTAssertNil(legacy.userNotes)
        XCTAssertNil(legacy.sourceURL)
        // JSON 里写了 summary_source = manual，推导结果仍是原生。
        XCTAssertEqual(legacy.summarySource, .native)
        XCTAssertEqual(legacy.assetStatus, .stored)
        XCTAssertNil(legacy.currentSkillMarkdownHash)
        XCTAssertNil(legacy.rawSkillMarkdown)
        XCTAssertTrue(legacy.fileTree.isEmpty)
        XCTAssertTrue(legacy.mountHealthByTargetID.isEmpty)

        let pdf = try XCTUnwrap(manifest.skills["pdf-form-filler"])
        XCTAssertEqual(pdf.summarySource, .manual)
        XCTAssertNil(pdf.aiSummary)

        let rootOnly = """
        {"version":"1.0","scan_roots":[{"id":"root-abcdef012345","path":"~/Code"}]}
        """
        let decodedRoot = try decode(rootOnly)
        XCTAssertEqual(decodedRoot.scanRoots.count, 1)
        XCTAssertEqual(decodedRoot.scanRoots[0].maxDepth, 3)
        XCTAssertEqual(decodedRoot.scanRoots[0].ignoredNames, ScanRoot.defaultIgnoredNames)
        XCTAssertEqual(decodedRoot.scanRoots[0].skillDirPatterns, ScanRoot.defaultSkillDirPatterns)
        XCTAssertEqual(decodedRoot.scanTargets, [])
        XCTAssertTrue(decodedRoot.skills.isEmpty)
        XCTAssertEqual(decodedRoot.profiles, [])

        let empty = try decode(#"{"version":"1.0"}"#)
        XCTAssertEqual(empty.scanTargets, [])
        XCTAssertEqual(empty.scanRoots, [])
        XCTAssertTrue(empty.skills.isEmpty)
        XCTAssertEqual(empty.profiles, [])
    }

    func testEncodingOmitsLegacyKeysAndRuntimeFields() throws {
        let fromJSON = try VaultManifestCodec.encode(try decode(MockData.sampleManifestJSON))
        let fromSample = try VaultManifestCodec.encode(MockData.sampleManifest)
        for data in [fromJSON, fromSample] {
            let text = String(decoding: data, as: UTF8.self)
            XCTAssertFalse(text.contains("summary_source"))
            XCTAssertFalse(text.contains("vault_root"))
            XCTAssertFalse(text.contains("currentSkillMarkdownHash"))
            XCTAssertFalse(text.contains("current_skill_markdown_hash"))
            XCTAssertFalse(text.contains("rawSkillMarkdown"))
            XCTAssertFalse(text.contains("raw_skill_markdown"))
            XCTAssertFalse(text.contains("fileTree"))
            XCTAssertFalse(text.contains("file_tree"))
            XCTAssertFalse(text.contains("mountHealthByTargetID"))
            XCTAssertFalse(text.contains("mount_health"))
            XCTAssertFalse(text.contains("summarySource"))
            XCTAssertFalse(text.contains("effectiveSummary"))
            XCTAssertFalse(text.contains("assetStatus"))
            XCTAssertTrue(text.contains("\"mount_mode\""))
            XCTAssertFalse(text.contains("mountMode"))
            XCTAssertTrue(text.contains("https://github.com/example/pdf-skill"))
        }

        let text = String(decoding: fromSample, as: UTF8.self)
        XCTAssertFalse(text.contains("RAW_SKILL_MARKDOWN_SENTINEL"))
        XCTAssertFalse(text.contains("sentinel-fill.py"))
        XCTAssertFalse(text.contains("目标路径已存在同名实体目录"))
        XCTAssertFalse(text.contains("dangling"))

        let decoded = try VaultManifestCodec.decode(from: fromSample)
        let pdf = try XCTUnwrap(decoded.skills["pdf-form-filler"])
        XCTAssertNil(pdf.rawSkillMarkdown)
        XCTAssertNil(pdf.currentSkillMarkdownHash)
        XCTAssertTrue(pdf.fileTree.isEmpty)
        XCTAssertTrue(pdf.mountHealthByTargetID.isEmpty)
        XCTAssertEqual(pdf.userSummary, "自动识别并填充 PDF 表单字段，适合处理报销单和申请表")
    }

    func testSkillKeyMismatchThrows() {
        let json = """
        {
          "version": "1.0",
          "skills": {
            "wrong-key": {
              "id": "actual-id",
              "folder_name": "actual-id",
              "native_name": "actual",
              "updated_at": "2026-12-09T10:00:00Z"
            }
          }
        }
        """
        XCTAssertThrowsError(try decode(json)) { error in
            XCTAssertEqual(
                error as? VaultManifestError,
                .skillKeyMismatch(key: "wrong-key", id: "actual-id")
            )
        }
    }

    func testSummaryFallbackIncludingBlankStrings() {
        let manual = makeSkill(
            nativeDescription: "  原生描述  ",
            userSummary: "  手写简介  ",
            aiSummary: "  AI 简介  "
        )
        XCTAssertEqual(manual.summarySource, .manual)
        XCTAssertEqual(manual.effectiveSummary, "手写简介")
        XCTAssertFalse(manual.isUsingNativeFallback)

        let ai = makeSkill(
            nativeDescription: "原生描述",
            userSummary: " \n\t ",
            aiSummary: "  AI 简介  "
        )
        XCTAssertEqual(ai.summarySource, .ai)
        XCTAssertEqual(ai.effectiveSummary, "AI 简介")
        XCTAssertFalse(ai.isUsingNativeFallback)

        let native = makeSkill(
            nativeDescription: "  原生描述 \n",
            userSummary: "   ",
            aiSummary: "\n"
        )
        XCTAssertEqual(native.summarySource, .native)
        XCTAssertEqual(native.effectiveSummary, "原生描述")
        XCTAssertTrue(native.isUsingNativeFallback)

        let empty = makeSkill(
            nativeDescription: " \n ",
            userSummary: "",
            aiSummary: "  "
        )
        XCTAssertEqual(empty.summarySource, .native)
        XCTAssertEqual(empty.effectiveSummary, "")
        XCTAssertFalse(empty.isUsingNativeFallback)

        let nilSummaries = makeSkill(nativeDescription: "")
        XCTAssertEqual(nilSummaries.summarySource, .native)
        XCTAssertEqual(nilSummaries.effectiveSummary, "")
        XCTAssertFalse(nilSummaries.isUsingNativeFallback)
    }

    func testIsSummaryStaleFourCases() {
        let hashA = "ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb"
        let hashB = "3e23e8160039594a33894f6564e1b1348bbd7a0088d42c4acb73eeaed59c009d"

        let matched = makeSkill(
            userSummary: "手写",
            summaryBasedOnHash: hashA,
            currentSkillMarkdownHash: hashA
        )
        XCTAssertFalse(matched.isSummaryStale)

        let different = makeSkill(
            userSummary: "手写",
            summaryBasedOnHash: hashA,
            currentSkillMarkdownHash: hashB
        )
        XCTAssertTrue(different.isSummaryStale)

        let missingCurrent = makeSkill(
            userSummary: "手写",
            summaryBasedOnHash: hashA,
            currentSkillMarkdownHash: nil
        )
        XCTAssertFalse(missingCurrent.isSummaryStale)

        let missingBased = makeSkill(
            userSummary: "手写",
            summaryBasedOnHash: nil,
            currentSkillMarkdownHash: hashB
        )
        XCTAssertFalse(missingBased.isSummaryStale)

        let blankHash = makeSkill(
            userSummary: "手写",
            summaryBasedOnHash: "   ",
            currentSkillMarkdownHash: hashB
        )
        XCTAssertFalse(blankHash.isSummaryStale)

        let native = makeSkill(
            nativeDescription: "原生描述",
            summaryBasedOnHash: hashA,
            currentSkillMarkdownHash: hashB
        )
        XCTAssertEqual(native.summarySource, .native)
        XCTAssertTrue(native.isUsingNativeFallback)
        XCTAssertFalse(native.isSummaryStale)
    }

    func testMatchesQueryAcrossSevenFields() {
        let skill = makeSkill(
            folderName: "folder-token",
            nativeName: "native-name-token",
            nativeDescription: "native-desc-token",
            userSummary: "user-summary-token",
            aiSummary: "ai-summary-token",
            userNotes: "user-notes-token",
            tags: ["tag-token"]
        )

        XCTAssertTrue(skill.matches(query: ""))
        XCTAssertTrue(skill.matches(query: " \n\t "))
        XCTAssertTrue(skill.matches(query: "FOLDER-TOKEN"))
        XCTAssertTrue(skill.matches(query: "native-name-token"))
        XCTAssertTrue(skill.matches(query: "native-desc-token"))
        XCTAssertTrue(skill.matches(query: "user-summary-token"))
        XCTAssertTrue(skill.matches(query: "ai-summary-token"))
        XCTAssertTrue(skill.matches(query: "user-notes-token"))
        XCTAssertTrue(skill.matches(query: "TAG-TOKEN"))
        XCTAssertFalse(skill.matches(query: "missing-token"))

        let blanks = makeSkill()
        XCTAssertTrue(blanks.matches(query: "   "))
        XCTAssertFalse(blanks.matches(query: "folder-token"))
    }

    func testFormattedTokenEstimate() {
        XCTAssertEqual(makeSkill(estimatedTokens: 999).formattedTokenEstimate, "~999 tokens")
        XCTAssertEqual(makeSkill(estimatedTokens: 1450).formattedTokenEstimate, "~1.5k tokens")
        XCTAssertEqual(makeSkill(estimatedTokens: 1000).formattedTokenEstimate, "~1.0k tokens")
        XCTAssertEqual(makeSkill(estimatedTokens: 2000).formattedTokenEstimate, "~2.0k tokens")
    }

    func testAssetStatusAndMountHealthIssues() {
        XCTAssertEqual(makeSkill(mountedTargets: ["claude-global"]).assetStatus, .active)
        XCTAssertEqual(makeSkill(mountedTargets: []).assetStatus, .stored)
        XCTAssertTrue(MockData.sampleDiscoveries.allSatisfy { $0.assetStatus == .unmanaged })

        XCTAssertFalse(MountHealth.healthy.isIssue)
        XCTAssertFalse(MountHealth.copySynced.isIssue)
        XCTAssertFalse(MountHealth.unmounted.isIssue)
        XCTAssertTrue(MountHealth.dangling.isIssue)
        XCTAssertTrue(MountHealth.conflict(reason: "目标路径已存在同名实体目录").isIssue)

        let skills = Dictionary(uniqueKeysWithValues: MockData.sampleSkills.map { ($0.id, $0) })
        XCTAssertEqual(skills["pdf-form-filler"]?.assetStatus, .active)
        XCTAssertEqual(skills["pdf-form-filler"]?.mountHealthByTargetID["claude-global"], .healthy)
        XCTAssertEqual(skills["git-release-notes"]?.assetStatus, .stored)
        XCTAssertEqual(skills["git-release-notes"]?.summarySource, .native)
        XCTAssertEqual(skills["git-release-notes"]?.isUsingNativeFallback, true)
        XCTAssertEqual(skills["figma-token-sync"]?.assetStatus, .active)
        XCTAssertEqual(skills["figma-token-sync"]?.mountHealthByTargetID["claude-global"], .dangling)
        XCTAssertEqual(
            skills["figma-token-sync"]?.mountHealthByTargetID["cursor-global"],
            .conflict(reason: "目标路径已存在同名实体目录")
        )
        XCTAssertEqual(skills["figma-token-sync"]?.mountHealthByTargetID["claude-global"]?.isIssue, true)
        XCTAssertEqual(skills["figma-token-sync"]?.mountHealthByTargetID["cursor-global"]?.isIssue, true)
        XCTAssertEqual(skills["api-doc-generator"]?.summarySource, .ai)
        XCTAssertEqual(skills["api-doc-generator"]?.effectiveSummary, "根据源码注释生成 API 文档草稿")
        XCTAssertEqual(skills["swiftui-hig-auditor"]?.isSummaryStale, true)
        XCTAssertEqual(skills["pdf-form-filler"]?.isSummaryStale, false)
        XCTAssertEqual(skills["pdf-form-filler"]?.fileTree.first?.id, "pdf-form-filler")
        XCTAssertEqual(skills["pdf-form-filler"]?.fileTree.first?.children?.count, 2)
    }

    func testMockDataFixturesAndDefaultPresets() throws {
        let presets = VaultManifest.defaultPresetTargets()
        XCTAssertEqual(presets.map(\.id), ["claude-global", "gemini-global", "cursor-global", "codex-global"])
        XCTAssertEqual(presets.map(\.path), [
            "~/.claude/skills",
            "~/.gemini/skills",
            "~/.cursor/skills",
            "~/.codex/skills",
        ])
        XCTAssertEqual(presets.map(\.name), [
            "Claude Code (Global)",
            "Gemini CLI (Global)",
            "Cursor (Global)",
            "Codex (Global)",
        ])
        XCTAssertTrue(presets.allSatisfy { $0.type == .global && $0.mountMode == .symlink })

        let empty = VaultManifest.defaultEmpty()
        XCTAssertEqual(empty.version, "1.0")
        XCTAssertEqual(empty.scanTargets, presets)
        XCTAssertEqual(empty.scanRoots, [])
        XCTAssertTrue(empty.skills.isEmpty)
        XCTAssertEqual(empty.profiles, [])

        XCTAssertEqual(Array(MockData.sampleTargets.prefix(4)), presets)
        XCTAssertEqual(MockData.sampleTargets.count, 6)
        XCTAssertEqual(MockData.sampleTargets[4].path, "~/Projects/web-app/.claude/skills")
        XCTAssertEqual(MockData.sampleTargets[5].path, "~/Projects/ios-client/.agent/skills")
        XCTAssertEqual(MockData.sampleTargets[4].type, .project)
        XCTAssertEqual(MockData.sampleTargets[5].type, .project)

        XCTAssertEqual(MockData.sampleScanRoots.count, 1)
        XCTAssertEqual(MockData.sampleScanRoots[0].id, "root-8b21e0c4a9f3")
        XCTAssertEqual(MockData.sampleScanRoots[0].path, "~/Projects")
        XCTAssertEqual(MockData.sampleScanRoots[0].maxDepth, 3)

        XCTAssertEqual(MockData.sampleSkills.map(\.id), [
            "pdf-form-filler",
            "swiftui-hig-auditor",
            "git-release-notes",
            "figma-token-sync",
            "api-doc-generator",
        ])
        XCTAssertEqual(MockData.sampleProfiles.count, 2)
        XCTAssertEqual(MockData.sampleManifest.version, VaultManifest.currentVersion)
        XCTAssertEqual(MockData.sampleManifest.scanTargets, MockData.sampleTargets)
        XCTAssertEqual(MockData.sampleManifest.scanRoots, MockData.sampleScanRoots)
        XCTAssertEqual(MockData.sampleManifest.profiles, MockData.sampleProfiles)
        XCTAssertEqual(Set(MockData.sampleManifest.skills.keys), Set(MockData.sampleSkills.map(\.id)))

        let discoveries = Dictionary(uniqueKeysWithValues: MockData.sampleDiscoveries.map { ($0.folderName, $0) })
        let sql = try XCTUnwrap(discoveries["sql-query-optimizer"])
        XCTAssertEqual(sql.discoveredPath, "~/.cursor/skills/sql-query-optimizer")
        XCTAssertEqual(sql.conflict, ConflictKind.none)
        let pdfDiscovery = try XCTUnwrap(discoveries["pdf-form-filler"])
        XCTAssertEqual(pdfDiscovery.conflict, .identicalDuplicate(existingSkillID: "pdf-form-filler"))
        let gitDiscovery = try XCTUnwrap(discoveries["git-release-notes"])
        XCTAssertEqual(gitDiscovery.conflict, .contentDiffers(existingSkillID: "git-release-notes"))
        XCTAssertEqual(
            MockData.sampleDiscoveries.map(\.id.uuidString).sorted(),
            [
                "11111111-1111-4111-8111-111111111111",
                "22222222-2222-4222-8222-222222222222",
                "33333333-3333-4333-8333-333333333333",
            ]
        )

        var hashes: [String] = []
        for skill in MockData.sampleSkills {
            if let hash = skill.summaryBasedOnHash {
                hashes.append(hash)
            }
            if let hash = skill.currentSkillMarkdownHash {
                hashes.append(hash)
            }
        }
        hashes.append(contentsOf: MockData.sampleDiscoveries.map(\.directoryContentHash))
        XCTAssertFalse(hashes.isEmpty)
        for hash in hashes {
            XCTAssertNotNil(hash.range(of: "^[0-9a-f]{64}$", options: .regularExpression))
        }
    }

    private func decode(_ json: String) throws -> VaultManifest {
        try VaultManifestCodec.decode(from: Data(json.utf8))
    }

    private func makeSkill(
        folderName: String = "skill",
        nativeName: String = "skill",
        nativeDescription: String = "",
        userSummary: String? = nil,
        aiSummary: String? = nil,
        summaryBasedOnHash: String? = nil,
        userNotes: String? = nil,
        tags: [String] = [],
        mountedTargets: [String] = [],
        estimatedTokens: Int = 0,
        currentSkillMarkdownHash: String? = nil
    ) -> SkillItem {
        SkillItem(
            id: "skill",
            folderName: folderName,
            nativeName: nativeName,
            nativeDescription: nativeDescription,
            userSummary: userSummary,
            aiSummary: aiSummary,
            summaryBasedOnHash: summaryBasedOnHash,
            userNotes: userNotes,
            tags: tags,
            mountedTargets: mountedTargets,
            estimatedTokens: estimatedTokens,
            updatedAt: Date(timeIntervalSince1970: 0),
            currentSkillMarkdownHash: currentSkillMarkdownHash
        )
    }
}
