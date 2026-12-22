// Created by a

import Foundation

struct ParsedSkillMetadata: Equatable, Sendable {
    let nativeName: String
    let nativeDescription: String
    let rawSkillMarkdown: String
    let skillMarkdownHash: String
    let estimatedTokens: Int
    let fileTree: [SkillFileNode]
}

enum SkillMetadataParser: Sendable {
    static func parseSkillDirectory(at dirURL: URL) throws -> ParsedSkillMetadata {
        let data = try SkillHashing.readSkillMarkdownData(in: dirURL)
        let rawSkillMarkdown = String(decoding: data, as: UTF8.self)
        let fields = frontmatterFields(in: rawSkillMarkdown)
        let nativeName = nonEmpty(fields.name) ?? dirURL.lastPathComponent
        let nativeDescription = fields.description ?? ""
        let fileTree = try makeTree(directory: dirURL, relativePrefix: "")
        return ParsedSkillMetadata(
            nativeName: nativeName,
            nativeDescription: nativeDescription,
            rawSkillMarkdown: rawSkillMarkdown,
            skillMarkdownHash: SkillHashing.sha256Hex(of: data),
            estimatedTokens: Int(ceil(Double(rawSkillMarkdown.count) / 4.0)),
            fileTree: fileTree
        )
    }

    private struct FrontmatterFields {
        var name: String?
        var description: String?
    }

    private enum YAMLChomp {
        case clip
        case strip
        case keep
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : value
    }

    
    private static func frontmatterFields(in text: String) -> FrontmatterFields {
        let all = lines(of: text)
        guard all.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return FrontmatterFields()
        }
        var closingIndex: Int?
        if all.count > 1 {
            for index in 1..<all.count where all[index].trimmingCharacters(in: .whitespaces) == "---" {
                closingIndex = index
                break
            }
        }
        guard let closingIndex else {
            return FrontmatterFields()
        }
        return parseFields(Array(all[1..<closingIndex]))
    }

    private static func lines(of text: String) -> [String] {
        var normalized = text
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }
        normalized = normalized.replacingOccurrences(of: "\r\n", with: "\n")
        normalized = normalized.replacingOccurrences(of: "\r", with: "\n")
        return normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    private static func parseFields(_ lines: [String]) -> FrontmatterFields {
        var fields = FrontmatterFields()
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                index += 1
                continue
            }
            guard let (key, value) = keyValue(from: line) else {
                index += 1
                continue
            }
            let decoded: String
            if let indicator = blockIndicator(value) {
                let block = parseBlock(lines, from: index + 1, literal: indicator.literal, chomp: indicator.chomp)
                decoded = block.text
                index = block.nextIndex
            } else {
                decoded = decodeScalar(value)
                index += 1
            }
            if key == "name" {
                fields.name = decoded
            } else if key == "description" {
                fields.description = decoded
            }
        }
        return fields
    }

    private static func keyValue(from line: String) -> (key: String, value: String)? {
        guard let colon = line.firstIndex(of: ":") else {
            return nil
        }
        let key = line[..<colon].trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, key.rangeOfCharacter(from: .whitespaces) == nil else {
            return nil
        }
        let rawValue = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return (key, rawValue)
    }

    private static func blockIndicator(_ value: String) -> (literal: Bool, chomp: YAMLChomp)? {
        switch value {
        case "|":
            return (true, .clip)
        case "|-":
            return (true, .strip)
        case "|+":
            return (true, .keep)
        case ">":
            return (false, .clip)
        case ">-":
            return (false, .strip)
        case ">+":
            return (false, .keep)
        default:
            return nil
        }
    }

    private static func parseBlock(
        _ lines: [String],
        from start: Int,
        literal: Bool,
        chomp: YAMLChomp
    ) -> (text: String, nextIndex: Int) {
        var index = start
        var contentIndent: Int?
        var collected: [String] = []
        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                collected.append("")
                index += 1
                continue
            }
            let leading = line.prefix(while: { $0 == " " }).count
            if let contentIndent {
                if leading < contentIndent {
                    break
                }
                collected.append(String(line.dropFirst(contentIndent)))
            } else if leading == 0 {
                break
            } else {
                contentIndent = leading
                collected.append(String(line.dropFirst(leading)))
            }
            index += 1
        }
        let raw = literal ? literalText(collected) : foldedText(collected)
        return (applyChomp(raw, chomp), index)
    }

    private static func literalText(_ lines: [String]) -> String {
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\n") + "\n"
    }

    
    private static func foldedText(_ lines: [String]) -> String {
        guard !lines.isEmpty else { return "" }
        var result = ""
        for line in lines {
            if line.isEmpty {
                if !result.isEmpty && !result.hasSuffix("\n") {
                    result.append("\n")
                }
                result.append("\n")
            } else if result.isEmpty || result.hasSuffix("\n") {
                result.append(line)
            } else {
                result.append(" ")
                result.append(line)
            }
        }
        if !result.hasSuffix("\n") {
            result.append("\n")
        }
        return result
    }

    private static func applyChomp(_ text: String, _ chomp: YAMLChomp) -> String {
        switch chomp {
        case .keep:
            return text
        case .strip:
            var value = text
            while value.hasSuffix("\n") {
                value.removeLast()
            }
            return value
        case .clip:
            var value = text
            while value.hasSuffix("\n\n") {
                value.removeLast()
            }
            return value
        }
    }

    private static func decodeScalar(_ raw: String) -> String {
        if raw.count >= 2, raw.hasPrefix("\""), raw.hasSuffix("\"") {
            return decodeDoubleQuoted(raw.dropFirst().dropLast())
        }
        if raw.count >= 2, raw.hasPrefix("'"), raw.hasSuffix("'") {
            return raw.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'")
        }
        return raw
    }

    private static func decodeDoubleQuoted<S: StringProtocol>(_ raw: S) -> String {
        var result = ""
        var escaping = false
        for character in raw {
            if escaping {
                switch character {
                case "n":
                    result.append("\n")
                case "t":
                    result.append("\t")
                case "r":
                    result.append("\r")
                default:
                    result.append(character)
                }
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        return result
    }

    private static func makeTree(directory: URL, relativePrefix: String) throws -> [SkillFileNode] {
        let children = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        )
        var nodes: [SkillFileNode] = []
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
            case .directory:
                let nested = try makeTree(directory: child, relativePrefix: relativePath)
                nodes.append(SkillFileNode(
                    name: name,
                    relativePath: relativePath,
                    isDirectory: true,
                    sizeBytes: nil,
                    children: nested
                ))
            case .regularFile(let byteCount):
                nodes.append(SkillFileNode(
                    name: name,
                    relativePath: relativePath,
                    isDirectory: false,
                    sizeBytes: byteCount,
                    children: nil
                ))
            case .symbolicLink, .other:
                nodes.append(SkillFileNode(
                    name: name,
                    relativePath: relativePath,
                    isDirectory: false,
                    sizeBytes: nil,
                    children: nil
                ))
            }
        }
        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.utf8.lexicographicallyPrecedes(rhs.name.utf8)
        }
    }
}
