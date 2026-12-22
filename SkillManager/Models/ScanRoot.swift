// Created by a

import Foundation

struct ScanRoot: Identifiable, Codable, Hashable, Sendable {
    static let defaultIgnoredNames = ["node_modules", ".git", "dist", "venv"]
    static let defaultSkillDirPatterns = [".claude/skills", ".agent/skills"]

    let id: String
    var path: String
    var maxDepth: Int
    var ignoredNames: [String]
    var skillDirPatterns: [String]

    var expandedURL: URL {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case path
        case maxDepth = "max_depth"
        case ignoredNames = "ignored_names"
        case skillDirPatterns = "skill_dir_patterns"
    }

    init(
        id: String,
        path: String,
        maxDepth: Int = 3,
        ignoredNames: [String] = ScanRoot.defaultIgnoredNames,
        skillDirPatterns: [String] = ScanRoot.defaultSkillDirPatterns
    ) {
        self.id = id
        self.path = path
        self.maxDepth = maxDepth
        self.ignoredNames = ignoredNames
        self.skillDirPatterns = skillDirPatterns
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        path = try container.decode(String.self, forKey: .path)
        maxDepth = try container.decodeIfPresent(Int.self, forKey: .maxDepth) ?? 3
        ignoredNames = try container.decodeIfPresent([String].self, forKey: .ignoredNames) ?? Self.defaultIgnoredNames
        skillDirPatterns = try container.decodeIfPresent([String].self, forKey: .skillDirPatterns) ?? Self.defaultSkillDirPatterns
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(path, forKey: .path)
        try container.encode(maxDepth, forKey: .maxDepth)
        try container.encode(ignoredNames, forKey: .ignoredNames)
        try container.encode(skillDirPatterns, forKey: .skillDirPatterns)
    }
}
