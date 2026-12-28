// Created by a

import Foundation

enum AIPromptTaskMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case incrementalSummarizeAndAssign
    case summarizeAndGroup
    case summarizeOnly
    case groupAndCreateProfiles

    var id: String { rawValue }

    var title: String {
        switch self {
        case .incrementalSummarizeAndAssign:
            return "新增增量整理"
        case .summarizeAndGroup:
            return "全量补简介并分组"
        case .summarizeOnly:
            return "仅补全简介"
        case .groupAndCreateProfiles:
            return "仅智能分组建预设"
        }
    }
}

enum SummaryPromptBuilder: Sendable {
    static let defaultInstalledExecutablePath = "/Applications/SkillManager.app/Contents/MacOS/SkillManager"
    static let maxPreviewListedSkills = 50
    static let maxSummaryCharacters = 120

    static func sanitizeSummary(_ raw: String) -> String {
        var text = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var safety = 0
        while safety < 8 {
            safety += 1
            let strippedQuote = stripOneQuotePair(text)
            let strippedPrefix = stripOnePrefix(
                strippedQuote.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            let next = strippedPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
            if next == text {
                break
            }
            text = next
        }
        if text.count > maxSummaryCharacters {
            text = String(text.prefix(maxSummaryCharacters))
        }
        return text
    }

    static func mcpScopeValue(for scope: BatchSummaryScope) -> String {
        switch scope {
        case .missingOnly:
            return "missing_only"
        case .missingAndStale:
            return "missing_and_stale"
        case .allNonManual:
            return "all_non_manual"
        }
    }

    static func recommendedExecutablePath(bundleExecutablePath: String? = Bundle.main.executablePath) -> String {
        let trimmed = bundleExecutablePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed.contains("xctest") || trimmed.contains("PackageTests") {
            return defaultInstalledExecutablePath
        }
        return trimmed
    }

    static func buildMCPConfigJSON(
        executablePath: String = recommendedExecutablePath(),
        vaultRootPath: String? = nil
    ) -> String {
        var args = ["--mcp"]
        if let vaultRootPath {
            let trimmed = vaultRootPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed != "~/.skill-vault" {
                args.append(contentsOf: ["--vault", trimmed])
            }
        }
        let payload: [String: Any] = [
            "mcpServers": [
                SkillManagerMCPServer.serverName: [
                    "command": executablePath,
                    "args": args,
                ],
            ],
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: payload,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ),
              let json = String(data: data, encoding: .utf8) else {
            return """
            {
              "mcpServers": {
                "skill-manager": {
                  "command": "\(defaultInstalledExecutablePath)",
                  "args": ["--mcp"]
                }
              }
            }
            """
        }
        return json
    }

    static func buildPrompt(
        candidates: [SkillItem],
        scope: BatchSummaryScope,
        vaultRootPath: String,
        customPrompt: String = ""
    ) -> String {
        buildSummaryOnlyPrompt(
            candidates: candidates,
            scope: scope,
            vaultRootPath: vaultRootPath,
            customPrompt: customPrompt
        )
    }

    static func buildPrompt(
        mode: AIPromptTaskMode,
        allSkills: [SkillItem],
        candidates: [SkillItem],
        scope: BatchSummaryScope,
        vaultRootPath: String,
        customPrompt: String = "",
        focusSkillIDs: [String] = [],
        existingProfiles: [SkillProfile] = []
    ) -> String {
        switch mode {
        case .incrementalSummarizeAndAssign:
            return buildIncrementalSummarizeAndAssignPrompt(
                allSkills: allSkills,
                focusSkillIDs: focusSkillIDs,
                existingProfiles: existingProfiles,
                vaultRootPath: vaultRootPath,
                customPrompt: customPrompt
            )
        case .summarizeOnly:
            return buildSummaryOnlyPrompt(
                candidates: candidates,
                scope: scope,
                vaultRootPath: vaultRootPath,
                customPrompt: customPrompt
            )
        case .groupAndCreateProfiles:
            return buildGroupAndProfilesPrompt(
                allSkills: allSkills,
                vaultRootPath: vaultRootPath,
                customPrompt: customPrompt
            )
        case .summarizeAndGroup:
            return buildSummarizeAndGroupPrompt(
                allSkills: allSkills,
                candidates: candidates,
                scope: scope,
                vaultRootPath: vaultRootPath,
                customPrompt: customPrompt
            )
        }
    }

    private static func buildIncrementalSummarizeAndAssignPrompt(
        allSkills: [SkillItem],
        focusSkillIDs: [String],
        existingProfiles: [SkillProfile],
        vaultRootPath: String,
        customPrompt: String
    ) -> String {
        let extra = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let assignedSkillIDs = Set(existingProfiles.flatMap(\.skillIDs))
        let focusSet = Set(focusSkillIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })

        let targetSkills: [SkillItem]
        if !focusSet.isEmpty {
            targetSkills = allSkills.filter { focusSet.contains($0.id) }
        } else {
            targetSkills = allSkills.filter { skill in
                isMissingSummary(skill) || !assignedSkillIDs.contains(skill.id)
            }
        }
        let needSummarySkills = targetSkills.filter { isMissingSummary($0) }
        let unassignedSkills = targetSkills.filter { !assignedSkillIDs.contains($0.id) }

        var lines: [String] = []
        lines.append("请使用已连接的 `\(SkillManagerMCPServer.serverName)` MCP 服务，对新增或尚未整理的 Skill 执行「补全简体中文简介 → 增量归入场景预设」，**不要改动其他 Skill 的已有分组**。")
        lines.append("")
        lines.append("阶段一：补全缺失的中文简介")
        lines.append("1. 对下列待整理且尚无简介的 Skill（也可先调用 `list_skills_needing_summary(scope: \"missing_only\")` 复核），调用 `get_skill_markdown(skill_id: ...)` 只读阅读其原始说明文档。")
        lines.append("2. 生成一句准确的简体中文简介（单行纯文本、不超过 \(maxSummaryCharacters) 字、无标题/前缀/引号/换行，说明核心能力与适用场景）。")
        lines.append("3. 调用 `update_skill_summaries` 写回简介（保持 `overwrite_manual: false`，绝不覆盖手写简介）。")
        lines.append("")
        lines.append("阶段二：增量归入最匹配的场景预设")
        lines.append("4. 调用 `list_skills_for_grouping` 查看当前所有已有场景预设（`existing_profiles`）及全部 Skill 简介。")
        lines.append("5. 对每个本次新增/未分组的 Skill，调用 `update_skill_profiles` 增量归类：")
        lines.append("   - 传入 `{\"skill_id\": \"...\", \"add_to_profiles\": [\"最匹配的已有场景名\"]}`；")
        lines.append("   - 优先归入语义最贴合的已有场景；若确实没有合适场景，再传入简洁直观的新中文场景名自动创建（不绑定挂载目标）；")
        lines.append("   - 严禁调用全量覆写去打散或修改其他 Skill 原有的分组。")
        if !extra.isEmpty {
            lines.append("   - 额外要求：\(extra)")
        }
        lines.append("6. 完成后汇总汇报：补全了哪些简介、每个 Skill 分别增量加入了哪个场景预设（含新创建的场景）。")
        lines.append("")
        lines.append("安全要求：")
        lines.append("- 仅增量更新目标 Skill 的简介与场景预设，不要改动 `tags` 标签和其他 Skill 的分组；")
        lines.append("- 禁止修改、删除或覆盖任何原始 Skill 目录及说明文件。")
        lines.append("")
        lines.append("当前上下文参考（中心库：\(vaultRootPath)，共 \(allSkills.count) 个 Skill，已有 \(existingProfiles.count) 个场景预设）：")
        if targetSkills.isEmpty {
            lines.append("- 当前所有 Skill 均已有简介且已归入场景预设（可调用 `list_skills_for_grouping` 复核）。")
        } else {
            let scopeTitle = focusSet.isEmpty ? "待整理（缺简介或未分组）" : "本次指定新增"
            lines.append("- \(scopeTitle) Skill 共 \(targetSkills.count) 个（缺简介 \(needSummarySkills.count) 个、未归入场景 \(unassignedSkills.count) 个）：")
            for skill in targetSkills.prefix(maxPreviewListedSkills) {
                var flags: [String] = []
                if isMissingSummary(skill) { flags.append("缺简介") }
                if !assignedSkillIDs.contains(skill.id) { flags.append("未分组") }
                let detail = flags.isEmpty ? "复核归类" : flags.joined(separator: "、")
                lines.append("  - `\(skill.id)`（\(detail)）")
            }
            if targetSkills.count > maxPreviewListedSkills {
                lines.append("  - …其余 \(targetSkills.count - maxPreviewListedSkills) 个请以 MCP 返回为准")
            }
        }
        if !existingProfiles.isEmpty {
            let names = existingProfiles.map(\.name).joined(separator: "、")
            lines.append("- 已有场景预设：\(names)")
        }
        return lines.joined(separator: "\n")
    }

