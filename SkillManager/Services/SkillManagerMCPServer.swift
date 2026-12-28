// Created by a

import Foundation

enum MCPToolCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case targetControl
    case skillLifecycle
    case summaryAndGrouping

    var id: String { rawValue }

    var title: String {
        switch self {
        case .targetControl:
            return "工具挂载控制"
        case .skillLifecycle:
            return "Skill 生命周期与场景"
        case .summaryAndGrouping:
            return "简介与智能分组"
        }
    }
}

struct MCPToolCatalogItem: Identifiable, Hashable, Sendable {
    let name: String
    let title: String
    let summary: String
    let category: MCPToolCategory
    let isReadOnly: Bool

    var id: String { name }
}

struct SkillManagerMCPServer: Sendable {
    static let serverName = "skill-manager"
    static let serverVersion = "0.8.0"
    static let defaultProtocolVersion = "2024-11-05"
    static let defaultMaxMarkdownChars = 12_000
    static let maxAllowedMarkdownChars = 60_000

    static let toolCatalog: [MCPToolCatalogItem] = [
        MCPToolCatalogItem(
            name: "list_targets",
            title: "查看挂载目标与状态",
            summary: "同步磁盘状态，列出各全局工具与本地项目、当前已挂载 Skill、Token 占用及可用场景预设。",
            category: .targetControl,
            isReadOnly: true
        ),
        MCPToolCatalogItem(
            name: "list_skills",
            title: "检索中心库 Skill",
            summary: "按关键字、标签、目标工具或挂载状态筛选中心库中的可用 Skill 与简介。",
            category: .targetControl,
            isReadOnly: true
        ),
        MCPToolCatalogItem(
            name: "set_target_skills",
            title: "控制目标工具使用哪些 Skill",
            summary: "以精确集合（exact）、增量挂载（add）或移除（remove）模式编排指定工具的 Skill，支持 dry_run 预览。",
            category: .targetControl,
            isReadOnly: false
        ),
        MCPToolCatalogItem(
            name: "clear_target_skills",
            title: "一键卸载某工具全部 Skill",
            summary: "无损卸载指定工具上全部受管 Skill（中心库真身保留，未纳管的野生目录自动跳过保护）。",
            category: .targetControl,
            isReadOnly: false
        ),
        MCPToolCatalogItem(
            name: "apply_profile",
            title: "按场景预设切换 Skill",
            summary: "将指定场景预设一键应用到对应或指定目标工具，支持 exact / additive 模式与 dry_run 预览。",
            category: .targetControl,
            isReadOnly: false
        ),
        MCPToolCatalogItem(
            name: "add_skill",
            title: "添加或纳管 Skill 到中心库",
            summary: "从本机路径导入或纳管野生目录（校验哈希），支持同步写入简介与增量归类场景，未传简介时自动返回 SKILL.md 节选与下一步指引。",
            category: .skillLifecycle,
            isReadOnly: false
        ),
        MCPToolCatalogItem(
            name: "delete_skill",
            title: "安全删除中心库 Skill",
            summary: "卸载同步目标副本并将中心库目录移入 .trash，自动剔除所有场景中的失效引用并删除空场景，默认保护已修改的漂移副本。",
            category: .skillLifecycle,
            isReadOnly: false
        ),
        MCPToolCatalogItem(
            name: "update_skill_profiles",
            title: "增量更新单个 Skill 所属场景",
            summary: "将指定 Skill 增量加入已有/新建场景预设或从场景移出（变空自动删除），绝不改动其他 Skill 的分组。",
            category: .skillLifecycle,
            isReadOnly: false
        ),
        MCPToolCatalogItem(
            name: "list_skills_needing_summary",
            title: "列出待补全简介的 Skill",
            summary: "筛选缺失或过期的 AI 中文简介候选列表，自动排除已有手写简介的 Skill。",
            category: .summaryAndGrouping,
            isReadOnly: true
        ),
        MCPToolCatalogItem(
            name: "get_skill_markdown",
            title: "只读读取 SKILL.md 原文",
            summary: "读取指定 Skill 的原始 SKILL.md 文档内容与 SHA-256 哈希，用于生成准确简介。",
            category: .summaryAndGrouping,
            isReadOnly: true
        ),
        MCPToolCatalogItem(
            name: "update_skill_summaries",
            title: "批量写回 AI 中文简介",
            summary: "将生成的中文简介批量写入 vault-manifest.json 并对齐基准哈希，不改原始文件。",
            category: .summaryAndGrouping,
            isReadOnly: false
        ),
        MCPToolCatalogItem(
            name: "list_skills_for_grouping",
            title: "读取智能分组数据",
            summary: "返回全部 Skill 简介、Token 估算与已有场景预设，辅助规划工作场景分组。",
            category: .summaryAndGrouping,
            isReadOnly: true
        ),
        MCPToolCatalogItem(
            name: "upsert_skill_profiles",
            title: "批量创建或更新场景预设",
            summary: "将分组结果写入场景预设（profiles），不修改 Skill 标签与原始目录。",
            category: .summaryAndGrouping,
            isReadOnly: false
        ),
    ]

    let vaultService: VaultService

    init(vaultService: VaultService) {
        self.vaultService = vaultService
    }

    init(vaultRootURL: URL) {
        self.vaultService = VaultService(vaultRootURL: vaultRootURL)
    }

    static func resolveVaultRootURL(
        arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment,
        userDefaults: UserDefaults = .standard
    ) -> URL {
        if let cliPath = parseVaultArgument(from: arguments) {
            return expandDirectoryURL(cliPath)
        }
        if let envPath = trimmedNonEmpty(environment["SKILL_MANAGER_VAULT"]) {
            return expandDirectoryURL(envPath)
        }
        if let stored = trimmedNonEmpty(userDefaults.string(forKey: "vaultRootPath")) {
            return expandDirectoryURL(stored)
        }
        if Bundle.main.bundleIdentifier != "com.a.SkillManager",
           let appDefaults = UserDefaults(suiteName: "com.a.SkillManager"),
           let stored = trimmedNonEmpty(appDefaults.string(forKey: "vaultRootPath")) {
            return expandDirectoryURL(stored)
        }
        return expandDirectoryURL("~/.skill-vault")
    }

    static func runCLI(arguments: [String]) -> Int32 {
        let vaultURL = resolveVaultRootURL(arguments: arguments)
        let server = SkillManagerMCPServer(vaultRootURL: vaultURL)
        return server.runStdio()
    }

    func runStdio(
        input: FileHandle = .standardInput,
        output: FileHandle = .standardOutput
    ) -> Int32 {
        var buffer = Data()
        let newline = UInt8(ascii: "\n")

        while true {
            let chunk = input.availableData
            if chunk.isEmpty {
                break
            }
            buffer.append(chunk)
            while let newlineIndex = buffer.firstIndex(of: newline) {
                let lineData = Data(buffer[..<newlineIndex])
                buffer.removeSubrange(...newlineIndex)
                processLineAndWrite(lineData, to: output)
            }
        }

        if !buffer.isEmpty {
            processLineAndWrite(buffer, to: output)
        }
        return 0
    }

