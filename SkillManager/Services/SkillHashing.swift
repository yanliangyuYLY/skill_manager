// Created by a

import CryptoKit
import Foundation

enum SkillHashing: Sendable {
    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { byte in
            let digits = String(byte, radix: 16)
            return byte < 16 ? "0" + digits : digits
        }.joined()
    }

    static func skillMarkdownHash(in skillDirURL: URL) throws -> String {
        sha256Hex(of: try readSkillMarkdownData(in: skillDirURL))
    }

    static func readSkillMarkdownData(in skillDirURL: URL) throws -> Data {
        let url = skillDirURL.appendingPathComponent("SKILL.md", isDirectory: false)
        guard let kind = LStatEntry.at(url) else {
            throw SkillServiceError.missingSkillMarkdown(url)
        }
        switch kind {
        case .regularFile:
            return try Data(contentsOf: url)
        case .symbolicLink:
            guard LStatEntry.targetExistsFollowingLink(url) else {
                throw SkillServiceError.missingSkillMarkdown(url)
            }
            return try Data(contentsOf: url)
        case .directory, .other:
            throw SkillServiceError.missingSkillMarkdown(url)
        }
    }

    static func directoryContentHash(at directoryURL: URL) throws -> String {
        var records: [(path: String, line: String)] = []
        try collectHashRecords(in: directoryURL, relativePrefix: "", into: &records)
        records.sort { lhs, rhs in
            lhs.path.utf8.lexicographicallyPrecedes(rhs.path.utf8)
        }
        let payload = records.map(\.line).joined(separator: "\n")
        return sha256Hex(of: Data(payload.utf8))
    }

    static func stableTargetID(prefix: String, expandedPath: String) -> String {
        let standardized = (expandedPath as NSString).standardizingPath
        let hex = sha256Hex(of: Data(standardized.utf8))
        return "\(prefix)-\(hex.prefix(12))"
    }

    static func validateFolderName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix(".") || trimmed.contains("/") || trimmed.contains("..") {
            throw SkillServiceError.invalidFolderName(name)
        }
        return trimmed
    }

    private static func collectHashRecords(
        in directoryURL: URL,
        relativePrefix: String,
        into records: inout [(path: String, line: String)]
    ) throws {
        let children = try FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: []
        )
        for child in children {
            let name = child.lastPathComponent
            if name.hasPrefix(".") {
                continue
            }
            let relativePath = relativePrefix.isEmpty ? name : relativePrefix + "/" + name
            guard let kind = LStatEntry.at(child) else {
                continue
            }
            switch kind {
            case .symbolicLink(let destination):
                records.append((relativePath, relativePath + "\0" + "symlink:" + destination))
            case .directory:
                try collectHashRecords(in: child, relativePrefix: relativePath, into: &records)
            case .regularFile:
                let digest = sha256Hex(of: try Data(contentsOf: child))
                records.append((relativePath, relativePath + "\0" + digest))
            case .other:
                continue
            }
        }
    }
}
