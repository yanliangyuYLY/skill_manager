// Created by a

import Foundation
import XCTest
@testable import SkillManager

final class MCPServerTests: XCTestCase {
    private var sandbox: URL!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SkillManager-MCP-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sandbox = root
    }

    override func tearDownWithError() throws {
        if sandbox != nil {
            try? FileManager.default.removeItem(at: sandbox)
        }
        sandbox = nil
    }

    func testJSONRPCInitializePingToolsListAndErrors() throws {
        let server = SkillManagerMCPServer(vaultRootURL: sandbox)

        let initResp = try callLine(server, [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": ["protocolVersion": "2025-03-26"],
        ])
        let initResult = try XCTUnwrap(initResp["result"] as? [String: Any])
        XCTAssertEqual(initResult["protocolVersion"] as? String, "2025-03-26")
        let serverInfo = try XCTUnwrap(initResult["serverInfo"] as? [String: Any])
        XCTAssertEqual(serverInfo["name"] as? String, SkillManagerMCPServer.serverName)

        let notifData = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "method": "notifications/initialized",
        ])
        XCTAssertNil(server.handleRequestLine(notifData))
        XCTAssertNil(server.handleRequestLine(Data("   \n".utf8)))

        let pingResp = try callLine(server, [
            "jsonrpc": "2.0",
            "id": "p-1",
            "method": "ping",
        ])
        XCTAssertEqual(pingResp["id"] as? String, "p-1")
        XCTAssertNotNil(pingResp["result"] as? [String: Any])

        let listResp = try callLine(server, [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/list",
        ])
        let listResult = try XCTUnwrap(listResp["result"] as? [String: Any])
        let tools = try XCTUnwrap(listResult["tools"] as? [[String: Any]])
        let toolNames = tools.compactMap { $0["name"] as? String }
        let expectedTools = [
            "list_targets",
            "list_skills",
            "set_target_skills",
            "clear_target_skills",
            "apply_profile",
            "add_skill",
            "delete_skill",
            "update_skill_profiles",
            "list_skills_needing_summary",
            "get_skill_markdown",
            "update_skill_summaries",
            "list_skills_for_grouping",
            "upsert_skill_profiles",
        ]
        XCTAssertEqual(toolNames, expectedTools)
        XCTAssertEqual(SkillManagerMCPServer.toolCatalog.map(\.name), expectedTools)

        let unknownMethod = try callLine(server, [
            "jsonrpc": "2.0",
            "id": 3,
            "method": "unknown/method",
        ])
        let err = try XCTUnwrap(unknownMethod["error"] as? [String: Any])
        XCTAssertEqual(err["code"] as? Int, -32601)

        let badJSONData = try XCTUnwrap(server.handleRequestLine(Data("{not-json".utf8)))
        let badJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: badJSONData) as? [String: Any])
        let parseErr = try XCTUnwrap(badJSON["error"] as? [String: Any])
        XCTAssertEqual(parseErr["code"] as? Int, -32700)
    }

    func testListSkillsNeedingSummaryFiltersByScopeAndExcludesManual() throws {
        let vault = try makeVaultWithSampleSkills()
        let server = SkillManagerMCPServer(vaultRootURL: vault)

        let missingPayload = try callToolJSON(server, name: "list_skills_needing_summary", arguments: [:])
        XCTAssertEqual(missingPayload["scope"] as? String, "missing_only")
        let missingSkills = try XCTUnwrap(missingPayload["skills"] as? [[String: Any]])
        XCTAssertEqual(missingSkills.compactMap { $0["skill_id"] as? String }, ["m-missing"])

        let stalePayload = try callToolJSON(
            server,
            name: "list_skills_needing_summary",
            arguments: ["scope": "missing_and_stale"]
        )
        let staleSkills = try XCTUnwrap(stalePayload["skills"] as? [[String: Any]])
        XCTAssertEqual(staleSkills.compactMap { $0["skill_id"] as? String }, ["m-missing", "z-stale"])
        let staleItem = try XCTUnwrap(staleSkills.first { ($0["skill_id"] as? String) == "z-stale" })
        XCTAssertEqual(staleItem["is_stale"] as? Bool, true)

        let allPayload = try callToolJSON(
            server,
            name: "list_skills_needing_summary",
            arguments: ["scope": "all_non_manual"]
        )
        let allSkills = try XCTUnwrap(allPayload["skills"] as? [[String: Any]])
        XCTAssertEqual(allSkills.compactMap { $0["skill_id"] as? String }, ["f-fresh", "m-missing", "z-stale"])
    }

    func testGetSkillMarkdownReadsSafelyAndRejectsInvalidIDOrTraversal() throws {
        let vault = try makeVaultWithSampleSkills()
        let service = VaultService(vaultRootURL: vault)
        var manifest = try service.loadManifest()
        manifest.skills["evil"] = SkillItem(
            id: "evil",
            folderName: "../escape",
            nativeName: "evil",
            updatedAt: Date()
        )
        try service.saveManifest(manifest)

        let server = SkillManagerMCPServer(vaultRootURL: vault)
        let ok = try callToolJSON(
            server,
            name: "get_skill_markdown",
            arguments: ["skill_id": "m-missing", "max_chars": 10]
        )
        XCTAssertEqual(ok["skill_id"] as? String, "m-missing")
        XCTAssertEqual(ok["truncated"] as? Bool, true)
        XCTAssertEqual((ok["markdown"] as? String)?.count, 10)
        XCTAssertEqual((ok["current_skill_md_hash"] as? String)?.count, 64)

        let notFound = try callToolResult(server, name: "get_skill_markdown", arguments: ["skill_id": "nonexistent"])
        XCTAssertEqual(notFound["isError"] as? Bool, true)

        let traversal = try callToolResult(server, name: "get_skill_markdown", arguments: ["skill_id": "evil"])
        XCTAssertEqual(traversal["isError"] as? Bool, true)
    }

    func testUpdateSkillSummariesSanitizesProtectsManualAlignsHashAndNeverModifiesSkillMD() throws {
        let vault = try makeVaultWithSampleSkills()
        let skillMDURL = vault.appendingPathComponent("m-missing/SKILL.md")
        let beforeData = try Data(contentsOf: skillMDURL)
        let expectedHash = SkillHashing.sha256Hex(of: beforeData)
        let server = SkillManagerMCPServer(vaultRootURL: vault)

        let report = try callToolJSON(
            server,
            name: "update_skill_summaries",
            arguments: [
                "summaries": [
                    ["skill_id": "m-missing", "ai_summary": "  简介：「把 PDF 表格\n提取为 CSV」  "],
                    ["skill_id": "a-manual", "ai_summary": "不应该覆盖手写"],
                    ["skill_id": "z-stale", "ai_summary": "简介："],
                    ["skill_id": "not-exist", "ai_summary": "无效"],
                ],
            ]
        )
        XCTAssertEqual(report["updated_count"] as? Int, 1)
        XCTAssertEqual(report["skipped_count"] as? Int, 1)
        XCTAssertEqual(report["failed_count"] as? Int, 2)

        let service = VaultService(vaultRootURL: vault)
        let reloaded = try service.loadManifest()
        let missing = try XCTUnwrap(reloaded.skills["m-missing"])
        XCTAssertEqual(missing.aiSummary, "把 PDF 表格 提取为 CSV")
        XCTAssertEqual(missing.summaryBasedOnHash, expectedHash)
        XCTAssertEqual(reloaded.skills["a-manual"]?.userSummary, "保留手写简介")
        XCTAssertEqual(try Data(contentsOf: skillMDURL), beforeData)

        let overwriteReport = try callToolJSON(
            server,
            name: "update_skill_summaries",
            arguments: [
                "summaries": [
                    "a-manual": "新的 AI 简介",
                    "z-stale": "更新后的过期简介",
                ],
                "overwrite_manual": true,
            ]
        )
        XCTAssertEqual(overwriteReport["updated_count"] as? Int, 2)
        let afterOverwrite = try service.loadManifest()
        XCTAssertNil(afterOverwrite.skills["a-manual"]?.userSummary)
        XCTAssertEqual(afterOverwrite.skills["a-manual"]?.aiSummary, "新的 AI 简介")
        XCTAssertEqual(afterOverwrite.skills["z-stale"]?.aiSummary, "更新后的过期简介")
    }

    @MainActor
    func testResolveVaultRootURLPrecedence() throws {
        let suite = "skill-manager-mcp-resolve-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("/tmp/from-defaults", forKey: AppState.vaultRootDefaultsKey)

        let fromDefaults = SkillManagerMCPServer.resolveVaultRootURL(
            arguments: ["--mcp"],
            environment: [:],
            userDefaults: defaults
        )
        XCTAssertEqual(fromDefaults.path, "/tmp/from-defaults")

        let fromEnv = SkillManagerMCPServer.resolveVaultRootURL(
            arguments: ["--mcp"],
            environment: ["SKILL_MANAGER_VAULT": "/tmp/from-env"],
            userDefaults: defaults
        )
        XCTAssertEqual(fromEnv.path, "/tmp/from-env")

        let fromArg = SkillManagerMCPServer.resolveVaultRootURL(
            arguments: ["--mcp", "--vault", "/tmp/from-arg"],
            environment: ["SKILL_MANAGER_VAULT": "/tmp/from-env"],
            userDefaults: defaults
        )
        XCTAssertEqual(fromArg.path, "/tmp/from-arg")

        let fromEqualsArg = SkillManagerMCPServer.resolveVaultRootURL(
            arguments: ["--mcp", "--vault=/tmp/from-eq"],
            environment: ["SKILL_MANAGER_VAULT": "/tmp/from-env"],
            userDefaults: defaults
        )
        XCTAssertEqual(fromEqualsArg.path, "/tmp/from-eq")
    }

    func testSummaryPromptBuilderPromptAndMCPConfig() throws {
        let skill = SkillItem(
            id: "demo-skill",
            folderName: "demo-skill",
            nativeName: "Demo",
            nativeDescription: "Desc",
            updatedAt: Date()
        )
        let prompt = SummaryPromptBuilder.buildPrompt(
            candidates: [skill],
            scope: .missingOnly,
            vaultRootPath: "~/.skill-vault",
            customPrompt: "偏向开发场景"
        )
        XCTAssertTrue(prompt.contains("list_skills_needing_summary"))
        XCTAssertTrue(prompt.contains("missing_only"))
        XCTAssertTrue(prompt.contains("get_skill_markdown"))
        XCTAssertTrue(prompt.contains("update_skill_summaries"))
        XCTAssertTrue(prompt.contains("demo-skill"))
        XCTAssertTrue(prompt.contains("偏向开发场景"))

        let defaultConfig = SummaryPromptBuilder.buildMCPConfigJSON(
            executablePath: "/Applications/SkillManager.app/Contents/MacOS/SkillManager",
            vaultRootPath: "~/.skill-vault"
        )
        let defaultObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(defaultConfig.utf8)) as? [String: Any])
        let servers = try XCTUnwrap(defaultObj["mcpServers"] as? [String: Any])
        let entry = try XCTUnwrap(servers["skill-manager"] as? [String: Any])
        XCTAssertEqual(entry["args"] as? [String], ["--mcp"])

        let customConfig = SummaryPromptBuilder.buildMCPConfigJSON(
            executablePath: "/Applications/SkillManager.app/Contents/MacOS/SkillManager",
            vaultRootPath: "/Users/test/custom-vault"
        )
        let customObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(customConfig.utf8)) as? [String: Any])
        let customServers = try XCTUnwrap(customObj["mcpServers"] as? [String: Any])
        let customEntry = try XCTUnwrap(customServers["skill-manager"] as? [String: Any])
        XCTAssertEqual(customEntry["args"] as? [String], ["--mcp", "--vault", "/Users/test/custom-vault"])

        let twoStage = SummaryPromptBuilder.buildPrompt(
            mode: .summarizeAndGroup,
            allSkills: [skill],
            candidates: [skill],
            scope: .missingOnly,
            vaultRootPath: "~/.skill-vault"
        )
        XCTAssertTrue(twoStage.contains("阶段一"))
        XCTAssertTrue(twoStage.contains("阶段二"))
        XCTAssertTrue(twoStage.contains("list_skills_for_grouping"))
        XCTAssertTrue(twoStage.contains("upsert_skill_profiles"))
        XCTAssertTrue(twoStage.contains("不绑定"))

        let groupOnly = SummaryPromptBuilder.buildPrompt(
            mode: .groupAndCreateProfiles,
            allSkills: [skill],
            candidates: [skill],
            scope: .missingOnly,
            vaultRootPath: "~/.skill-vault"
        )
        XCTAssertTrue(groupOnly.contains("list_skills_for_grouping"))
        XCTAssertTrue(groupOnly.contains("upsert_skill_profiles"))
        XCTAssertFalse(groupOnly.contains("get_skill_markdown"))

        XCTAssertEqual(SummaryPromptBuilder.sanitizeSummary("  简介：「自动整理\n代码提交」  "), "自动整理 代码提交")
        XCTAssertEqual(SummaryPromptBuilder.sanitizeSummary("Summary: \"Check SQL\""), "Check SQL")
        XCTAssertEqual(SummaryPromptBuilder.sanitizeSummary("摘要："), "")
        let longInput = String(repeating: "测", count: 150)
        XCTAssertEqual(SummaryPromptBuilder.sanitizeSummary(longInput).count, SummaryPromptBuilder.maxSummaryCharacters)
    }

    func testListSkillsForGroupingAndUpsertUnboundProfilesWithoutTouchingTags() throws {
        let vault = try makeVaultWithSampleSkills()
        let service = VaultService(vaultRootURL: vault)
        var initial = try service.loadManifest()
        initial.skills["f-fresh"]?.tags = ["手动保留标签"]
        initial.profiles = [
            SkillProfile(id: "existing-1", name: "原有预设", targetID: "claude-global", skillIDs: ["a-manual"]),
        ]
        try service.saveManifest(initial)

        let server = SkillManagerMCPServer(vaultService: service)
        let listing = try callToolJSON(server, name: "list_skills_for_grouping", arguments: [:])
        XCTAssertEqual(listing["total_skills"] as? Int, 4)
        XCTAssertEqual(listing["missing_summary_count"] as? Int, 1)
        let listedProfiles = try XCTUnwrap(listing["existing_profiles"] as? [[String: Any]])
        XCTAssertEqual(listedProfiles.count, 1)

        let upsert = try callToolJSON(
            server,
            name: "upsert_skill_profiles",
            arguments: [
                "profiles": [
                    ["name": "开发场景", "skill_ids": ["f-fresh", "m-missing", "ghost-skill"]],
                    ["name": "原有预设", "skill_ids": ["a-manual", "z-stale"]],
                    ["name": "无效目标组", "skill_ids": ["f-fresh"], "target_id": "nonexistent-target"],
                    ["name": "   ", "skill_ids": ["f-fresh"]],
                ],
            ]
        )
        XCTAssertEqual(upsert["created_count"] as? Int, 1)
        XCTAssertEqual(upsert["updated_count"] as? Int, 1)
        XCTAssertEqual(upsert["failed_count"] as? Int, 2)
        let warnings = try XCTUnwrap(upsert["warnings"] as? [String])
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(warnings[0].contains("ghost-skill"))

        let afterUpsert = try service.loadManifest()
        XCTAssertEqual(afterUpsert.skills["f-fresh"]?.tags, ["手动保留标签"])
        XCTAssertEqual(afterUpsert.skills["m-missing"]?.tags, [])

        let devProfile = try XCTUnwrap(afterUpsert.profiles.first { $0.name == "开发场景" })
        XCTAssertEqual(devProfile.targetID, "")
        XCTAssertEqual(devProfile.skillIDs, ["f-fresh", "m-missing"])
        XCTAssertTrue(devProfile.id.hasPrefix("profile-"))

        let existingUpdated = try XCTUnwrap(afterUpsert.profiles.first { $0.id == "existing-1" })
        XCTAssertEqual(existingUpdated.targetID, "claude-global")
        XCTAssertEqual(existingUpdated.skillIDs, ["a-manual", "z-stale"])

        let replaced = try callToolJSON(
            server,
            name: "upsert_skill_profiles",
            arguments: [
                "profiles": [
                    ["name": "开发场景", "skill_ids": ["f-fresh"]],
                ],
                "replace_unmatched_profiles": true,
            ]
        )
        XCTAssertEqual(replaced["updated_count"] as? Int, 1)
        XCTAssertEqual(replaced["removed_count"] as? Int, 1)
        XCTAssertEqual(try service.loadManifest().profiles.map(\.name), ["开发场景"])
    }

    @MainActor
    func testAppStateAutoReloadsExternalManifestChangeWithoutFullScan() async throws {
        let vault = try makeVaultWithSampleSkills()
        let service = VaultService(vaultRootURL: vault)
        let watcher = MockFileWatcher()
        let suite = "skill-manager-mcp-watch-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = AppState(
            vaultService: service,
            userDefaults: defaults,
            fileWatcher: watcher,
            watchDebounceNanoseconds: 30_000_000,
            selfWriteSuppressionDuration: 0
        )
        state.manifest.skills["m-missing"]?.rawSkillMarkdown = "# runtime-kept"
        state.startFileWatcherIfNeeded()
        XCTAssertNil(state.manifest.skills["m-missing"]?.aiSummary)

        let mcp = SkillManagerMCPServer(vaultService: service)
        let result = try callToolJSON(
            mcp,
            name: "update_skill_summaries",
            arguments: [
                "summaries": [
                    ["skill_id": "m-missing", "ai_summary": "由外部 MCP 自动同步的简介"],
                ],
            ]
        )
        XCTAssertEqual(result["updated_count"] as? Int, 1)
        let profileResult = try callToolJSON(
            mcp,
            name: "upsert_skill_profiles",
            arguments: [
                "profiles": [
                    ["name": "智能研发组", "skill_ids": ["f-fresh", "m-missing"]],
                ],
            ]
        )
        XCTAssertEqual(profileResult["created_count"] as? Int, 1)

        watcher.emit(paths: [service.manifestURL.path])
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(state.manifest.skills["m-missing"]?.aiSummary, "由外部 MCP 自动同步的简介")
        XCTAssertEqual(state.manifest.skills["m-missing"]?.rawSkillMarkdown, "# runtime-kept")
        XCTAssertEqual(state.manifest.profiles.map(\.name), ["智能研发组"])
        XCTAssertEqual(state.manifest.profiles.first?.targetID, "")
        XCTAssertEqual(state.manifest.profiles.first?.skillIDs, ["f-fresh", "m-missing"])
        XCTAssertEqual(state.listRevision, 0)
        XCTAssertFalse(state.isScanning)
    }

    func testListTargetsAndListSkillsSyncFromDiskAndFilter() throws {
        let (vault, globalTargetDir, _) = try makeVaultWithTargetsAndSkills()
        let service = VaultService(vaultRootURL: vault)
        var manifest = try service.loadManifest()
        try service.mount(skillID: "f-fresh", to: "claude-global", in: &manifest)

        let wildDir = globalTargetDir.appendingPathComponent("wild-local", isDirectory: true)
        try FileManager.default.createDirectory(at: wildDir, withIntermediateDirectories: true)
        try Data("# wild\n未纳管".utf8).write(to: wildDir.appendingPathComponent("SKILL.md"))

        let server = SkillManagerMCPServer(vaultRootURL: vault)

        let targetsPayload = try callToolJSON(server, name: "list_targets", arguments: ["type": "global"])
        XCTAssertEqual(targetsPayload["target_count"] as? Int, 1)
        let targets = try XCTUnwrap(targetsPayload["targets"] as? [[String: Any]])
        let claude = try XCTUnwrap(targets.first)
        XCTAssertEqual(claude["target_id"] as? String, "claude-global")
        XCTAssertEqual(claude["mounted_skill_ids"] as? [String], ["f-fresh"])
        XCTAssertEqual(claude["mounted_count"] as? Int, 1)
        XCTAssertEqual(claude["unmanaged_count"] as? Int, 1)
        XCTAssertEqual(claude["unmanaged_folders"] as? [String], ["wild-local"])
        XCTAssertEqual((targetsPayload["profiles"] as? [[String: Any]])?.count, 2)

        let mountedOnly = try callToolJSON(
            server,
            name: "list_skills",
            arguments: ["target_id": "claude-global", "only_mounted": true]
        )
        let mountedItems = try XCTUnwrap(mountedOnly["skills"] as? [[String: Any]])
        XCTAssertEqual(mountedItems.compactMap { $0["skill_id"] as? String }, ["f-fresh"])

        let byTag = try callToolJSON(server, name: "list_skills", arguments: ["tag": "前端"])
        let tagItems = try XCTUnwrap(byTag["skills"] as? [[String: Any]])
        XCTAssertEqual(tagItems.compactMap { $0["skill_id"] as? String }, ["f-fresh"])

        let byQuery = try callToolJSON(server, name: "list_skills", arguments: ["query": "手写简介"])
        let queryItems = try XCTUnwrap(byQuery["skills"] as? [[String: Any]])
        XCTAssertEqual(queryItems.compactMap { $0["skill_id"] as? String }, ["a-manual"])
    }

    func testSetTargetSkillsExactAddRemoveDryRunAndNativeNameConflict() throws {
        let (vault, globalTargetDir, _) = try makeVaultWithTargetsAndSkills()
        let server = SkillManagerMCPServer(vaultRootURL: vault)

        let dryRun = try callToolJSON(
            server,
            name: "set_target_skills",
            arguments: [
                "target_id": "claude-global",
                "skill_ids": ["f-fresh", "a-manual", "missing-id"],
                "mode": "exact",
                "dry_run": true,
            ]
        )
        XCTAssertEqual(dryRun["dry_run"] as? Bool, true)
        XCTAssertEqual(dryRun["to_mount"] as? [String], ["a-manual", "f-fresh"])
        XCTAssertEqual(dryRun["missing_skill_ids"] as? [String], ["missing-id"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: globalTargetDir.appendingPathComponent("f-fresh").path))

        let added = try callToolJSON(
            server,
            name: "set_target_skills",
            arguments: [
                "target_id": "claude-global",
                "skill_ids": ["f-fresh"],
                "mode": "add",
            ]
        )
        XCTAssertEqual(added["is_fully_succeeded"] as? Bool, true)
        XCTAssertEqual(added["mounted"] as? [String], ["f-fresh"])
        XCTAssertEqual(added["final_mounted_skill_ids"] as? [String], ["f-fresh"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: globalTargetDir.appendingPathComponent("f-fresh").path))

        let exact = try callToolJSON(
            server,
            name: "set_target_skills",
            arguments: [
                "target_id": "claude-global",
                "skill_ids": ["a-manual", "m-missing"],
                "mode": "exact",
            ]
        )
        XCTAssertEqual(exact["is_fully_succeeded"] as? Bool, true)
        XCTAssertEqual(exact["unmounted"] as? [String], ["f-fresh"])
        XCTAssertEqual(exact["mounted"] as? [String], ["a-manual", "m-missing"])
        XCTAssertEqual(exact["final_mounted_skill_ids"] as? [String], ["a-manual", "m-missing"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: globalTargetDir.appendingPathComponent("f-fresh").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent("f-fresh/SKILL.md").path))

        let removed = try callToolJSON(
            server,
            name: "set_target_skills",
            arguments: [
                "target_id": "claude-global",
                "skill_ids": ["m-missing"],
                "mode": "remove",
            ]
        )
        XCTAssertEqual(removed["is_fully_succeeded"] as? Bool, true)
        XCTAssertEqual(removed["unmounted"] as? [String], ["m-missing"])
        XCTAssertEqual(removed["final_mounted_skill_ids"] as? [String], ["a-manual"])

        let service = VaultService(vaultRootURL: vault)
        _ = try writeSkill("f-fresh-v2", markdown: "---\nname: f-fresh\n---\n# fresh v2", in: vault)
        var manifest = try service.loadManifest()
        manifest.skills["f-fresh-v2"] = SkillItem(
            id: "f-fresh-v2",
            folderName: "f-fresh-v2",
            nativeName: "f-fresh",
            updatedAt: Date()
        )
        try service.saveManifest(manifest)

        let conflict = try callToolJSON(
            server,
            name: "set_target_skills",
            arguments: [
                "target_id": "claude-global",
                "skill_ids": ["f-fresh", "f-fresh-v2"],
                "mode": "exact",
            ]
        )
        XCTAssertEqual(conflict["duplicate_native_name_conflicts"] as? [String], ["f-fresh"])
        XCTAssertEqual(conflict["is_fully_succeeded"] as? Bool, false)
        XCTAssertEqual((conflict["failures"] as? [[String: Any]])?.count, 1)
    }

    func testClearTargetSkillsUnmountsAllManagedAndProtectsUnmanagedDirectories() throws {
        let (vault, globalTargetDir, _) = try makeVaultWithTargetsAndSkills()
        let service = VaultService(vaultRootURL: vault)
        var manifest = try service.loadManifest()
        try service.mount(skillID: "f-fresh", to: "claude-global", in: &manifest)
        try service.mount(skillID: "a-manual", to: "claude-global", in: &manifest)

        let wildDir = globalTargetDir.appendingPathComponent("wild-keep", isDirectory: true)
        try FileManager.default.createDirectory(at: wildDir, withIntermediateDirectories: true)
        let wildFile = wildDir.appendingPathComponent("SKILL.md")
        try Data("# wild\n不可误删".utf8).write(to: wildFile)

        let server = SkillManagerMCPServer(vaultRootURL: vault)

        let preview = try callToolJSON(
            server,
            name: "clear_target_skills",
            arguments: ["target_id": "claude-global", "dry_run": true]
        )
        XCTAssertEqual(preview["dry_run"] as? Bool, true)
        XCTAssertEqual(preview["to_unmount"] as? [String], ["a-manual", "f-fresh"])
        XCTAssertEqual((preview["skipped_unmanaged"] as? [[String: Any]])?.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: globalTargetDir.appendingPathComponent("f-fresh").path))

        let cleared = try callToolJSON(
            server,
            name: "clear_target_skills",
            arguments: ["target_id": "claude-global"]
        )
        XCTAssertEqual(cleared["is_fully_succeeded"] as? Bool, true)
        XCTAssertEqual(cleared["unmounted"] as? [String], ["a-manual", "f-fresh"])
        XCTAssertEqual(cleared["unmounted_count"] as? Int, 2)
        XCTAssertEqual(cleared["remaining_mounted_skill_ids"] as? [String], [])

        XCTAssertFalse(FileManager.default.fileExists(atPath: globalTargetDir.appendingPathComponent("f-fresh").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: globalTargetDir.appendingPathComponent("a-manual").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent("f-fresh/SKILL.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent("a-manual/SKILL.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: wildFile.path))

        let skipped = try XCTUnwrap(cleared["skipped_unmanaged"] as? [[String: Any]])
        XCTAssertEqual(skipped.compactMap { $0["folder_name"] as? String }, ["wild-keep"])
    }

    func testApplyProfileSupportsBoundAndOverrideTargetAndDryRun() throws {
        let (vault, _, projectTargetDir) = try makeVaultWithTargetsAndSkills()
        let server = SkillManagerMCPServer(vaultRootURL: vault)

        let plan = try callToolJSON(
            server,
            name: "apply_profile",
            arguments: [
                "profile_id": "profile-bound",
                "mode": "exact",
                "dry_run": true,
            ]
        )
        XCTAssertEqual(plan["dry_run"] as? Bool, true)
        XCTAssertEqual(plan["target_id"] as? String, "claude-global")
        XCTAssertEqual(plan["to_mount"] as? [String], ["a-manual", "f-fresh"])

        let applied = try callToolJSON(
            server,
            name: "apply_profile",
            arguments: [
                "profile_id": "通用预设",
                "target_id": "project-demo",
                "mode": "exact",
            ]
        )
        XCTAssertEqual(applied["is_fully_succeeded"] as? Bool, true)
        XCTAssertEqual(applied["target_id"] as? String, "project-demo")
        XCTAssertEqual(applied["mounted"] as? [String], ["m-missing"])
        XCTAssertEqual(applied["final_mounted_skill_ids"] as? [String], ["m-missing"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectTargetDir.appendingPathComponent("m-missing").path))

        let missingTarget = try callToolResult(
            server,
            name: "apply_profile",
            arguments: ["profile_id": "profile-unbound"]
        )
        XCTAssertEqual(missingTarget["isError"] as? Bool, true)
    }

    func testAddSkillTwoStepGuidanceAndOneStepWithSummaryAndProfiles() throws {
        let (vault, globalTargetDir, _) = try makeVaultWithTargetsAndSkills()
        let server = SkillManagerMCPServer(vaultRootURL: vault)

        let externalRoot = sandbox.appendingPathComponent("external-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: externalRoot, withIntermediateDirectories: true)
        let incomingA = externalRoot.appendingPathComponent("sql-helper", isDirectory: true)
        _ = try writeSkill("sql-helper", markdown: "---\nname: sql-helper\ndescription: SQL tuning\n---\n优化 SQL 查询执行计划", in: externalRoot)

        let addedA = try callToolJSON(
            server,
            name: "add_skill",
            arguments: [
                "source_path": incomingA.path,
            ]
        )
        XCTAssertEqual(addedA["skill_id"] as? String, "sql-helper")
        XCTAssertEqual(addedA["needs_summary"] as? Bool, true)
        XCTAssertEqual(addedA["needs_profile_assignment"] as? Bool, true)
        XCTAssertTrue((addedA["markdown"] as? String)?.contains("优化 SQL 查询执行计划") == true)
        let nextSteps = try XCTUnwrap(addedA["recommended_next_steps"] as? [String])
        XCTAssertEqual(nextSteps.count, 2)

        _ = try callToolJSON(
            server,
            name: "update_skill_summaries",
            arguments: [
                "summaries": [
                    ["skill_id": "sql-helper", "ai_summary": "分析并优化复杂 SQL 查询执行计划与索引设计"],
                ],
            ]
        )
        let membership = try callToolJSON(
            server,
            name: "update_skill_profiles",
            arguments: [
                "skill_id": "sql-helper",
                "add_to_profiles": ["前端开发组", "数据库专项"],
            ]
        )
        XCTAssertEqual(membership["added_profiles"] as? [String], ["前端开发组"])
        XCTAssertEqual(membership["created_profiles"] as? [String], ["数据库专项"])

        let incomingB = externalRoot.appendingPathComponent("docker-lint", isDirectory: true)
        _ = try writeSkill("docker-lint", markdown: "---\nname: docker-lint\ndescription: Lint Dockerfiles\n---\n检查 Dockerfile 安全与分层缓存", in: externalRoot)

        let addedB = try callToolJSON(
            server,
            name: "add_skill",
            arguments: [
                "source_path": incomingB.path,
                "ai_summary": "检查 Dockerfile 最佳实践与镜像构建缓存问题",
                "profile_names": ["前端开发组"],
                "mount_target_ids": ["claude-global"],
            ]
        )
        XCTAssertEqual(addedB["skill_id"] as? String, "docker-lint")
        XCTAssertEqual(addedB["needs_summary"] as? Bool, false)
        XCTAssertEqual(addedB["needs_profile_assignment"] as? Bool, false)
        XCTAssertEqual(addedB["ai_summary"] as? String, "检查 Dockerfile 最佳实践与镜像构建缓存问题")
        XCTAssertEqual(addedB["newly_mounted_targets"] as? [String], ["claude-global"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: globalTargetDir.appendingPathComponent("docker-lint/SKILL.md").path))

        let reloaded = try VaultService(vaultRootURL: vault).loadManifest()
        let frontendProfile = try XCTUnwrap(reloaded.profiles.first(where: { $0.name == "前端开发组" }))
        XCTAssertEqual(Set(frontendProfile.skillIDs), Set(["f-fresh", "a-manual", "sql-helper", "docker-lint"]))
        let dbProfile = try XCTUnwrap(reloaded.profiles.first(where: { $0.name == "数据库专项" }))
        XCTAssertEqual(dbProfile.targetID, "")
        XCTAssertEqual(dbProfile.skillIDs, ["sql-helper"])
    }

    func testDeleteSkillDryRunDriftProtectionAndProfileCleanup() throws {
        let (vault, globalTargetDir, _) = try makeVaultWithTargetsAndSkills()
        let server = SkillManagerMCPServer(vaultRootURL: vault)

        _ = try callToolJSON(
            server,
            name: "set_target_skills",
            arguments: [
                "target_id": "claude-global",
                "skill_ids": ["m-missing"],
                "mode": "add",
            ]
        )
        let driftedFile = globalTargetDir.appendingPathComponent("m-missing/SKILL.md")
        try Data("# local drift".utf8).write(to: driftedFile)

        let dryRun = try callToolJSON(
            server,
            name: "delete_skill",
            arguments: [
                "skill_id": "m-missing",
                "dry_run": true,
            ]
        )
        XCTAssertEqual(dryRun["blocked_by_drift"] as? Bool, true)
        XCTAssertEqual(dryRun["drifted_targets"] as? [String], ["claude-global"])
        XCTAssertEqual(dryRun["profiles_to_delete_if_empty"] as? [String], ["通用预设"])

        let blocked = try callToolResult(
            server,
            name: "delete_skill",
            arguments: [
                "skill_id": "m-missing",
            ]
        )
        XCTAssertEqual(blocked["isError"] as? Bool, true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent("m-missing/SKILL.md").path))

        let deleted = try callToolJSON(
            server,
            name: "delete_skill",
            arguments: [
                "skill_id": "m-missing",
                "trash_drifted_targets": true,
            ]
        )
        XCTAssertEqual(deleted["trashed_drifted_targets"] as? [String], ["claude-global"])
        XCTAssertEqual(deleted["removed_empty_profiles"] as? [String], ["通用预设"])
        let trashedPath = try XCTUnwrap(deleted["trashed_vault_path"] as? String)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashedPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appendingPathComponent("m-missing").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: globalTargetDir.appendingPathComponent("m-missing").path))

        let reloaded = try VaultService(vaultRootURL: vault).loadManifest()
        XCTAssertNil(reloaded.skills["m-missing"])
        XCTAssertFalse(reloaded.profiles.contains(where: { $0.name == "通用预设" }))
    }

    func testUpdateSkillProfilesRemovalDeletesEmptyProfile() throws {
        let (vault, _, _) = try makeVaultWithTargetsAndSkills()
        let server = SkillManagerMCPServer(vaultRootURL: vault)

        let removed = try callToolJSON(
            server,
            name: "update_skill_profiles",
            arguments: [
                "skill_id": "m-missing",
                "remove_from_profiles": ["通用预设"],
            ]
        )
        XCTAssertEqual(removed["removed_empty_profiles"] as? [String], ["通用预设"])
        XCTAssertEqual(removed["current_profiles"] as? [String], [])

        let reloaded = try VaultService(vaultRootURL: vault).loadManifest()
        XCTAssertFalse(reloaded.profiles.contains(where: { $0.name == "通用预设" }))
        XCTAssertTrue(reloaded.profiles.contains(where: { $0.name == "前端开发组" }))
    }

    func testIncrementalPromptBuilderUsesUpdateSkillProfiles() {
        let prompt = SummaryPromptBuilder.buildPrompt(
            mode: .incrementalSummarizeAndAssign,
            allSkills: MockData.sampleSkills,
            candidates: [],
            scope: .missingOnly,
            vaultRootPath: "~/.skill-vault",
            focusSkillIDs: ["git-release-notes"],
            existingProfiles: MockData.sampleProfiles
        )
        XCTAssertTrue(prompt.contains("update_skill_profiles"))
        XCTAssertTrue(prompt.contains("git-release-notes"))
        XCTAssertTrue(prompt.contains("不要改动其他 Skill 的已有分组"))
    }

    private func makeVaultWithTargetsAndSkills() throws -> (vault: URL, globalTarget: URL, projectTarget: URL) {
        let vault = try makeVaultWithSampleSkills()
        let globalDir = sandbox.appendingPathComponent("target-claude-\(UUID().uuidString)", isDirectory: true)
        let projectDir = sandbox.appendingPathComponent("target-project-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: globalDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let service = VaultService(vaultRootURL: vault)
        var manifest = try service.loadManifest()
        manifest.scanTargets = [
            MountTarget(
                id: "claude-global",
                name: "Claude Code (Global)",
                path: globalDir.path,
                type: .global
            ),
            MountTarget(
                id: "project-demo",
                name: "demo-app",
                path: projectDir.path,
                type: .project
            ),
        ]
        manifest.skills["f-fresh"]?.tags = ["前端", "效率"]
        manifest.profiles = [
            SkillProfile(
                id: "profile-bound",
                name: "前端开发组",
                targetID: "claude-global",
                skillIDs: ["f-fresh", "a-manual"]
            ),
            SkillProfile(
                id: "profile-unbound",
                name: "通用预设",
                targetID: "",
                skillIDs: ["m-missing"]
            ),
        ]
        try service.saveManifest(manifest)
        return (vault, globalDir, projectDir)
    }

    private func makeVaultWithSampleSkills() throws -> URL {
        let vault = sandbox.appendingPathComponent("vault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)

        let freshHash = try writeSkill("f-fresh", markdown: "# fresh\n现成内容", in: vault)
        _ = try writeSkill("m-missing", markdown: "# missing\n这是一个用于演示的较长说明文档内容", in: vault)
        _ = try writeSkill("z-stale", markdown: "# stale\n已变更的新正文", in: vault)
        _ = try writeSkill("a-manual", markdown: "# manual\n手写说明", in: vault)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var manifest = VaultManifest.defaultEmpty()
        manifest.skills = [
            "f-fresh": SkillItem(
                id: "f-fresh",
                folderName: "f-fresh",
                nativeName: "Fresh",
                aiSummary: "已有最新简介",
                summaryBasedOnHash: freshHash,
                updatedAt: now
            ),
            "m-missing": SkillItem(
                id: "m-missing",
                folderName: "m-missing",
                nativeName: "Missing",
                nativeDescription: "原生英文描述",
                updatedAt: now
            ),
            "z-stale": SkillItem(
                id: "z-stale",
                folderName: "z-stale",
                nativeName: "Stale",
                aiSummary: "旧的 AI 简介",
                summaryBasedOnHash: String(repeating: "0", count: 64),
                updatedAt: now
            ),
            "a-manual": SkillItem(
                id: "a-manual",
                folderName: "a-manual",
                nativeName: "Manual",
                userSummary: "保留手写简介",
                updatedAt: now
            ),
        ]
        try VaultService(vaultRootURL: vault).saveManifest(manifest)
        return vault
    }

    @discardableResult
    private func writeSkill(_ folder: String, markdown: String, in vault: URL) throws -> String {
        let dir = vault.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = Data(markdown.utf8)
        try data.write(to: dir.appendingPathComponent("SKILL.md"))
        return SkillHashing.sha256Hex(of: data)
    }

    private func callLine(_ server: SkillManagerMCPServer, _ payload: [String: Any]) throws -> [String: Any] {
        let requestData = try JSONSerialization.data(withJSONObject: payload)
        let responseData = try XCTUnwrap(server.handleRequestLine(requestData))
        let object = try JSONSerialization.jsonObject(with: responseData)
        return try XCTUnwrap(object as? [String: Any])
    }

    private func callToolResult(
        _ server: SkillManagerMCPServer,
        name: String,
        arguments: [String: Any]
    ) throws -> [String: Any] {
        let resp = try callLine(server, [
            "jsonrpc": "2.0",
            "id": 100,
            "method": "tools/call",
            "params": [
                "name": name,
                "arguments": arguments,
            ],
        ])
        return try XCTUnwrap(resp["result"] as? [String: Any])
    }

    private func callToolJSON(
        _ server: SkillManagerMCPServer,
        name: String,
        arguments: [String: Any]
    ) throws -> [String: Any] {
        let result = try callToolResult(server, name: name, arguments: arguments)
        XCTAssertEqual(result["isError"] as? Bool, false, "工具返回错误：\(result)")
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        let parsed = try JSONSerialization.jsonObject(with: Data(text.utf8))
        return try XCTUnwrap(parsed as? [String: Any])
    }
}
