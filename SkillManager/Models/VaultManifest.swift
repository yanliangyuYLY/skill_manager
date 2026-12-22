// Created by a

import Foundation

struct VaultManifest: Codable, Hashable, Sendable {
    static let currentVersion = "1.0"

    var version: String
    var scanTargets: [MountTarget]
    var scanRoots: [ScanRoot]
    var skills: [String: SkillItem]
    var profiles: [SkillProfile]

    enum CodingKeys: String, CodingKey {
        case version
        case scanTargets = "scan_targets"
        case scanRoots = "scan_roots"
        case skills
        case profiles
    }

    init(
        version: String,
        scanTargets: [MountTarget] = [],
        scanRoots: [ScanRoot] = [],
        skills: [String: SkillItem] = [:],
        profiles: [SkillProfile] = []
    ) {
        self.version = version
        self.scanTargets = scanTargets
        self.scanRoots = scanRoots
        self.skills = skills
        self.profiles = profiles
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(String.self, forKey: .version)
        scanTargets = try container.decodeIfPresent([MountTarget].self, forKey: .scanTargets) ?? []
        scanRoots = try container.decodeIfPresent([ScanRoot].self, forKey: .scanRoots) ?? []
        skills = try container.decodeIfPresent([String: SkillItem].self, forKey: .skills) ?? [:]
        profiles = try container.decodeIfPresent([SkillProfile].self, forKey: .profiles) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(scanTargets, forKey: .scanTargets)
        try container.encode(scanRoots, forKey: .scanRoots)
        try container.encode(skills, forKey: .skills)
        try container.encode(profiles, forKey: .profiles)
    }

    static func defaultPresetTargets() -> [MountTarget] {
        [
            MountTarget(
                id: "claude-global",
                name: "Claude Code (Global)",
                path: "~/.claude/skills",
                type: .global,
                mountMode: .symlink
            ),
            MountTarget(
                id: "gemini-global",
                name: "Gemini CLI (Global)",
                path: "~/.gemini/skills",
                type: .global,
                mountMode: .symlink
            ),
            MountTarget(
                id: "cursor-global",
                name: "Cursor (Global)",
                path: "~/.cursor/skills",
                type: .global,
                mountMode: .symlink
            ),
            MountTarget(
                id: "codex-global",
                name: "Codex (Global)",
                path: "~/.codex/skills",
                type: .global,
                mountMode: .symlink
            ),
        ]
    }

    static func defaultEmpty() -> VaultManifest {
        VaultManifest(
            version: currentVersion,
            scanTargets: defaultPresetTargets(),
            scanRoots: [],
            skills: [:],
            profiles: []
        )
    }
}

enum VaultManifestError: Error, Equatable, Hashable, Sendable {
    case skillKeyMismatch(key: String, id: String)
}

enum VaultManifestCodec: Hashable, Sendable {
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func encode(_ manifest: VaultManifest) throws -> Data {
        try makeEncoder().encode(manifest)
    }

    static func decode(from data: Data) throws -> VaultManifest {
        let manifest = try makeDecoder().decode(VaultManifest.self, from: data)
        for (key, skill) in manifest.skills where key != skill.id {
            throw VaultManifestError.skillKeyMismatch(key: key, id: skill.id)
        }
        return manifest
    }
}
