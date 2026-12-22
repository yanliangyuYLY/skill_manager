// Created by a

import Foundation

enum SummarySource: String, Hashable, Sendable {
    case manual
    case ai
    case native
}

enum AssetStatus: String, CaseIterable, Hashable, Sendable {
    case active
    case stored
    case unmanaged
}

struct SkillFileNode: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let relativePath: String
    let isDirectory: Bool
    let sizeBytes: Int64?
    var children: [SkillFileNode]?

    init(name: String, relativePath: String, isDirectory: Bool, sizeBytes: Int64?, children: [SkillFileNode]?) {
        self.id = relativePath
        self.name = name
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.children = children
    }
}

struct SkillItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var folderName: String
    var nativeName: String
    var nativeDescription: String
    var userSummary: String?
    var aiSummary: String?
    var summaryBasedOnHash: String?
    var userNotes: String?
    var tags: [String]
    var sourceURL: String?
    var mountedTargets: [String]
    var estimatedTokens: Int
    var updatedAt: Date

    var currentSkillMarkdownHash: String?
    var rawSkillMarkdown: String?
    var fileTree: [SkillFileNode]
    var mountHealthByTargetID: [String: MountHealth]

    enum CodingKeys: String, CodingKey {
        case id
        case folderName = "folder_name"
        case nativeName = "native_name"
        case nativeDescription = "native_description"
        case userSummary = "user_summary"
        case aiSummary = "ai_summary"
        case summaryBasedOnHash = "summary_based_on_hash"
        case userNotes = "user_notes"
        case tags
        case sourceURL = "source_url"
        case mountedTargets = "mounted_targets"
        case estimatedTokens = "estimated_tokens"
        case updatedAt = "updated_at"
    }

    init(
        id: String,
        folderName: String,
        nativeName: String,
        nativeDescription: String = "",
        userSummary: String? = nil,
        aiSummary: String? = nil,
        summaryBasedOnHash: String? = nil,
        userNotes: String? = nil,
        tags: [String] = [],
        sourceURL: String? = nil,
        mountedTargets: [String] = [],
        estimatedTokens: Int = 0,
        updatedAt: Date,
        currentSkillMarkdownHash: String? = nil,
        rawSkillMarkdown: String? = nil,
        fileTree: [SkillFileNode] = [],
        mountHealthByTargetID: [String: MountHealth] = [:]
    ) {
        self.id = id
        self.folderName = folderName
        self.nativeName = nativeName
        self.nativeDescription = nativeDescription
        self.userSummary = userSummary
        self.aiSummary = aiSummary
        self.summaryBasedOnHash = summaryBasedOnHash
        self.userNotes = userNotes
        self.tags = tags
        self.sourceURL = sourceURL
        self.mountedTargets = mountedTargets
        self.estimatedTokens = estimatedTokens
        self.updatedAt = updatedAt
        self.currentSkillMarkdownHash = currentSkillMarkdownHash
        self.rawSkillMarkdown = rawSkillMarkdown
        self.fileTree = fileTree
        self.mountHealthByTargetID = mountHealthByTargetID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        folderName = try container.decode(String.self, forKey: .folderName)
        nativeName = try container.decode(String.self, forKey: .nativeName)
        nativeDescription = try container.decodeIfPresent(String.self, forKey: .nativeDescription) ?? ""
        userSummary = try container.decodeIfPresent(String.self, forKey: .userSummary)
        aiSummary = try container.decodeIfPresent(String.self, forKey: .aiSummary)
        summaryBasedOnHash = try container.decodeIfPresent(String.self, forKey: .summaryBasedOnHash)
        userNotes = try container.decodeIfPresent(String.self, forKey: .userNotes)
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL)
        mountedTargets = try container.decodeIfPresent([String].self, forKey: .mountedTargets) ?? []
        estimatedTokens = try container.decodeIfPresent(Int.self, forKey: .estimatedTokens) ?? 0
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        currentSkillMarkdownHash = nil
        rawSkillMarkdown = nil
        fileTree = []
        mountHealthByTargetID = [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(folderName, forKey: .folderName)
        try container.encode(nativeName, forKey: .nativeName)
        try container.encode(nativeDescription, forKey: .nativeDescription)
        try container.encodeIfPresent(userSummary, forKey: .userSummary)
        try container.encodeIfPresent(aiSummary, forKey: .aiSummary)
        try container.encodeIfPresent(summaryBasedOnHash, forKey: .summaryBasedOnHash)
        try container.encodeIfPresent(userNotes, forKey: .userNotes)
        try container.encode(tags, forKey: .tags)
        try container.encodeIfPresent(sourceURL, forKey: .sourceURL)
        try container.encode(mountedTargets, forKey: .mountedTargets)
        try container.encode(estimatedTokens, forKey: .estimatedTokens)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    var summarySource: SummarySource {
        if !Self.trimmed(userSummary).isEmpty {
            return .manual
        }
        if !Self.trimmed(aiSummary).isEmpty {
            return .ai
        }
        return .native
    }

    var effectiveSummary: String {
        let manual = Self.trimmed(userSummary)
        if !manual.isEmpty {
            return manual
        }
        let ai = Self.trimmed(aiSummary)
        if !ai.isEmpty {
            return ai
        }
        return Self.trimmed(nativeDescription)
    }

    var isUsingNativeFallback: Bool {
        summarySource == .native && !Self.trimmed(nativeDescription).isEmpty
    }

    var isSummaryStale: Bool {
        guard summarySource != .native else {
            return false
        }
        let based = Self.trimmed(summaryBasedOnHash)
        let current = Self.trimmed(currentSkillMarkdownHash)
        guard !based.isEmpty, !current.isEmpty else {
            return false
        }
        return based != current
    }

    var assetStatus: AssetStatus {
        mountedTargets.isEmpty ? .stored : .active
    }
    
    var formattedTokenEstimate: String {
        if estimatedTokens < 1000 {
            return "~\(estimatedTokens) tokens"
        }
        let tenths = (estimatedTokens * 10 + 500) / 1000
        let whole = tenths / 10
        let fraction = tenths % 10
        return "~\(whole).\(fraction)k tokens"
    }

    func matches(query: String) -> Bool {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedQuery.isEmpty {
            return true
        }
        if folderName.localizedCaseInsensitiveContains(trimmedQuery)
            || nativeName.localizedCaseInsensitiveContains(trimmedQuery)
            || nativeDescription.localizedCaseInsensitiveContains(trimmedQuery) {
            return true
        }
        if let userSummary, userSummary.localizedCaseInsensitiveContains(trimmedQuery) {
            return true
        }
        if let aiSummary, aiSummary.localizedCaseInsensitiveContains(trimmedQuery) {
            return true
        }
        if let userNotes, userNotes.localizedCaseInsensitiveContains(trimmedQuery) {
            return true
        }
        return tags.contains { $0.localizedCaseInsensitiveContains(trimmedQuery) }
    }

    private static func trimmed(_ value: String?) -> String {
        value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