    func handleRequestLine(_ lineData: Data) -> Data? {
        guard let rawText = String(data: lineData, encoding: .utf8) else {
            return encodeJSON(jsonRPCError(id: NSNull(), code: -32700, message: "无效的 UTF-8 编码"))
        }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) else {
            return encodeJSON(jsonRPCError(id: NSNull(), code: -32700, message: "JSON 解析失败"))
        }
        guard let request = parsed as? [String: Any] else {
            return encodeJSON(jsonRPCError(id: NSNull(), code: -32600, message: "请求根节点必须是 JSON 对象"))
        }
        guard let response = handleMessage(request) else {
            return nil
        }
        return encodeJSON(response)
    }

    func handleMessage(_ request: [String: Any]) -> [String: Any]? {
        let requestID = request["id"]
        guard let method = request["method"] as? String, !method.isEmpty else {
            guard let requestID else { return nil }
            return jsonRPCError(id: requestID, code: -32600, message: "缺少有效的 method 字段")
        }

        if requestID == nil || method.hasPrefix("notifications/") {
            return nil
        }
        let id = requestID!
        let params = request["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let clientVersion = Self.trimmedNonEmpty(params["protocolVersion"] as? String)
            let version = clientVersion ?? Self.defaultProtocolVersion
            return jsonRPCResult(id: id, result: [
                "protocolVersion": version,
                "capabilities": [
                    "tools": [:],
                ],
                "serverInfo": [
                    "name": Self.serverName,
                    "version": Self.serverVersion,
                ],
            ])

        case "ping":
            return jsonRPCResult(id: id, result: [:])

        case "tools/list":
            return jsonRPCResult(id: id, result: [
                "tools": Self.toolDefinitions(),
            ])

        case "tools/call":
            return handleToolsCall(id: id, params: params)

        default:
            return jsonRPCError(id: id, code: -32601, message: "不支持的方法：\(method)")
        }
    }

    private func handleToolsCall(id: Any, params: [String: Any]) -> [String: Any] {
        guard let toolName = Self.trimmedNonEmpty(params["name"] as? String) else {
            return jsonRPCError(id: id, code: -32602, message: "缺少工具名称 name")
        }
        let arguments = params["arguments"] as? [String: Any] ?? [:]

        switch toolName {
        case "list_targets":
            return jsonRPCResult(id: id, result: callListTargets(arguments: arguments))
        case "list_skills":
            return jsonRPCResult(id: id, result: callListSkills(arguments: arguments))
        case "set_target_skills":
            return jsonRPCResult(id: id, result: callSetTargetSkills(arguments: arguments))
        case "clear_target_skills":
            return jsonRPCResult(id: id, result: callClearTargetSkills(arguments: arguments))
        case "apply_profile":
            return jsonRPCResult(id: id, result: callApplyProfile(arguments: arguments))
        case "add_skill":
            return jsonRPCResult(id: id, result: callAddSkill(arguments: arguments))
        case "delete_skill":
            return jsonRPCResult(id: id, result: callDeleteSkill(arguments: arguments))
        case "update_skill_profiles":
            return jsonRPCResult(id: id, result: callUpdateSkillProfiles(arguments: arguments))
        case "list_skills_needing_summary":
            return jsonRPCResult(id: id, result: callListSkillsNeedingSummary(arguments: arguments))
        case "get_skill_markdown":
            return jsonRPCResult(id: id, result: callGetSkillMarkdown(arguments: arguments))
        case "update_skill_summaries":
            return jsonRPCResult(id: id, result: callUpdateSkillSummaries(arguments: arguments))
        case "list_skills_for_grouping":
            return jsonRPCResult(id: id, result: callListSkillsForGrouping())
        case "upsert_skill_profiles":
            return jsonRPCResult(id: id, result: callUpsertSkillProfiles(arguments: arguments))
        default:
            return jsonRPCError(id: id, code: -32602, message: "未知工具：\(toolName)")
        }
    }

    private func callListTargets(arguments: [String: Any]) -> [String: Any] {
        let typeFilter: TargetType?
        if let rawType = Self.trimmedNonEmpty(arguments["type"] as? String) {
            guard let parsed = TargetType(rawValue: rawType) else {
                return toolError("不支持的 type：\(rawType)。可选值：global、project")
            }
            typeFilter = parsed
        } else {
            typeFilter = nil
        }

        let synced: ScanResult
        do {
            synced = try loadSyncedScan()
        } catch {
            return toolError("扫描中心库与目标状态失败：\(error.localizedDescription)")
        }

        let manifest = synced.manifest
        let unmanagedByTarget = Dictionary(grouping: synced.discoveries, by: \.sourceTargetID)
        let filteredTargets = manifest.scanTargets.filter { target in
            guard let typeFilter else { return true }
            return target.type == typeFilter
        }

        let targetPayloads: [[String: Any]] = filteredTargets.map { target in
            let mountedSkills = manifest.skills.values
                .filter { $0.mountedTargets.contains(target.id) }
                .sorted { $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending }
            let totalTokens = mountedSkills.reduce(0) { $0 + $1.estimatedTokens }
            let unmanagedFolders = (unmanagedByTarget[target.id] ?? [])
                .map(\.folderName)
                .sorted()
            var isDir: ObjCBool = false
            let dirExists = FileManager.default.fileExists(atPath: target.expandedURL.path, isDirectory: &isDir) && isDir.boolValue

            return [
                "target_id": target.id,
                "name": target.name,
                "path": target.path,
                "type": target.type.rawValue,
                "directory_exists": dirExists,
                "mounted_count": mountedSkills.count,
                "mounted_skill_ids": mountedSkills.map(\.id),
                "total_estimated_tokens": totalTokens,
                "unmanaged_count": unmanagedFolders.count,
                "unmanaged_folders": unmanagedFolders,
            ]
        }

        let profilesPayload: [[String: Any]] = manifest.profiles.map { profile in
            [
                "profile_id": profile.id,
                "name": profile.name,
                "target_id": profile.targetID,
                "skill_ids": profile.skillIDs,
                "skill_count": profile.skillIDs.count,
            ]
        }

        return toolJSONResult([
            "vault_root": vaultService.vaultRootURL.path,
            "target_count": targetPayloads.count,
            "targets": targetPayloads,
            "profiles": profilesPayload,
        ])
    }

    private func callListSkills(arguments: [String: Any]) -> [String: Any] {
        let query = Self.trimmedNonEmpty(arguments["query"] as? String)?.lowercased()
        let tagFilter = Self.trimmedNonEmpty(arguments["tag"] as? String)?.lowercased()
        let targetFilter = Self.trimmedNonEmpty(arguments["target_id"] as? String)
        let onlyMounted = (arguments["only_mounted"] as? Bool) ?? false

        let synced: ScanResult
        do {
            synced = try loadSyncedScan()
        } catch {
            return toolError("扫描中心库与目标状态失败：\(error.localizedDescription)")
        }

        let manifest = synced.manifest
        if let targetFilter, !manifest.scanTargets.contains(where: { $0.id == targetFilter }) {
            return toolError("找不到挂载目标：\(targetFilter)")
        }

        let sortedSkills = manifest.skills.values.sorted {
            $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending
        }

        let matched = sortedSkills.filter { skill in
            if onlyMounted && skill.mountedTargets.isEmpty {
                return false
            }
            if let targetFilter, !skill.mountedTargets.contains(targetFilter) {
                return false
            }
            if let tagFilter, !skill.tags.contains(where: { $0.lowercased() == tagFilter }) {
                return false
            }
            if let query {
                let haystacks = [
                    skill.id,
                    skill.folderName,
                    skill.nativeName,
                    skill.nativeDescription,
                    skill.userSummary ?? "",
                    skill.aiSummary ?? "",
                    skill.userNotes ?? "",
                ] + skill.tags
                let found = haystacks.contains { $0.lowercased().contains(query) }
                if !found {
                    return false
                }
            }
            return true
        }

        let skillsPayload: [[String: Any]] = matched.map { skill in
            [
                "skill_id": skill.id,
                "folder_name": skill.folderName,
                "native_name": skill.nativeName,
                "effective_summary": skill.effectiveSummary,
                "summary_source": skill.summarySource.rawValue,
                "tags": skill.tags,
                "estimated_tokens": skill.estimatedTokens,
                "mounted_targets": skill.mountedTargets,
                "is_stale": skill.isSummaryStale,
            ]
        }

        return toolJSONResult([
            "vault_root": vaultService.vaultRootURL.path,
            "total_skills": manifest.skills.count,
            "matched_count": skillsPayload.count,
            "skills": skillsPayload,
        ])
    }

    private func callSetTargetSkills(arguments: [String: Any]) -> [String: Any] {
        guard let targetID = Self.trimmedNonEmpty(arguments["target_id"] as? String) else {
            return toolError("缺少必填参数 target_id")
        }
        guard let rawSkillIDs = arguments["skill_ids"] as? [String] else {
            return toolError("缺少有效的 skill_ids 字符串数组")
        }
        let rawMode = Self.trimmedNonEmpty(arguments["mode"] as? String) ?? "exact"
        guard rawMode == "exact" || rawMode == "add" || rawMode == "remove" else {
            return toolError("不支持的 mode：\(rawMode)。可选值：exact、add、remove")
        }
        let dryRun = (arguments["dry_run"] as? Bool) ?? false

        let synced: ScanResult
        do {
            synced = try loadSyncedScan()
        } catch {
            return toolError("扫描中心库与目标状态失败：\(error.localizedDescription)")
        }

        var manifest = synced.manifest
        guard let target = manifest.scanTargets.first(where: { $0.id == targetID }) else {
            return toolError("找不到挂载目标：\(targetID)")
        }

        let requested = Array(
            Set(rawSkillIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        ).sorted()

        let mountedSkills = manifest.skills.values
            .filter { $0.mountedTargets.contains(targetID) }
            .sorted { $0.id < $1.id }
        let mountedIDs = Set(mountedSkills.map(\.id))

        var validRequested: [String] = []
        var missingSkillIDs: [String] = []
        for skillID in requested {
            if manifest.skills[skillID] != nil {
                validRequested.append(skillID)
            } else {
                missingSkillIDs.append(skillID)
            }
        }
        let validRequestedSet = Set(validRequested)

        let toMount: [String]
        let toUnmount: [String]
        let unchanged: [String]
        let projectedIDs: Set<String>

        switch rawMode {
        case "exact":
            toUnmount = mountedSkills.map(\.id).filter { !validRequestedSet.contains($0) }.sorted()
            toMount = validRequested.filter { !mountedIDs.contains($0) }.sorted()
            unchanged = validRequested.filter { mountedIDs.contains($0) }.sorted()
            projectedIDs = validRequestedSet
        case "add":
            toUnmount = []
            toMount = validRequested.filter { !mountedIDs.contains($0) }.sorted()
            unchanged = validRequested.filter { mountedIDs.contains($0) }.sorted()
            projectedIDs = mountedIDs.union(toMount)
        default:
            toUnmount = validRequested.filter { mountedIDs.contains($0) }.sorted()
            toMount = []
            unchanged = mountedSkills.map(\.id).filter { !validRequestedSet.contains($0) }.sorted()
            projectedIDs = mountedIDs.subtracting(toUnmount)
        }

        let currentTokens = mountedSkills.reduce(0) { $0 + $1.estimatedTokens }
        let projectedSkills = projectedIDs.compactMap { manifest.skills[$0] }
        let projectedTokens = projectedSkills.reduce(0) { $0 + $1.estimatedTokens }
        let duplicateConflicts = Self.duplicateNativeNames(in: projectedSkills)

        if dryRun {
            return toolJSONResult([
                "target_id": target.id,
                "target_name": target.name,
                "mode": rawMode,
                "dry_run": true,
                "has_changes": !toMount.isEmpty || !toUnmount.isEmpty,
                "to_mount": toMount,
                "to_unmount": toUnmount,
                "unchanged": unchanged,
                "missing_skill_ids": missingSkillIDs,
                "duplicate_native_name_conflicts": duplicateConflicts,
                "current_tokens": currentTokens,
                "projected_tokens": projectedTokens,
                "token_delta": projectedTokens - currentTokens,
            ])
        }

        var unmounted: [String] = []
        var mounted: [String] = []
        var failures: [[String: Any]] = []

        for skillID in toUnmount {
            do {
                try vaultService.unmount(skillID: skillID, from: target.id, in: &manifest)
                unmounted.append(skillID)
            } catch {
                failures.append([
                    "skill_id": skillID,
                    "action": "unmount",
                    "reason": error.localizedDescription,
                ])
            }
        }
        for skillID in toMount {
            do {
                try vaultService.mount(skillID: skillID, to: target.id, in: &manifest)
                mounted.append(skillID)
            } catch {
                failures.append([
                    "skill_id": skillID,
                    "action": "mount",
                    "reason": error.localizedDescription,
                ])
            }
        }

        let finalMounted = manifest.skills.values
            .filter { $0.mountedTargets.contains(target.id) }
            .sorted { $0.id < $1.id }
        let finalTokens = finalMounted.reduce(0) { $0 + $1.estimatedTokens }

        return toolJSONResult([
            "target_id": target.id,
            "target_name": target.name,
            "mode": rawMode,
            "dry_run": false,
            "mounted": mounted,
            "unmounted": unmounted,
            "unchanged": unchanged,
            "missing_skill_ids": missingSkillIDs,
            "duplicate_native_name_conflicts": duplicateConflicts,
            "failures": failures,
            "is_fully_succeeded": failures.isEmpty,
            "current_tokens": currentTokens,
            "final_tokens": finalTokens,
            "token_delta": finalTokens - currentTokens,
            "final_mounted_skill_ids": finalMounted.map(\.id),
        ])
    }

    private func callClearTargetSkills(arguments: [String: Any]) -> [String: Any] {
        guard let targetID = Self.trimmedNonEmpty(arguments["target_id"] as? String) else {
            return toolError("缺少必填参数 target_id")
        }
        let dryRun = (arguments["dry_run"] as? Bool) ?? false

        let synced: ScanResult
        do {
            synced = try loadSyncedScan()
        } catch {
            return toolError("扫描中心库与目标状态失败：\(error.localizedDescription)")
        }

        var manifest = synced.manifest
        guard let target = manifest.scanTargets.first(where: { $0.id == targetID }) else {
            return toolError("找不到挂载目标：\(targetID)")
        }

        let mountedSkills = manifest.skills.values
            .filter { $0.mountedTargets.contains(targetID) }
            .sorted { $0.id < $1.id }
        let currentTokens = mountedSkills.reduce(0) { $0 + $1.estimatedTokens }

        let skippedUnmanaged: [[String: Any]] = synced.discoveries
            .filter { $0.sourceTargetID == targetID }
            .sorted { $0.folderName < $1.folderName }
            .map { discovery in
                [
                    "folder_name": discovery.folderName,
                    "path": discovery.discoveredPath,
                    "reason": "未纳管的本地目录，出于防误删保护已跳过",
                ]
            }

        if dryRun {
            return toolJSONResult([
                "target_id": target.id,
                "target_name": target.name,
                "dry_run": true,
                "to_unmount": mountedSkills.map(\.id),
                "to_unmount_count": mountedSkills.count,
                "tokens_to_release": currentTokens,
                "skipped_unmanaged": skippedUnmanaged,
            ])
        }

        var unmounted: [String] = []
        var releasedTokens = 0
        var failures: [[String: Any]] = []

        for skill in mountedSkills {
            do {
                try vaultService.unmount(skillID: skill.id, from: target.id, in: &manifest)
                unmounted.append(skill.id)
                releasedTokens += skill.estimatedTokens
            } catch {
                failures.append([
                    "skill_id": skill.id,
                    "action": "unmount",
                    "reason": error.localizedDescription,
                ])
            }
        }

        let remainingMounted = manifest.skills.values
            .filter { $0.mountedTargets.contains(target.id) }
            .sorted { $0.id < $1.id }

        return toolJSONResult([
            "target_id": target.id,
            "target_name": target.name,
            "dry_run": false,
            "unmounted": unmounted,
            "unmounted_count": unmounted.count,
            "released_tokens": releasedTokens,
            "remaining_mounted_skill_ids": remainingMounted.map(\.id),
            "skipped_unmanaged": skippedUnmanaged,
            "failures": failures,
            "is_fully_succeeded": failures.isEmpty,
        ])
    }

    private func callApplyProfile(arguments: [String: Any]) -> [String: Any] {
        guard let rawProfileKey = Self.trimmedNonEmpty(arguments["profile_id"] as? String) else {
            return toolError("缺少必填参数 profile_id")
        }
        let targetIDOverride = Self.trimmedNonEmpty(arguments["target_id"] as? String)
        let rawMode = Self.trimmedNonEmpty(arguments["mode"] as? String) ?? "exact"
        guard let mode = ProfileApplyMode(rawValue: rawMode) else {
            return toolError("不支持的 mode：\(rawMode)。可选值：exact、additive")
        }
        let dryRun = (arguments["dry_run"] as? Bool) ?? false

        let synced: ScanResult
        do {
            synced = try loadSyncedScan()
        } catch {
            return toolError("扫描中心库与目标状态失败：\(error.localizedDescription)")
        }

        var manifest = synced.manifest
        let resolvedProfile: SkillProfile
        if let byID = manifest.profiles.first(where: { $0.id == rawProfileKey }) {
            resolvedProfile = byID
        } else {
            let nameMatches = manifest.profiles.filter { $0.name == rawProfileKey }
            if nameMatches.count == 1, let only = nameMatches.first {
                resolvedProfile = only
            } else if nameMatches.count > 1 {
                return toolError("存在多个同名预设「\(rawProfileKey)」，请改用准确的 profile_id")
            } else {
                return toolError("找不到场景预设：\(rawProfileKey)")
            }
        }

        if dryRun {
            do {
                let plan = try vaultService.planProfileApply(
                    profileID: resolvedProfile.id,
                    mode: mode,
                    targetID: targetIDOverride,
                    in: manifest
                )
                return toolJSONResult([
                    "profile_id": plan.profileID,
                    "profile_name": plan.profileName,
                    "target_id": plan.targetID,
                    "target_name": plan.targetName,
                    "mode": plan.mode.rawValue,
                    "dry_run": true,
                    "has_changes": plan.hasChanges,
                    "to_mount": plan.toMountSkillIDs,
                    "to_unmount": plan.toUnmountSkillIDs,
                    "unchanged": plan.unchangedSkillIDs,
                    "missing_skill_ids": plan.missingSkillIDs,
                    "duplicate_native_name_conflicts": plan.duplicateNativeNameConflicts,
                    "current_tokens": plan.currentTokens,
                    "projected_tokens": plan.projectedTokens,
                    "token_delta": plan.tokenDelta,
                ])
            } catch {
                return toolError("计算场景预设应用计划失败：\(error.localizedDescription)")
            }
        }

        do {
            let outcome = try vaultService.applyProfile(
                profileID: resolvedProfile.id,
                mode: mode,
                targetID: targetIDOverride,
                in: &manifest
            )
            let finalMounted = manifest.skills.values
                .filter { $0.mountedTargets.contains(outcome.plan.targetID) }
                .sorted { $0.id < $1.id }
            let finalTokens = finalMounted.reduce(0) { $0 + $1.estimatedTokens }

            return toolJSONResult([
                "profile_id": outcome.plan.profileID,
                "profile_name": outcome.plan.profileName,
                "target_id": outcome.plan.targetID,
                "target_name": outcome.plan.targetName,
                "mode": outcome.plan.mode.rawValue,
                "dry_run": false,
                "mounted": outcome.mountedSkillIDs,
                "unmounted": outcome.unmountedSkillIDs,
                "unchanged": outcome.plan.unchangedSkillIDs,
                "missing_skill_ids": outcome.plan.missingSkillIDs,
                "duplicate_native_name_conflicts": outcome.plan.duplicateNativeNameConflicts,
                "failures": outcome.failures.map { failure in
                    [
                        "skill_id": failure.skillID,
                        "action": failure.action,
                        "reason": failure.reason,
                    ]
                },
                "is_fully_succeeded": outcome.isFullySucceeded,
                "current_tokens": outcome.plan.currentTokens,
                "final_tokens": finalTokens,
                "token_delta": finalTokens - outcome.plan.currentTokens,
                "final_mounted_skill_ids": finalMounted.map(\.id),
            ])
        } catch {
            return toolError("应用场景预设失败：\(error.localizedDescription)")
        }
    }

    private func callAddSkill(arguments: [String: Any]) -> [String: Any] {
        let rawSourcePath = Self.trimmedNonEmpty(arguments["source_path"] as? String)
        let discoveryFolderName = Self.trimmedNonEmpty(arguments["discovery_folder_name"] as? String)
        let sourceTargetIDFilter = Self.trimmedNonEmpty(arguments["source_target_id"] as? String)
        let requestedFolderName = Self.trimmedNonEmpty(arguments["folder_name"] as? String)
        let rawAISummary = Self.trimmedNonEmpty(arguments["ai_summary"] as? String)
        let rawProfileNames = arguments["profile_names"] as? [String] ?? []
        let rawMountTargetIDs = arguments["mount_target_ids"] as? [String] ?? []

        guard rawSourcePath != nil || discoveryFolderName != nil else {
            return toolError("请提供 source_path（本地 Skill 目录路径）或 discovery_folder_name（已发现的野生目录名）")
        }

        let synced: ScanResult
        do {
            synced = try loadSyncedScan()
        } catch {
            return toolError("扫描中心库与目标状态失败：\(error.localizedDescription)")
        }

        var manifest = synced.manifest
        let resolvedSourceURL: URL
        let resolvedSourceTargetID: String?

        if let rawSourcePath {
            resolvedSourceURL = Self.expandDirectoryURL(rawSourcePath)
            let standardizedSource = resolvedSourceURL.resolvingSymlinksInPath().standardizedFileURL.path
            resolvedSourceTargetID = sourceTargetIDFilter ?? synced.discoveries.first(where: { discovery in
                URL(fileURLWithPath: discovery.discoveredPath, isDirectory: true)
                    .resolvingSymlinksInPath()
                    .standardizedFileURL.path == standardizedSource
            })?.sourceTargetID
        } else if let discoveryFolderName {
            let matches = synced.discoveries.filter { discovery in
                guard discovery.folderName == discoveryFolderName else { return false }
                if let sourceTargetIDFilter {
                    return discovery.sourceTargetID == sourceTargetIDFilter
                }
                return true
            }
            if matches.isEmpty {
                return toolError("未在待纳管发现列表中找到目录「\(discoveryFolderName)」，可改传 source_path 直接导入")
            }
            if matches.count > 1 {
                let candidates = matches.map { "\($0.sourceTargetID ?? "unknown"): \($0.discoveredPath)" }
                    .joined(separator: "; ")
                return toolError("找到多个同名待纳管目录「\(discoveryFolderName)」，请通过 source_target_id 或 source_path 指定具体来源：\(candidates)")
            }
            let chosen = matches[0]
            resolvedSourceURL = URL(fileURLWithPath: chosen.discoveredPath, isDirectory: true)
            resolvedSourceTargetID = chosen.sourceTargetID
        } else {
            return toolError("缺少有效来源路径")
        }

        var importedSkill: SkillItem
        do {
            importedSkill = try vaultService.importSkill(
                from: resolvedSourceURL,
                folderName: requestedFolderName,
                sourceTargetID: resolvedSourceTargetID,
                in: &manifest
            )
        } catch {
            return toolError("导入 Skill 失败：\(error.localizedDescription)")
        }

        var appliedSummary: String?
        if let rawAISummary {
            let sanitized = SummaryPromptBuilder.sanitizeSummary(rawAISummary)
            if !sanitized.isEmpty {
                importedSkill.aiSummary = sanitized
                if let currentHash = importedSkill.currentSkillMarkdownHash ?? safeMarkdownHash(for: importedSkill) {
                    importedSkill.summaryBasedOnHash = currentHash
                }
                importedSkill.updatedAt = Date()
                manifest.skills[importedSkill.id] = importedSkill
                do {
                    try vaultService.saveManifest(manifest)
                } catch {
                    return toolError("Skill 已入库，但保存简介失败：\(error.localizedDescription)")
                }
                appliedSummary = sanitized
            }
        }

        var profileUpdatePayload: [String: Any]?
        if !rawProfileNames.isEmpty {
            do {
                let outcome = try vaultService.updateProfileMemberships(
                    skillID: importedSkill.id,
                    addToProfiles: rawProfileNames,
                    removeFromProfiles: [],
                    in: &manifest
                )
                profileUpdatePayload = [
                    "added_profiles": outcome.addedProfileNames,
                    "created_profiles": outcome.createdProfileNames,
                    "unchanged_profiles": outcome.unchangedProfileNames,
                ]
            } catch {
                return toolError("Skill 已入库，但更新场景归属失败：\(error.localizedDescription)")
            }
        }

        var mountedToTargets: [String] = []
        var mountFailures: [[String: Any]] = []
        let uniqueMountTargets = Array(
            Set(rawMountTargetIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        ).sorted()
        for targetID in uniqueMountTargets {
            do {
                try vaultService.mount(skillID: importedSkill.id, to: targetID, in: &manifest)
                mountedToTargets.append(targetID)
            } catch {
                mountFailures.append([
                    "target_id": targetID,
                    "reason": error.localizedDescription,
                ])
            }
        }

        let finalSkill = manifest.skills[importedSkill.id] ?? importedSkill
        let needsSummary = Self.trimmed(finalSkill.userSummary).isEmpty && Self.trimmed(finalSkill.aiSummary).isEmpty
        let assignedProfiles = manifest.profiles
            .filter { $0.skillIDs.contains(finalSkill.id) }
            .map(\.name)
            .sorted()
        let needsProfileAssignment = assignedProfiles.isEmpty

        let existingProfiles: [[String: Any]] = manifest.profiles.map { profile in
            [
                "id": profile.id,
                "name": profile.name,
                "target_id": profile.targetID,
                "skill_count": profile.skillIDs.count,
                "skill_ids": profile.skillIDs,
            ]
        }

        var nextSteps: [String] = []
        if needsSummary {
            nextSteps.append("请阅读下方 markdown 字段，用一句不超过 \(SummaryPromptBuilder.maxSummaryCharacters) 字的简体中文总结该 Skill，并调用 update_skill_summaries 写回。")
        }
        if needsProfileAssignment {
            nextSteps.append("根据简介与 existing_profiles，调用 update_skill_profiles 将 \(finalSkill.id) 增量加入最匹配的已有场景（必要时传新场景名自动创建），不要覆盖其他 Skill 的分组。")
        }

        var payload: [String: Any] = [
            "skill_id": finalSkill.id,
            "folder_name": finalSkill.folderName,
            "native_name": finalSkill.nativeName,
            "native_description": finalSkill.nativeDescription,
            "estimated_tokens": finalSkill.estimatedTokens,
            "mounted_targets": finalSkill.mountedTargets,
            "newly_mounted_targets": mountedToTargets,
            "mount_failures": mountFailures,
            "needs_summary": needsSummary,
            "needs_profile_assignment": needsProfileAssignment,
            "assigned_profiles": assignedProfiles,
            "existing_profiles": existingProfiles,
            "recommended_next_steps": nextSteps,
        ]
        if let appliedSummary {
            payload["ai_summary"] = appliedSummary
        }
        if let profileUpdatePayload {
            payload["profile_update"] = profileUpdatePayload
        }
        if needsSummary || needsProfileAssignment {
            let fullMarkdown = finalSkill.rawSkillMarkdown ?? ""
            let truncated = fullMarkdown.count > Self.defaultMaxMarkdownChars
            payload["markdown_truncated"] = truncated
            payload["markdown"] = truncated ? String(fullMarkdown.prefix(Self.defaultMaxMarkdownChars)) : fullMarkdown
            if let hash = finalSkill.currentSkillMarkdownHash {
                payload["current_skill_md_hash"] = hash
            }
        }
        return toolJSONResult(payload)
    }

    private func callDeleteSkill(arguments: [String: Any]) -> [String: Any] {
        guard let skillID = Self.trimmedNonEmpty(arguments["skill_id"] as? String) else {
            return toolError("缺少必填参数 skill_id")
        }
        let unmountTargets = (arguments["unmount_targets"] as? Bool) ?? true
        let trashDriftedTargets = (arguments["trash_drifted_targets"] as? Bool) ?? false
        let dryRun = (arguments["dry_run"] as? Bool) ?? false

        let synced: ScanResult
        do {
            synced = try loadSyncedScan()
        } catch {
            return toolError("扫描中心库与目标状态失败：\(error.localizedDescription)")
        }

        var manifest = synced.manifest
        let plan: DeleteSkillPlan
        do {
            plan = try vaultService.planDeleteSkill(skillID: skillID, in: manifest)
        } catch {
            return toolError("检查待删除 Skill 失败：\(error.localizedDescription)")
        }

        if dryRun {
            return toolJSONResult([
                "skill_id": plan.skillID,
                "folder_name": plan.folderName,
                "dry_run": true,
                "unmount_targets": unmountTargets,
                "trash_drifted_targets": trashDriftedTargets,
                "mounted_targets": plan.mountedTargetIDs,
                "drifted_targets": plan.driftedTargetIDs,
                "blocked_by_drift": unmountTargets && plan.hasDriftedTargets && !trashDriftedTargets,
                "affected_profiles": plan.affectedProfileNames,
                "profiles_to_delete_if_empty": plan.profilesToDeleteIfEmptyNames,
            ])
        }

        do {
            let outcome = try vaultService.deleteSkill(
                skillID: skillID,
                unmountTargets: unmountTargets,
                trashDriftedTargets: trashDriftedTargets,
                in: &manifest
            )
            return toolJSONResult([
                "skill_id": outcome.skillID,
                "folder_name": outcome.folderName,
                "dry_run": false,
                "trashed_vault_path": outcome.trashedVaultURL.path,
                "unmounted_targets": outcome.unmountedTargetIDs,
                "trashed_drifted_targets": outcome.trashedDriftedTargetIDs,
                "skipped_targets": outcome.skippedTargetIDs,
                "updated_profiles": outcome.profilePrune.updatedProfileNames,
                "removed_empty_profiles": outcome.profilePrune.removedEmptyProfileNames,
            ])
        } catch {
            return toolError("删除 Skill 失败：\(error.localizedDescription)")
        }
    }

    private func callUpdateSkillProfiles(arguments: [String: Any]) -> [String: Any] {
        guard let skillID = Self.trimmedNonEmpty(arguments["skill_id"] as? String) else {
            return toolError("缺少必填参数 skill_id")
        }
        let addToProfiles = arguments["add_to_profiles"] as? [String] ?? []
        let removeFromProfiles = arguments["remove_from_profiles"] as? [String] ?? []
        guard !addToProfiles.isEmpty || !removeFromProfiles.isEmpty else {
            return toolError("请至少提供 add_to_profiles 或 remove_from_profiles 中的一项")
        }

        var manifest: VaultManifest
        do {
            manifest = try vaultService.loadManifest()
        } catch {
            return toolError("读取中心库清单失败：\(error.localizedDescription)")
        }

        do {
            let outcome = try vaultService.updateProfileMemberships(
                skillID: skillID,
                addToProfiles: addToProfiles,
                removeFromProfiles: removeFromProfiles,
                in: &manifest
            )
            let currentProfiles = manifest.profiles
                .filter { $0.skillIDs.contains(skillID) }
                .map(\.name)
                .sorted()
            return toolJSONResult([
                "skill_id": outcome.skillID,
                "has_changes": outcome.hasChanges,
                "added_profiles": outcome.addedProfileNames,
                "created_profiles": outcome.createdProfileNames,
                "removed_profiles": outcome.removedProfileNames,
                "removed_empty_profiles": outcome.removedEmptyProfileNames,
                "unchanged_profiles": outcome.unchangedProfileNames,
                "current_profiles": currentProfiles,
            ])
        } catch {
            return toolError("更新 Skill 所属场景失败：\(error.localizedDescription)")
        }
    }

    private func callListSkillsNeedingSummary(arguments: [String: Any]) -> [String: Any] {
        let rawScope = Self.trimmedNonEmpty(arguments["scope"] as? String) ?? "missing_only"
        guard let scope = parseScope(rawScope) else {
            return toolError("不支持的 scope：\(rawScope)。可选值：missing_only、missing_and_stale、all_non_manual")
        }

        let manifest: VaultManifest
        do {
            manifest = try vaultService.loadManifest()
        } catch {
            return toolError("读取中心库清单失败：\(error.localizedDescription)")
        }

        var candidates: [[String: Any]] = []
        let sortedSkills = manifest.skills.values.sorted {
            $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending
        }

        for skill in sortedSkills {
            let manual = Self.trimmed(skill.userSummary)
            guard manual.isEmpty else { continue }

            let currentHash = safeMarkdownHash(for: skill)
            let aiSummary = Self.trimmed(skill.aiSummary)
            let hasAI = !aiSummary.isEmpty
            let basedOn = Self.trimmed(skill.summaryBasedOnHash)
            let isStale = hasAI && !basedOn.isEmpty && currentHash != nil && basedOn != currentHash

            let included: Bool
            switch scope {
            case .missingOnly:
                included = !hasAI
            case .missingAndStale:
                included = !hasAI || isStale
            case .allNonManual:
                included = true
            }
            guard included else { continue }

            var entry: [String: Any] = [
                "skill_id": skill.id,
                "folder_name": skill.folderName,
                "native_name": skill.nativeName,
                "native_description": skill.nativeDescription,
                "is_stale": isStale,
                "has_skill_markdown": currentHash != nil,
            ]
            if hasAI {
                entry["current_ai_summary"] = aiSummary
            }
            if let currentHash {
                entry["current_skill_md_hash"] = currentHash
            }
            candidates.append(entry)
        }

        return toolJSONResult([
            "scope": rawScope,
            "vault_root": vaultService.vaultRootURL.path,
            "total_skills": manifest.skills.count,
            "candidate_count": candidates.count,
            "skills": candidates,
        ])
    }

    private func callGetSkillMarkdown(arguments: [String: Any]) -> [String: Any] {
        guard let skillID = Self.trimmedNonEmpty(arguments["skill_id"] as? String) else {
            return toolError("缺少必填参数 skill_id")
        }

        let requestedMax = (arguments["max_chars"] as? Int) ?? Self.defaultMaxMarkdownChars
        let maxChars = min(max(requestedMax, 1), Self.maxAllowedMarkdownChars)

        let manifest: VaultManifest
        do {
            manifest = try vaultService.loadManifest()
        } catch {
            return toolError("读取中心库清单失败：\(error.localizedDescription)")
        }

        guard let skill = manifest.skills[skillID] else {
            return toolError("清单中找不到 skill_id：\(skillID)")
        }

        let folderName: String
        do {
            folderName = try SkillHashing.validateFolderName(skill.folderName)
        } catch {
            return toolError("Skill 目录名不合法：\(error.localizedDescription)")
        }

        let skillDir = vaultService.vaultRootURL.appendingPathComponent(folderName, isDirectory: true)
        let data: Data
        do {
            data = try SkillHashing.readSkillMarkdownData(in: skillDir)
        } catch {
            return toolError("读取 \(skillID) 的 SKILL.md 失败：\(error.localizedDescription)")
        }

        let fullText = String(decoding: data, as: UTF8.self)
        let truncated = fullText.count > maxChars
        let markdown = truncated ? String(fullText.prefix(maxChars)) : fullText
        let currentHash = SkillHashing.sha256Hex(of: data)

        var payload: [String: Any] = [
            "skill_id": skill.id,
            "folder_name": skill.folderName,
            "native_name": skill.nativeName,
            "native_description": skill.nativeDescription,
            "current_skill_md_hash": currentHash,
            "truncated": truncated,
            "markdown": markdown,
        ]
        if let ai = Self.trimmedNonEmpty(skill.aiSummary) {
            payload["current_ai_summary"] = ai
        }
        if let manual = Self.trimmedNonEmpty(skill.userSummary) {
            payload["user_summary"] = manual
        }
        return toolJSONResult(payload)
    }

    private func callUpdateSkillSummaries(arguments: [String: Any]) -> [String: Any] {
        guard let entries = parseSummaryEntries(from: arguments["summaries"]) else {
            return toolError("参数 summaries 格式无效，应为 [{\"skill_id\": \"...\", \"ai_summary\": \"...\"}] 或 {\"skill_id\": \"简介\"}")
        }
        guard !entries.isEmpty else {
            return toolError("summaries 不能为空")
        }
        let overwriteManual = (arguments["overwrite_manual"] as? Bool) ?? false

        var manifest: VaultManifest
        do {
            manifest = try vaultService.loadManifest()
        } catch {
            return toolError("读取中心库清单失败：\(error.localizedDescription)")
        }

        var updated: [[String: Any]] = []
        var skipped: [[String: Any]] = []
        var failed: [[String: Any]] = []
        let now = Date()

        for entry in entries {
            let skillID = entry.skillID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !skillID.isEmpty else {
                failed.append(["skill_id": "", "reason": "skill_id 不能为空"])
                continue
            }
            guard var skill = manifest.skills[skillID] else {
                failed.append(["skill_id": skillID, "reason": "清单中找不到该 Skill"])
                continue
            }
            let hasManual = !Self.trimmed(skill.userSummary).isEmpty
            if hasManual && !overwriteManual {
                skipped.append([
                    "skill_id": skillID,
                    "reason": "已有手写简介，默认跳过（如需覆盖请传 overwrite_manual: true）",
                ])
                continue
            }

            let sanitized = SummaryPromptBuilder.sanitizeSummary(entry.summary)
            guard !sanitized.isEmpty else {
                failed.append(["skill_id": skillID, "reason": "清洗后简介为空"])
                continue
            }

            if overwriteManual {
                skill.userSummary = nil
            }
            skill.aiSummary = sanitized
            if let currentHash = safeMarkdownHash(for: skill) {
                skill.summaryBasedOnHash = currentHash
            }
            skill.updatedAt = now
            manifest.skills[skillID] = skill
            updated.append([
                "skill_id": skillID,
                "ai_summary": sanitized,
            ])
        }

        if !updated.isEmpty {
            do {
                try vaultService.saveManifest(manifest)
            } catch {
                return toolError("保存 vault-manifest.json 失败：\(error.localizedDescription)")
            }
        }

        return toolJSONResult([
            "updated_count": updated.count,
            "skipped_count": skipped.count,
            "failed_count": failed.count,
            "updated": updated,
            "skipped": skipped,
            "failed": failed,
        ])
    }

    private func callListSkillsForGrouping() -> [String: Any] {
        let manifest: VaultManifest
        do {
            manifest = try vaultService.loadManifest()
        } catch {
            return toolError("读取中心库清单失败：\(error.localizedDescription)")
        }

        let sortedSkills = manifest.skills.values.sorted {
            $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending
        }
        var missingSummaryCount = 0
        let skillsPayload: [[String: Any]] = sortedSkills.map { skill in
            let hasSummary = !Self.trimmed(skill.userSummary).isEmpty || !Self.trimmed(skill.aiSummary).isEmpty
            if !hasSummary {
                missingSummaryCount += 1
            }
            return [
                "skill_id": skill.id,
                "folder_name": skill.folderName,
                "native_name": skill.nativeName,
                "effective_summary": skill.effectiveSummary,
                "summary_source": skill.summarySource.rawValue,
                "estimated_tokens": skill.estimatedTokens,
                "mounted_targets": skill.mountedTargets,
            ]
        }

        let existingProfiles: [[String: Any]] = manifest.profiles.map { profile in
            [
                "id": profile.id,
                "name": profile.name,
                "target_id": profile.targetID,
                "skill_ids": profile.skillIDs,
            ]
        }

        return toolJSONResult([
            "vault_root": vaultService.vaultRootURL.path,
            "total_skills": sortedSkills.count,
            "missing_summary_count": missingSummaryCount,
            "skills": skillsPayload,
            "existing_profiles": existingProfiles,
        ])
    }

    private func callUpsertSkillProfiles(arguments: [String: Any]) -> [String: Any] {
        guard let rawProfiles = arguments["profiles"] as? [[String: Any]], !rawProfiles.isEmpty else {
            return toolError("参数 profiles 必须是非空数组，每项包含 name 与 skill_ids")
        }
        let replaceUnmatched = (arguments["replace_unmatched_profiles"] as? Bool) ?? false

        var manifest: VaultManifest
        do {
            manifest = try vaultService.loadManifest()
        } catch {
            return toolError("读取中心库清单失败：\(error.localizedDescription)")
        }

        var created: [[String: Any]] = []
        var updated: [[String: Any]] = []
        var failed: [[String: Any]] = []
        var warnings: [String] = []
        var touchedIDs = Set<String>()
        var seenNames = Set<String>()

        for item in rawProfiles {
            let name = Self.trimmed(item["name"] as? String)
            guard !name.isEmpty else {
                failed.append(["name": "", "reason": "预设名称不能为空"])
                continue
            }
            guard seenNames.insert(name).inserted else {
                failed.append(["name": name, "reason": "请求中存在重复的场景预设名称"])
                continue
            }
            guard let rawSkillIDs = item["skill_ids"] as? [String] else {
                failed.append(["name": name, "reason": "缺少有效的 skill_ids 字符串数组"])
                continue
            }

            let targetID = Self.trimmed(item["target_id"] as? String)
            if !targetID.isEmpty, !manifest.scanTargets.contains(where: { $0.id == targetID }) {
                failed.append(["name": name, "reason": "找不到挂载目标：\(targetID)"])
                continue
            }

            var validSkillIDs: [String] = []
            var invalidSkillIDs: [String] = []
            for rawID in Set(rawSkillIDs).sorted() {
                let skillID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !skillID.isEmpty else { continue }
                if manifest.skills[skillID] != nil {
                    validSkillIDs.append(skillID)
                } else {
                    invalidSkillIDs.append(skillID)
                }
            }
            if !invalidSkillIDs.isEmpty {
                warnings.append("预设「\(name)」忽略了不存在的 skill_id：\(invalidSkillIDs.joined(separator: ", "))")
            }
            guard !validSkillIDs.isEmpty else {
                failed.append(["name": name, "reason": "没有匹配中心库的有效 skill_ids"])
                continue
            }

            if let existingIndex = manifest.profiles.firstIndex(where: { $0.name == name }) {
                manifest.profiles[existingIndex].skillIDs = validSkillIDs
                if item["target_id"] != nil {
                    manifest.profiles[existingIndex].targetID = targetID
                }
                let saved = manifest.profiles[existingIndex]
                touchedIDs.insert(saved.id)
                updated.append([
                    "id": saved.id,
                    "name": saved.name,
                    "target_id": saved.targetID,
                    "skill_count": saved.skillIDs.count,
                ])
            } else {
                let profile = SkillProfile(
                    id: "profile-\(UUID().uuidString.prefix(8).lowercased())",
                    name: name,
                    targetID: targetID,
                    skillIDs: validSkillIDs
                )
                manifest.profiles.append(profile)
                touchedIDs.insert(profile.id)
                created.append([
                    "id": profile.id,
                    "name": profile.name,
                    "target_id": profile.targetID,
                    "skill_count": profile.skillIDs.count,
                ])
            }
        }

        var removedCount = 0
        if replaceUnmatched && !touchedIDs.isEmpty {
            let before = manifest.profiles.count
            manifest.profiles.removeAll { !touchedIDs.contains($0.id) }
            removedCount = before - manifest.profiles.count
        }

        if !created.isEmpty || !updated.isEmpty || removedCount > 0 {
            do {
                try vaultService.saveManifest(manifest)
            } catch {
                return toolError("保存 vault-manifest.json 失败：\(error.localizedDescription)")
            }
        }

        return toolJSONResult([
            "created_count": created.count,
            "updated_count": updated.count,
            "removed_count": removedCount,
            "failed_count": failed.count,
            "created": created,
            "updated": updated,
            "failed": failed,
            "warnings": warnings,
        ])
    }

    private func loadSyncedScan() throws -> ScanResult {
        let loaded = try vaultService.loadManifest()
        return try vaultService.scannerService.scan(manifest: loaded)
    }

    private static func duplicateNativeNames(in skills: [SkillItem]) -> [String] {
        var foldersByName: [String: Set<String>] = [:]
        for skill in skills {
            foldersByName[skill.nativeName, default: []].insert(skill.folderName)
        }
        return foldersByName.compactMap { name, folders in
            folders.count > 1 ? name : nil
        }.sorted()
    }

    private func processLineAndWrite(_ lineData: Data, to output: FileHandle) {
        guard var responseData = handleRequestLine(lineData) else { return }
        responseData.append(UInt8(ascii: "\n"))
        output.write(responseData)
    }

    private func safeMarkdownHash(for skill: SkillItem) -> String? {
        guard let folderName = try? SkillHashing.validateFolderName(skill.folderName) else {
            return nil
        }
        let skillDir = vaultService.vaultRootURL.appendingPathComponent(folderName, isDirectory: true)
        return try? SkillHashing.skillMarkdownHash(in: skillDir)
    }

    private func parseScope(_ raw: String) -> BatchSummaryScope? {
        switch raw {
        case "missing_only":
            return .missingOnly
        case "missing_and_stale":
            return .missingAndStale
        case "all_non_manual":
            return .allNonManual
        default:
            return nil
        }
    }

    private func parseSummaryEntries(from raw: Any?) -> [(skillID: String, summary: String)]? {
        if let list = raw as? [[String: Any]] {
            var result: [(String, String)] = []
            for item in list {
                let id = (item["skill_id"] as? String) ?? (item["id"] as? String)
                let summary = (item["ai_summary"] as? String) ?? (item["summary"] as? String)
                guard let id, let summary else { return nil }
                result.append((id, summary))
            }
            return result
        }
        if let dict = raw as? [String: String] {
            return dict.keys.sorted().map { ($0, dict[$0] ?? "") }
        }
        return nil
    }

    private func jsonRPCResult(id: Any, result: [String: Any]) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "result": result,
        ]
    }

    private func jsonRPCError(id: Any, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message,
            ],
        ]
    }

    private func toolJSONResult(_ object: [String: Any]) -> [String: Any] {
        let text: String
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let formatted = String(data: data, encoding: .utf8) {
            text = formatted
        } else {
            text = "{}"
        }
        return [
            "content": [
                [
                    "type": "text",
                    "text": text,
                ],
            ],
            "isError": false,
        ]
    }

    private func toolError(_ message: String) -> [String: Any] {
        [
            "content": [
                [
                    "type": "text",
                    "text": message,
                ],
            ],
            "isError": true,
        ]
    }

    private func encodeJSON(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func parseVaultArgument(from arguments: [String]) -> String? {
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "--vault", index + 1 < arguments.count {
                return trimmedNonEmpty(arguments[index + 1])
            }
            if arg.hasPrefix("--vault=") {
                return trimmedNonEmpty(String(arg.dropFirst("--vault=".count)))
            }
            index += 1
        }
        return nil
    }

    private static func expandDirectoryURL(_ path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    private static func trimmed(_ value: String?) -> String {
        value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        let clean = trimmed(value)
        return clean.isEmpty ? nil : clean
    }

    private static func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "list_targets",
                "description": "同步磁盘状态，列出 SkillManager 中所有可控制的全局工具与本地项目目标、当前已挂载 Skill、Token 占用以及可用场景预设。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "type": [
                            "type": "string",
                            "enum": ["global", "project"],
                            "description": "可选过滤类型：global（全局工具）或 project（本地项目）。不传则返回全部。",
                        ],
                    ],
                ],
            ],
            [
                "name": "list_skills",
                "description": "同步磁盘状态并检索 SkillManager 中心库中的可用 Skill，返回简介、标签、Token 估算与当前挂载目标。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": [
                            "type": "string",
                            "description": "可选关键字，匹配 Skill 名称、简介、备注或标签。",
                        ],
                        "tag": [
                            "type": "string",
                            "description": "可选精确标签过滤（不区分大小写）。",
                        ],
                        "target_id": [
                            "type": "string",
                            "description": "可选目标 ID，仅返回已挂载到该目标的 Skill。",
                        ],
                        "only_mounted": [
                            "type": "boolean",
                            "description": "是否仅返回至少已挂载到一个目标的 Skill，默认 false。",
                        ],
                    ],
                ],
            ],
            [
                "name": "set_target_skills",
                "description": "控制指定工具/项目使用哪些 Skill。默认 exact 模式会先卸载多余 Skill 再挂载缺失项；也支持 add（增量挂载）与 remove（移除指定项），绝不删除中心库真身。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "target_id": [
                            "type": "string",
                            "description": "目标工具或项目 ID（可先通过 list_targets 获取）。",
                        ],
                        "skill_ids": [
                            "type": "array",
                            "items": ["type": "string"],
                            "description": "目标 Skill ID 列表；exact 模式下传空数组等价于清空该目标。",
                        ],
                        "mode": [
                            "type": "string",
                            "enum": ["exact", "add", "remove"],
                            "description": "操作模式：exact（默认，使目标最终只包含 skill_ids）、add（仅增量挂载）、remove（仅卸载指定项）。",
                        ],
                        "dry_run": [
                            "type": "boolean",
                            "description": "是否仅预览变更清单与 Token 变化而不修改磁盘，默认 false。",
                        ],
                    ],
                    "required": ["target_id", "skill_ids"],
                ],
            ],
            [
                "name": "clear_target_skills",
                "description": "一键无损卸载指定工具/项目上的全部受管 Skill。中心库原始文件完整保留；目标目录中未纳管的野生实体目录会自动跳过保护并在结果中列出。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "target_id": [
                            "type": "string",
                            "description": "要清空受管 Skill 的目标工具或项目 ID。",
                        ],
                        "dry_run": [
                            "type": "boolean",
                            "description": "是否仅预览待卸载清单而不执行，默认 false。",
                        ],
                    ],
                    "required": ["target_id"],
                ],
            ],
            [
                "name": "apply_profile",
                "description": "按已有场景预设（Profile）一键切换指定工具的 Skill 集合，支持未绑定目标的预设通过 target_id 指定挂载目标。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "profile_id": [
                            "type": "string",
                            "description": "场景预设 ID（也支持传入唯一的预设名称）。",
                        ],
                        "target_id": [
                            "type": "string",
                            "description": "可选目标 ID。预设未绑定目标时必传，或用于覆盖预设默认目标。",
                        ],
                        "mode": [
                            "type": "string",
                            "enum": ["exact", "additive"],
                            "description": "应用模式：exact（默认，替换目标为预设集合）或 additive（增量追加）。",
                        ],
                        "dry_run": [
                            "type": "boolean",
                            "description": "是否仅预览变更计划与 Token 变化而不修改磁盘，默认 false。",
                        ],
                    ],
                    "required": ["profile_id"],
                ],
            ],
            [
                "name": "add_skill",
                "description": "从本机路径导入或纳管野生 Skill 目录到 SkillManager 中心库（执行 SHA-256 哈希校验，不改动原始目录）。可一步传入 ai_summary 与 profile_names 完成补简介与增量场景归类；若未传入，将返回 SKILL.md 原文节选、现有场景预设与推荐下一步指引。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "source_path": [
                            "type": "string",
                            "description": "本地 Skill 目录路径（支持 ~，目录内必须含 SKILL.md）。与 discovery_folder_name 二选一。",
                        ],
                        "discovery_folder_name": [
                            "type": "string",
                            "description": "已扫描发现的待纳管野生 Skill 目录名。与 source_path 二选一。",
                        ],
                        "source_target_id": [
                            "type": "string",
                            "description": "可选来源目标 ID，当多个目标存在同名野生目录时用于消歧。",
                        ],
                        "folder_name": [
                            "type": "string",
                            "description": "可选中心库保存目录名，默认使用源目录名。",
                        ],
                        "mount_target_ids": [
                            "type": "array",
                            "items": ["type": "string"],
                            "description": "可选目标工具/项目 ID 列表，入库后立即部署真实目录副本。",
                        ],
                        "ai_summary": [
                            "type": "string",
                            "description": "可选单行简体中文简介（不超过 120 字），传入时同步写入 vault-manifest.json。",
                        ],
                        "profile_names": [
                            "type": "array",
                            "items": ["type": "string"],
                            "description": "可选场景预设名称或 ID 列表，增量加入对应场景（不存在的名称将新建不绑定目标的预设）。",
                        ],
                    ],
                ],
            ],
            [
                "name": "delete_skill",
                "description": "安全删除中心库中的 Skill：先校验并卸载目标同步副本（已漂移目录默认拒绝删除，除非显式传 trash_drifted_targets: true 移入废纸篓），再将中心库目录移入 .trash，并自动从所有场景预设中剔除该 Skill（变空的场景预设自动删除）。支持 dry_run 预览。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "skill_id": [
                            "type": "string",
                            "description": "待删除的 Skill ID。",
                        ],
                        "unmount_targets": [
                            "type": "boolean",
                            "description": "是否同时卸载已挂载的目标副本，默认 true。",
                        ],
                        "trash_drifted_targets": [
                            "type": "boolean",
                            "description": "当目标目录内容相对中心库已漂移时，是否确认将其移入 .trash 并删除，默认 false（安全拦截）。",
                        ],
                        "dry_run": [
                            "type": "boolean",
                            "description": "是否仅预览将卸载的目标、漂移状态与受影响/将被清空的场景预设而不执行修改，默认 false。",
                        ],
                    ],
                    "required": ["skill_id"],
                ],
            ],
            [
                "name": "update_skill_profiles",
                "description": "增量管理单个 Skill 的场景预设归属（不改动其他 Skill 的分组）：支持增量加入已有场景（传入不存在的名称则新建无目标绑定的预设），或从指定场景移出（场景变空时自动删除）。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "skill_id": [
                            "type": "string",
                            "description": "目标 Skill ID。",
                        ],
                        "add_to_profiles": [
                            "type": "array",
                            "items": ["type": "string"],
                            "description": "要增量加入的场景预设名称或 ID 列表（名称不存在时自动创建未绑定目标的场景预设）。",
                        ],
                        "remove_from_profiles": [
                            "type": "array",
                            "items": ["type": "string"],
                            "description": "要移出的场景预设名称或 ID 列表（移出后若预设变空将自动删除）。",
                        ],
                    ],
                    "required": ["skill_id"],
                ],
            ],
            [
                "name": "list_skills_needing_summary",
                "description": "列出 SkillManager 中心库中待补全或待更新中文简介的 Skill（自动排除已有手写简介的 Skill）。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "scope": [
                            "type": "string",
                            "enum": ["missing_only", "missing_and_stale", "all_non_manual"],
                            "description": "筛选范围：missing_only（默认，仅缺失简介）、missing_and_stale（缺失与过期）、all_non_manual（全部非手写）。",
                        ],
                    ],
                ],
            ],
            [
                "name": "get_skill_markdown",
                "description": "只读读取指定 Skill 的 SKILL.md 原文与元信息，用于总结中文简介。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "skill_id": [
                            "type": "string",
                            "description": "Skill 的唯一标识（通常与文件夹名一致）。",
                        ],
                        "max_chars": [
                            "type": "integer",
                            "description": "返回的最大字符数，默认 12000，上限 60000。",
                        ],
                    ],
                    "required": ["skill_id"],
                ],
            ],
            [
                "name": "update_skill_summaries",
                "description": "将生成的简体中文简介批量写回 SkillManager 的 vault-manifest.json（只更新 ai_summary 与哈希，绝不改动任何原始 SKILL.md 文件）。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "summaries": [
                            "type": "array",
                            "description": "待写回的简介列表，每项包含 skill_id 和单行中文 ai_summary（不超过 120 字）。",
                            "items": [
                                "type": "object",
                                "properties": [
                                    "skill_id": ["type": "string"],
                                    "ai_summary": ["type": "string"],
                                ],
                                "required": ["skill_id", "ai_summary"],
                            ],
                        ],
                        "overwrite_manual": [
                            "type": "boolean",
                            "description": "是否允许覆盖已有手写简介，默认 false（跳过手写简介）。",
                        ],
                    ],
                    "required": ["summaries"],
                ],
            ],
            [
                "name": "list_skills_for_grouping",
                "description": "读取 SkillManager 全部 Skill 的简介、Token 估算与已有场景预设，用于进行智能分组规划。",
                "inputSchema": [
                    "type": "object",
                    "properties": [:],
                ],
            ],
            [
                "name": "upsert_skill_profiles",
                "description": "根据智能分组结果批量创建或更新场景预设（仅写入 profiles，不改动任何 Skill 的 tags 标签与原始文件）。默认只分组不绑定挂载目标（target_id 留空）。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "profiles": [
                            "type": "array",
                            "description": "场景预设分组列表，每项包含名称 name 与 skill_ids 数组。",
                            "items": [
                                "type": "object",
                                "properties": [
                                    "name": ["type": "string"],
                                    "skill_ids": [
                                        "type": "array",
                                        "items": ["type": "string"],
                                    ],
                                    "target_id": [
                                        "type": "string",
                                        "description": "可选挂载目标 ID；留空或不传表示只分组不绑定目标（应用时再选）。",
                                    ],
                                ],
                                "required": ["name", "skill_ids"],
                            ],
                        ],
                        "replace_unmatched_profiles": [
                            "type": "boolean",
                            "description": "是否删除不在本次提交名单中的旧预设，默认 false（保留已有预设）。",
                        ],
                    ],
                    "required": ["profiles"],
                ],
            ],
        ]
    }
}
