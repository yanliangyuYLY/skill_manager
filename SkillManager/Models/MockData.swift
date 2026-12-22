// Created by a

import Foundation

enum MockData: Hashable, Sendable {
    private static let hashTest = "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
    private static let hashA = "ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb"
    private static let hashB = "3e23e8160039594a33894f6564e1b1348bbd7a0088d42c4acb73eeaed59c009d"
    private static let hashC = "2e7d2c03a9507ae265ecf5b5356885a53393a2029d241394997265a1a25aefc6"
    private static let hashD = "18ac3e7343f016890c510e93f935261169d9e3f565436429830faf0934f4f8e4"
    private static let hashE = "3f79bb7b435b05321651daefd374cdc681dc06faa65e374e38337b88ca046dea"
    private static let hashF = "252f10c83610ebca1a059c0bae8255eba2f95be4d1d7bcfa89d7248a82d9f111"

    private static let datePDF = fixedDate("2026-12-09T10:00:00Z")
    private static let dateSwiftUI = fixedDate("2026-12-08T02:00:00Z")
    private static let dateGit = fixedDate("2026-11-30T18:00:00Z")
    private static let dateFigma = fixedDate("2026-12-01T00:00:00Z")
    private static let dateAPI = fixedDate("2026-12-04T12:30:00Z")

    static let sampleManifestJSON = """
    {
      "version": "1.0",
      "vault_root": "~/.skill-vault",
      "scan_targets": [
        {
          "id": "claude-global",
          "name": "Claude Code (Global)",
          "path": "~/.claude/skills",
          "type": "global",
          "mount_mode": "symlink"
        },
        {
          "id": "project-3f9a1c2b7d4e",
          "name": "web-app",
          "path": "~/Projects/web-app/.claude/skills",
          "type": "project",
          "mount_mode": "symlink"
        }
      ],
      "scan_roots": [
        {
          "id": "root-8b21e0c4a9f3",
          "path": "~/Projects",
          "max_depth": 3,
          "ignored_names": ["node_modules", ".git", "dist", "venv"],
          "skill_dir_patterns": [".claude/skills", ".agent/skills"]
        }
      ],
      "skills": {
        "pdf-form-filler": {
          "id": "pdf-form-filler",
          "folder_name": "pdf-form-filler",
          "native_name": "pdf-form-filler",
          "native_description": "Use this skill whenever the user needs to inspect or fill AcroForm fields...",
          "user_summary": "自动识别并填充 PDF 表单字段，适合处理报销单和申请表",
          "summary_based_on_hash": "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08",
          "user_notes": "注意：对纯扫描件 PDF 无效，需要先做 OCR",
          "tags": ["办公", "PDF"],
          "source_url": "https://github.com/example/pdf-skill",
          "mounted_targets": ["claude-global", "project-3f9a1c2b7d4e"],
          "estimated_tokens": 1450,
          "updated_at": "2026-12-09T10:00:00Z",
          "summary_source": "native"
        },
        "legacy-minimal": {
          "id": "legacy-minimal",
          "folder_name": "legacy-minimal",
          "native_name": "legacy-minimal",
          "summary_source": "manual",
          "updated_at": "2026-01-15T08:30:00Z"
        }
      },
      "profiles": [
        {
          "id": "office-mode",
          "name": "日常办公组",
          "target_id": "claude-global",
          "skill_ids": ["pdf-form-filler"]
        }
      ]
    }
    """

    static let sampleTargets: [MountTarget] = VaultManifest.defaultPresetTargets() + [
        MountTarget(
            id: "project-3f9a1c2b7d4e",
            name: "web-app",
            path: "~/Projects/web-app/.claude/skills",
            type: .project,
            mountMode: .symlink
        ),
        MountTarget(
            id: "project-1ab4c9e0d273",
            name: "ios-client",
            path: "~/Projects/ios-client/.agent/skills",
            type: .project,
            mountMode: .symlink
        ),
    ]

    static let sampleScanRoots: [ScanRoot] = [
        ScanRoot(
            id: "root-8b21e0c4a9f3",
            path: "~/Projects"
        ),
    ]