    private static func buildSummaryOnlyPrompt(
        candidates: [SkillItem],
        scope: BatchSummaryScope,
        vaultRootPath: String,
        customPrompt: String
    ) -> String {
        let scopeArg = mcpScopeValue(for: scope)
        let extra = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)

        var lines: [String] = []
        lines.append("请使用已连接的 `\(SkillManagerMCPServer.serverName)` MCP 服务，为 SkillManager 中「\(scope.title)」的 Skill 生成简体中文简介，并自动同步写回应用。")
        lines.append("")
        lines.append("执行步骤：")
        lines.append("1. 调用 `list_skills_needing_summary`，传入 `{\"scope\": \"\(scopeArg)\"}`，获取当前待处理的 Skill 列表。")
        lines.append("2. 对列表中的每个 Skill，调用 `get_skill_markdown(skill_id: ...)` 只读阅读其原始说明文档。")
        lines.append("3. 为每个 Skill 生成一句准确的简体中文简介：")
        lines.append("   - 单行纯文本，不超过 \(maxSummaryCharacters) 个字；")
        lines.append("   - 不要标题、不要前缀（如“简介：”）、不要外层引号、不要换行；")
        lines.append("   - 说明该 Skill 的核心能力与适用场景。")
        if !extra.isEmpty {
            lines.append("   - 额外要求：\(extra)")
        }
        lines.append("4. 调用 `update_skill_summaries` 批量写回结果（传入 `summaries: [{\"skill_id\": \"...\", \"ai_summary\": \"...\"}]`，保持 `overwrite_manual: false`）。")
        lines.append("5. 写回完成后，简要汇报成功、跳过与失败的 Skill 清单。")
        lines.append("")
        lines.append("安全要求：")
        lines.append("- 禁止修改、删除或覆盖任何原始 Skill 目录及说明文件；")
        lines.append("- 不要覆盖已有手写简介（`user_summary`）。")
        lines.append("")
        appendCandidateContext(into: &lines, candidates: candidates, vaultRootPath: vaultRootPath)
        return lines.joined(separator: "\n")
    }

    private static func buildGroupAndProfilesPrompt(
        allSkills: [SkillItem],
        vaultRootPath: String,
        customPrompt: String
    ) -> String {
        let extra = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let missingCount = allSkills.filter { isMissingSummary($0) }.count

        var lines: [String] = []
        lines.append("请使用已连接的 `\(SkillManagerMCPServer.serverName)` MCP 服务，根据 SkillManager 中全部 Skill 的简介进行智能分组，并将分组结果写回为场景预设（Profiles）。")
        lines.append("")
        lines.append("执行步骤：")
        lines.append("1. 调用 `list_skills_for_grouping`，获取全部 Skill 的简介、Token 估算与已有场景预设。")
        lines.append("2. 综合每个 Skill 的用途与场景，设计清晰、实用的中文分组方案：")
        lines.append("   - 按真实工作场景命名（如「iOS 与 macOS 开发」「前端与设计」「内容与文档」等），简洁直观；")
        lines.append("   - 尽量让每个 Skill 至少归入一个合适分组，避免过多只有 1 个 Skill 的零散分组；")
        lines.append("   - 基础通用 Skill 允许按需出现在多个相关场景组中，但每组尽量控制总 Token 占用合理；")
        lines.append("   - 若已有语义相同的场景预设，沿用其名称做增量更新。")
        if !extra.isEmpty {
            lines.append("   - 额外要求：\(extra)")
        }
        lines.append("3. 调用 `upsert_skill_profiles` 批量写入场景预设：")
        lines.append("   - `profiles` 每项传入 `{\"name\": \"分组名\", \"skill_ids\": [...]}`；")
        lines.append("   - **不要传 `target_id`（或留空字符串 `\"\"`）**：只分组不绑定特定挂载目标，方便应用时自由选择；")
        lines.append("   - 保持 `replace_unmatched_profiles: false`，不删除用户原有预设。")
        lines.append("4. 写回完成后，输出最终分组表（组名、包含的 Skill 列表及预计 Token 占用）。")
        lines.append("")
        lines.append("安全要求：")
        lines.append("- 仅创建或更新场景预设（`profiles`），不要改动任何 Skill 的 `tags` 标签；")
        lines.append("- 禁止修改、删除或覆盖任何原始 Skill 目录及说明文件。")
        lines.append("")
        lines.append("当前上下文参考（中心库：\(vaultRootPath)）：")
        lines.append("- 当前中心库共有 \(allSkills.count) 个 Skill，其中尚无中文简介 \(missingCount) 个。")
        return lines.joined(separator: "\n")
    }

    private static func buildSummarizeAndGroupPrompt(
        allSkills: [SkillItem],
        candidates: [SkillItem],
        scope: BatchSummaryScope,
        vaultRootPath: String,
        customPrompt: String
    ) -> String {
        let scopeArg = mcpScopeValue(for: scope)
        let extra = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)

        var lines: [String] = []
        lines.append("请使用已连接的 `\(SkillManagerMCPServer.serverName)` MCP 服务，按「先补全简介 → 再智能分组并创建场景预设」两阶段整理 SkillManager。")
        lines.append("")
        lines.append("阶段一：补全 Skill 中文简介（范围：\(scope.title)）")
        lines.append("1. 调用 `list_skills_needing_summary`，传入 `{\"scope\": \"\(scopeArg)\"}`，获取待补全列表；若列表为空则直接进入阶段二。")
        lines.append("2. 对待补全的每个 Skill，调用 `get_skill_markdown(skill_id: ...)` 只读阅读其原始说明文档。")
        lines.append("3. 为每个 Skill 生成一句简体中文简介（单行纯文本、不超过 \(maxSummaryCharacters) 字、无标题/前缀/引号/换行，说明核心能力与适用场景）。")
        lines.append("4. 调用 `update_skill_summaries` 批量写回简介（保持 `overwrite_manual: false`，不覆盖手写简介）。")
        lines.append("")
        lines.append("阶段二：智能分组并生成场景预设（只分组不绑定目标）")
        lines.append("5. 全部简介补全完成后，调用 `list_skills_for_grouping` 读取全部 Skill 的最新简介、Token 估算与已有场景预设。")
        lines.append("6. 根据全部 Skill 的简介按实际使用场景智能分组：")
        lines.append("   - 分组名称简洁直观（中文场景名），尽量覆盖所有 Skill，避免大量单 Skill 碎组；")
        lines.append("   - 通用基础 Skill 可按需归入多个相关场景，每组尽量控制总 Token 占用合理；")
        lines.append("   - 若已有语义相同的预设，沿用原名增量更新。")
        if !extra.isEmpty {
            lines.append("   - 额外要求：\(extra)")
        }
        lines.append("7. 调用 `upsert_skill_profiles` 写回全部场景预设：")
        lines.append("   - 每项传入 `{\"name\": \"分组名\", \"skill_ids\": [...]}`，**`target_id` 留空或不传（只分组不绑定挂载目标）**；")
        lines.append("   - 保持 `replace_unmatched_profiles: false`，保留用户已有预设。")
        lines.append("8. 最后汇总汇报：阶段一补全的简介数量，以及阶段二生成的分组预设清单（组名、Skill 列表、预计 Token）。")
        lines.append("")
        lines.append("安全要求：")
        lines.append("- 阶段二仅生成场景预设（`profiles`），不要改动任何 Skill 的 `tags` 标签；")
        lines.append("- 不要覆盖已有手写简介（`user_summary`）；")
        lines.append("- 禁止修改、删除或覆盖任何原始 Skill 目录及说明文件。")
        lines.append("")
        lines.append("当前上下文参考（中心库：\(vaultRootPath)，共 \(allSkills.count) 个 Skill）：")
        appendCandidateItems(into: &lines, candidates: candidates)
        return lines.joined(separator: "\n")
    }

    private static func appendCandidateContext(
        into lines: inout [String],
        candidates: [SkillItem],
        vaultRootPath: String
    ) {
        lines.append("当前上下文参考（中心库：\(vaultRootPath)）：")
        appendCandidateItems(into: &lines, candidates: candidates)
    }

    private static func appendCandidateItems(into lines: inout [String], candidates: [SkillItem]) {
        if candidates.isEmpty {
            lines.append("- 当前范围下暂无待补简介的 Skill（可调用 `list_skills_needing_summary` 复核最新状态）。")
        } else {
            lines.append("- 当前预计待补简介 \(candidates.count) 个 Skill：")
            for skill in candidates.prefix(maxPreviewListedSkills) {
                let reason = candidateReason(for: skill)
                lines.append("  - `\(skill.id)`（\(reason)）")
            }
            if candidates.count > maxPreviewListedSkills {
                lines.append("  - …其余 \(candidates.count - maxPreviewListedSkills) 个请以 `list_skills_needing_summary` 返回为准")
            }
        }
    }

    private static func isMissingSummary(_ skill: SkillItem) -> Bool {
        let manual = skill.userSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let ai = skill.aiSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return manual.isEmpty && ai.isEmpty
    }

    private static func candidateReason(for skill: SkillItem) -> String {
        if skill.isSummaryStale {
            return "简介已过期"
        }
        let ai = skill.aiSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ai.isEmpty ? "缺失简介" : "已有 AI 简介"
    }

    private static func stripOneQuotePair(_ text: String) -> String {
        guard let first = text.first, let last = text.last, text.count >= 2 else {
            return text
        }
        let pairs: [(Character, Character)] = [
            ("\"", "\""),
            ("'", "'"),
            ("「", "」"),
            ("『", "』"),
            ("“", "”"),
            ("‘", "’"),
        ]
        for (open, close) in pairs where first == open && last == close {
            return String(text.dropFirst().dropLast())
        }
        return text
    }

    private static func stripOnePrefix(_ text: String) -> String {
        let prefixes = ["简介：", "摘要："]
        for prefix in prefixes where text.hasPrefix(prefix) {
            return String(text.dropFirst(prefix.count))
        }
        if text.lowercased().hasPrefix("summary:") {
            return String(text.dropFirst("summary:".count))
        }
        return text
    }
}