    static let sampleSkills: [SkillItem] = [
        SkillItem(
            id: "pdf-form-filler",
            folderName: "pdf-form-filler",
            nativeName: "pdf-form-filler",
            nativeDescription: "Use this skill whenever the user needs to inspect or fill AcroForm fields...",
            userSummary: "自动识别并填充 PDF 表单字段，适合处理报销单和申请表",
            summaryBasedOnHash: hashTest,
            userNotes: "注意：对纯扫描件 PDF 无效，需要先做 OCR",
            tags: ["办公", "PDF"],
            sourceURL: "https://github.com/example/pdf-skill",
            mountedTargets: ["claude-global", "project-3f9a1c2b7d4e"],
            estimatedTokens: 1450,
            updatedAt: datePDF,
            currentSkillMarkdownHash: hashTest,
            rawSkillMarkdown: "RAW_SKILL_MARKDOWN_SENTINEL\nFill AcroForm fields.\n",
            fileTree: [
                SkillFileNode(
                    name: "pdf-form-filler",
                    relativePath: "pdf-form-filler",
                    isDirectory: true,
                    sizeBytes: nil,
                    children: [
                        SkillFileNode(
                            name: "SKILL.md",
                            relativePath: "pdf-form-filler/SKILL.md",
                            isDirectory: false,
                            sizeBytes: 2048,
                            children: nil
                        ),
                        SkillFileNode(
                            name: "references",
                            relativePath: "pdf-form-filler/references",
                            isDirectory: true,
                            sizeBytes: nil,
                            children: [
                                SkillFileNode(
                                    name: "sentinel-fill.py",
                                    relativePath: "pdf-form-filler/references/sentinel-fill.py",
                                    isDirectory: false,
                                    sizeBytes: 512,
                                    children: nil
                                ),
                            ]
                        ),
                    ]
                ),
            ],
            mountHealthByTargetID: [
                "claude-global": .healthy,
                "project-3f9a1c2b7d4e": .healthy,
            ]
        ),
        SkillItem(
            id: "swiftui-hig-auditor",
            folderName: "swiftui-hig-auditor",
            nativeName: "swiftui-hig-auditor",
            nativeDescription: "Audit SwiftUI views against the Human Interface Guidelines.",
            userSummary: "对照 Human Interface Guidelines 检查 SwiftUI 界面",
            summaryBasedOnHash: hashA,
            tags: ["SwiftUI", "审计"],
            mountedTargets: ["cursor-global"],
            estimatedTokens: 980,
            updatedAt: dateSwiftUI,
            currentSkillMarkdownHash: hashB,
            mountHealthByTargetID: [
                "cursor-global": .healthy,
            ]
        ),
        SkillItem(
            id: "git-release-notes",
            folderName: "git-release-notes",
            nativeName: "git-release-notes",
            nativeDescription: "Generate release notes from git history between two refs.",
            estimatedTokens: 420,
            updatedAt: dateGit
        ),
        SkillItem(
            id: "figma-token-sync",
            folderName: "figma-token-sync",
            nativeName: "figma-token-sync",
            nativeDescription: "Sync Figma variables into source-code design tokens.",
            userSummary: "把 Figma 变量同步成代码中的设计 Token",
            summaryBasedOnHash: hashC,
            tags: ["设计"],
            mountedTargets: ["claude-global", "cursor-global"],
            estimatedTokens: 2100,
            updatedAt: dateFigma,
            currentSkillMarkdownHash: hashC,
            mountHealthByTargetID: [
                "claude-global": .dangling,
                "cursor-global": .conflict(reason: "目标路径已存在同名实体目录"),
            ]
        ),
        SkillItem(
            id: "api-doc-generator",
            folderName: "api-doc-generator",
            nativeName: "api-doc-generator",
            nativeDescription: "Generate API documentation from source comments.",
            aiSummary: "根据源码注释生成 API 文档草稿",
            summaryBasedOnHash: hashD,
            tags: ["文档"],
            mountedTargets: ["codex-global"],
            estimatedTokens: 1300,
            updatedAt: dateAPI,
            currentSkillMarkdownHash: hashD,
            mountHealthByTargetID: [
                "codex-global": .healthy,
            ]
        ),
    ]

    static let sampleProfiles: [SkillProfile] = [
        SkillProfile(
            id: "office-mode",
            name: "日常办公组",
            targetID: "claude-global",
            skillIDs: ["pdf-form-filler"]
        ),
        SkillProfile(
            id: "dev-mode",
            name: "开发工具组",
            targetID: "cursor-global",
            skillIDs: ["swiftui-hig-auditor", "api-doc-generator"]
        ),
    ]

    static let sampleManifest = VaultManifest(
        version: VaultManifest.currentVersion,
        scanTargets: sampleTargets,
        scanRoots: sampleScanRoots,
        skills: Dictionary(uniqueKeysWithValues: sampleSkills.map { ($0.id, $0) }),
        profiles: sampleProfiles
    )

    static let sampleDiscoveries: [DiscoveredSkill] = [
        DiscoveredSkill(
            id: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            folderName: "sql-query-optimizer",
            discoveredPath: "~/.cursor/skills/sql-query-optimizer",
            sourceTargetID: "cursor-global",
            nativeName: "sql-query-optimizer",
            nativeDescription: "Rewrite slow SQL into an equivalent, faster query.",
            directoryContentHash: hashE,
            estimatedTokens: 860,
            conflict: .none,
            resolution: .adopt,
            isSelected: true
        ),
        DiscoveredSkill(
            id: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
            folderName: "pdf-form-filler",
            discoveredPath: "~/Projects/web-app/.claude/skills/pdf-form-filler",
            sourceTargetID: "project-3f9a1c2b7d4e",
            nativeName: "pdf-form-filler",
            nativeDescription: "Use this skill whenever the user needs to inspect or fill AcroForm fields...",
            directoryContentHash: hashTest,
            estimatedTokens: 1450,
            conflict: .identicalDuplicate(existingSkillID: "pdf-form-filler"),
            resolution: .mergeDeduplicate,
            isSelected: true
        ),
        DiscoveredSkill(
            id: UUID(uuidString: "33333333-3333-4333-8333-333333333333")!,
            folderName: "git-release-notes",
            discoveredPath: "~/.claude/skills/git-release-notes",
            sourceTargetID: "claude-global",
            nativeName: "git-release-notes",
            nativeDescription: "Generate release notes from git history between two refs.",
            directoryContentHash: hashF,
            estimatedTokens: 640,
            conflict: .contentDiffers(existingSkillID: "git-release-notes"),
            resolution: .skip,
            isSelected: false
        ),
    ]

    private static func fixedDate(_ iso8601: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        guard let date = formatter.date(from: iso8601) else {
            preconditionFailure("固定日期无法解析：\(iso8601)")
        }
        return date
    }
}
