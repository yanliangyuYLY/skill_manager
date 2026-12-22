// Created by a

import Darwin
import Foundation

enum FileDiffStatus: String, Equatable, Hashable, Sendable {
    case added
    case removed
    case modified
    case unchanged
}

enum DiffLineKind: String, Equatable, Hashable, Sendable {
    case context
    case added
    case removed
}

struct DiffLine: Identifiable, Equatable, Hashable, Sendable {
    let id: Int
    let kind: DiffLineKind
    let vaultLineNumber: Int?
    let incomingLineNumber: Int?
    let text: String
}

struct DiffHunk: Identifiable, Equatable, Hashable, Sendable {
    let id: Int
    
    let header: String
    let lines: [DiffLine]
}

enum TextDiffContent: Equatable, Hashable, Sendable {
    case identical
    case hunks([DiffHunk])
    case binaryOrTooLarge(reason: String)
}

struct FileDiffEntry: Identifiable, Equatable, Hashable, Sendable {
    var id: String { relativePath }
    let relativePath: String
    let status: FileDiffStatus
    let vaultByteCount: Int64?
    let incomingByteCount: Int64?
    let textDiff: TextDiffContent?
}

struct SkillDirectoryDiff: Equatable, Hashable, Sendable {
    let skillFolderName: String
    let vaultDirectoryPath: String
    let incomingDirectoryPath: String
    let vaultEstimatedTokens: Int
    let incomingEstimatedTokens: Int
    let files: [FileDiffEntry]

    var addedCount: Int { files.reduce(into: 0) { if $1.status == .added { $0 += 1 } } }
    var removedCount: Int { files.reduce(into: 0) { if $1.status == .removed { $0 += 1 } } }
    var modifiedCount: Int { files.reduce(into: 0) { if $1.status == .modified { $0 += 1 } } }
    var unchangedCount: Int { files.reduce(into: 0) { if $1.status == .unchanged { $0 += 1 } } }
    var hasDifferences: Bool { addedCount > 0 || removedCount > 0 || modifiedCount > 0 }
    var tokenDelta: Int { incomingEstimatedTokens - vaultEstimatedTokens }
}

struct SkillDiffService: Sendable {
    static let maxTextDiffBytes = 256 * 1024
    static let maxDiffLines = 3_000
    static let contextRadius = 3

    
    static func diffLines(
        vaultText: String,
        incomingText: String,
        contextRadius: Int = contextRadius
    ) -> TextDiffContent {
        let vaultNormalized = normalizedNewlines(vaultText)
        let incomingNormalized = normalizedNewlines(incomingText)
        if vaultNormalized == incomingNormalized {
            return .identical
        }
        let vaultLines = splitLines(vaultNormalized)
        let incomingLines = splitLines(incomingNormalized)
        
        if vaultLines.count > maxDiffLines || incomingLines.count > maxDiffLines {
            return .binaryOrTooLarge(reason: "超过 \(maxDiffLines) 行")
        }
        if vaultLines == incomingLines {
            return .identical
        }
        let script = editScript(vaultLines: vaultLines, incomingLines: incomingLines)
        let hunks = hunks(from: script, contextRadius: max(0, contextRadius))
        if hunks.isEmpty {
            return .identical
        }
        return .hunks(hunks)
    }

    
    static func compareDirectories(vaultURL: URL, incomingURL: URL, folderName: String) throws -> SkillDirectoryDiff {
        let vaultNodes = try collectNodes(at: vaultURL)
        let incomingNodes = try collectNodes(at: incomingURL)
        var paths = Set(vaultNodes.keys)
        paths.formUnion(incomingNodes.keys)
        var files: [FileDiffEntry] = []
        files.reserveCapacity(paths.count)
        for path in paths {
            files.append(try makeEntry(relativePath: path, vault: vaultNodes[path], incoming: incomingNodes[path]))
        }
        files.sort(by: fileSort)
        return SkillDirectoryDiff(
            skillFolderName: folderName,
            vaultDirectoryPath: (vaultURL.path as NSString).standardizingPath,
            incomingDirectoryPath: (incomingURL.path as NSString).standardizingPath,
            vaultEstimatedTokens: estimatedTokens(in: vaultURL),
            incomingEstimatedTokens: estimatedTokens(in: incomingURL),
            files: files
        )
    }

    static func mockDiff(for discovery: DiscoveredSkill, existingSkill: SkillItem?) -> SkillDirectoryDiff {
        let vaultText = existingSkill?.rawSkillMarkdown ?? ""
        let incomingText = mockIncomingMarkdown(for: discovery)
        let status: FileDiffStatus
        if existingSkill == nil {
            status = .added
        } else if vaultText == incomingText {
            status = .unchanged
        } else {
            status = .modified
        }
        let textDiff: TextDiffContent?
        if status == .unchanged {
            textDiff = nil
        } else {
            textDiff = diffLines(vaultText: existingSkill == nil ? "" : vaultText, incomingText: incomingText)
        }
        let entry = FileDiffEntry(
            relativePath: "SKILL.md",
            status: status,
            vaultByteCount: existingSkill == nil ? nil : Int64(vaultText.utf8.count),
            incomingByteCount: Int64(incomingText.utf8.count),
            textDiff: textDiff
        )
        return SkillDirectoryDiff(
            skillFolderName: discovery.folderName,
            vaultDirectoryPath: existingSkill.map(\.folderName) ?? "",
            incomingDirectoryPath: discovery.externalSymlinkTargetPath ?? discovery.discoveredPath,
            vaultEstimatedTokens: existingSkill?.estimatedTokens ?? 0,
            incomingEstimatedTokens: discovery.estimatedTokens,
            files: [entry]
        )
    }

    private struct ScriptLine {
        let kind: DiffLineKind
        let vaultLineNumber: Int?
        let incomingLineNumber: Int?
        let text: String
    }

    private enum Node {
        case file(url: URL, byteCount: Int64)
        case symlink(destination: String, byteCount: Int64)
    }

    private enum SideText {
        case text(String)
        case blocked(String)
    }

    private static func normalizedNewlines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func splitLines(_ normalized: String) -> [String] {
        if normalized.isEmpty {
            return []
        }
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if normalized.hasSuffix("\n"), !lines.isEmpty {
            lines.removeLast()
        }
        return lines
    }

    private static func editScript(vaultLines: [String], incomingLines: [String]) -> [ScriptLine] {
        var removedAtVault: [Int: String] = [:]
        var insertedAtIncoming: [Int: String] = [:]
        for change in incomingLines.difference(from: vaultLines) {
            switch change {
            case .remove(let offset, let element, _):
                removedAtVault[offset] = element
            case .insert(let offset, let element, _):
                insertedAtIncoming[offset] = element
            }
        }
        var script: [ScriptLine] = []
        script.reserveCapacity(vaultLines.count + incomingLines.count)
        var vaultIndex = 0
        var incomingIndex = 0
        while vaultIndex < vaultLines.count || incomingIndex < incomingLines.count {
            if vaultIndex < vaultLines.count, removedAtVault[vaultIndex] != nil {
                script.append(ScriptLine(
                    kind: .removed,
                    vaultLineNumber: vaultIndex + 1,
                    incomingLineNumber: nil,
                    text: vaultLines[vaultIndex]
                ))
                vaultIndex += 1
                continue
            }
            if incomingIndex < incomingLines.count, insertedAtIncoming[incomingIndex] != nil {
                script.append(ScriptLine(
                    kind: .added,
                    vaultLineNumber: nil,
                    incomingLineNumber: incomingIndex + 1,
                    text: incomingLines[incomingIndex]
                ))
                incomingIndex += 1
                continue
            }
            if vaultIndex < vaultLines.count, incomingIndex < incomingLines.count {
                script.append(ScriptLine(
                    kind: .context,
                    vaultLineNumber: vaultIndex + 1,
                    incomingLineNumber: incomingIndex + 1,
                    text: vaultLines[vaultIndex]
                ))
                vaultIndex += 1
                incomingIndex += 1
                continue
            }
            if vaultIndex < vaultLines.count {
                script.append(ScriptLine(
                    kind: .removed,
                    vaultLineNumber: vaultIndex + 1,
                    incomingLineNumber: nil,
                    text: vaultLines[vaultIndex]
                ))
                vaultIndex += 1
                continue
            }
            if incomingIndex < incomingLines.count {
                script.append(ScriptLine(
                    kind: .added,
                    vaultLineNumber: nil,
                    incomingLineNumber: incomingIndex + 1,
                    text: incomingLines[incomingIndex]
                ))
                incomingIndex += 1
            }
        }
        return script
    }

    private static func hunks(from script: [ScriptLine], contextRadius: Int) -> [DiffHunk] {
        var ranges: [Range<Int>] = []
        for (index, line) in script.enumerated() where line.kind != .context {
            let lower = max(0, index - contextRadius)
            let upper = min(script.count, index + contextRadius + 1)
            ranges.append(lower..<upper)
        }
        var merged: [Range<Int>] = []
        for range in ranges {
            if let last = merged.last, last.upperBound >= range.lowerBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        var nextLineID = 1
        var hunks: [DiffHunk] = []
        hunks.reserveCapacity(merged.count)
        for (hunkIndex, range) in merged.enumerated() {
            let slice = Array(script[range])
            var lines: [DiffLine] = []
            lines.reserveCapacity(slice.count)
            for line in slice {
                lines.append(DiffLine(
                    id: nextLineID,
                    kind: line.kind,
                    vaultLineNumber: line.vaultLineNumber,
                    incomingLineNumber: line.incomingLineNumber,
                    text: line.text
                ))
                nextLineID += 1
            }
            let vaultNumbers = lines.compactMap(\.vaultLineNumber)
            let incomingNumbers = lines.compactMap(\.incomingLineNumber)
            let header = "@@ -\(sideRange(numbers: vaultNumbers, preceding: precedingNumber(in: script, before: range.lowerBound, vault: true))) +\(sideRange(numbers: incomingNumbers, preceding: precedingNumber(in: script, before: range.lowerBound, vault: false))) @@"
            hunks.append(DiffHunk(id: hunkIndex + 1, header: header, lines: lines))
        }
        return hunks
    }

    private static func sideRange(numbers: [Int], preceding: Int) -> String {
        guard let first = numbers.first else {
            return "\(preceding),0"
        }
        return "\(first),\(numbers.count)"
    }

    private static func precedingNumber(in script: [ScriptLine], before index: Int, vault: Bool) -> Int {
        var cursor = index
        while cursor > 0 {
            cursor -= 1
            let number = vault ? script[cursor].vaultLineNumber : script[cursor].incomingLineNumber
            if let number {
                return number
            }
        }
        return 0
    }

    private static func collectNodes(at directoryURL: URL) throws -> [String: Node] {
        guard LStatEntry.isExistingDirectoryFollowing(directoryURL) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: directoryURL.path])
        }
        var nodes: [String: Node] = [:]
        try walk(directoryURL, relativePrefix: "", into: &nodes)
        return nodes
    }

    private static func walk(_ directoryURL: URL, relativePrefix: String, into nodes: inout [String: Node]) throws {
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
                nodes[relativePath] = .symlink(destination: destination, byteCount: Int64(destination.utf8.count))
            case .directory:
                try walk(child, relativePrefix: relativePath, into: &nodes)
            case .regularFile(let byteCount):
                nodes[relativePath] = .file(url: child, byteCount: byteCount)
            case .other:
                continue
            }
        }
    }

    private static func makeEntry(relativePath: String, vault: Node?, incoming: Node?) throws -> FileDiffEntry {
        switch (vault, incoming) {
        case let (.file(vaultURL, vaultBytes), .file(incomingURL, incomingBytes)):
            return try fileEntry(
                relativePath: relativePath,
                statusIfDifferent: .modified,
                vaultURL: vaultURL,
                vaultBytes: vaultBytes,
                incomingURL: incomingURL,
                incomingBytes: incomingBytes
            )
        case let (.file(vaultURL, vaultBytes), nil):
            return try oneSidedFile(
                relativePath: relativePath,
                status: .removed,
                vaultURL: vaultURL,
                vaultBytes: vaultBytes,
                incomingURL: nil,
                incomingBytes: nil
            )
        case let (nil, .file(incomingURL, incomingBytes)):
            return try oneSidedFile(
                relativePath: relativePath,
                status: .added,
                vaultURL: nil,
                vaultBytes: nil,
                incomingURL: incomingURL,
                incomingBytes: incomingBytes
            )
        case let (.symlink(vaultDestination, vaultBytes), .symlink(incomingDestination, incomingBytes)):
            if vaultDestination == incomingDestination {
                return FileDiffEntry(
                    relativePath: relativePath,
                    status: .unchanged,
                    vaultByteCount: vaultBytes,
                    incomingByteCount: incomingBytes,
                    textDiff: nil
                )
            }
            return FileDiffEntry(
                relativePath: relativePath,
                status: .modified,
                vaultByteCount: vaultBytes,
                incomingByteCount: incomingBytes,
                textDiff: diffLines(vaultText: vaultDestination, incomingText: incomingDestination)
            )
        case let (.symlink(destination, vaultBytes), nil):
            return FileDiffEntry(
                relativePath: relativePath,
                status: .removed,
                vaultByteCount: vaultBytes,
                incomingByteCount: nil,
                textDiff: diffLines(vaultText: destination, incomingText: "")
            )
        case let (nil, .symlink(destination, incomingBytes)):
            return FileDiffEntry(
                relativePath: relativePath,
                status: .added,
                vaultByteCount: nil,
                incomingByteCount: incomingBytes,
                textDiff: diffLines(vaultText: "", incomingText: destination)
            )
        case (.file(_, _), .symlink(_, _)), (.symlink(_, _), .file(_, _)):
            return FileDiffEntry(
                relativePath: relativePath,
                status: .modified,
                vaultByteCount: byteCount(of: vault),
                incomingByteCount: byteCount(of: incoming),
                textDiff: .binaryOrTooLarge(reason: "条目类型不一致")
            )
        case (nil, nil):
            return missingEntry(relativePath)
        }
    }

    private static func fileEntry(
        relativePath: String,
        statusIfDifferent: FileDiffStatus,
        vaultURL: URL,
        vaultBytes: Int64,
        incomingURL: URL,
        incomingBytes: Int64
    ) throws -> FileDiffEntry {
        let same = try filesAreEqual(
            vaultURL: vaultURL,
            vaultBytes: vaultBytes,
            incomingURL: incomingURL,
            incomingBytes: incomingBytes
        )
        if same {
            return FileDiffEntry(
                relativePath: relativePath,
                status: .unchanged,
                vaultByteCount: vaultBytes,
                incomingByteCount: incomingBytes,
                textDiff: nil
            )
        }
        let textDiff = try textDiffForFiles(
            vaultURL: vaultURL,
            vaultBytes: vaultBytes,
            incomingURL: incomingURL,
            incomingBytes: incomingBytes
        )
        return FileDiffEntry(
            relativePath: relativePath,
            status: statusIfDifferent,
            vaultByteCount: vaultBytes,
            incomingByteCount: incomingBytes,
            textDiff: textDiff
        )
    }

    private static func oneSidedFile(
        relativePath: String,
        status: FileDiffStatus,
        vaultURL: URL?,
        vaultBytes: Int64?,
        incomingURL: URL?,
        incomingBytes: Int64?
    ) throws -> FileDiffEntry {
        let textDiff = try textDiffForOptionalFiles(
            vaultURL: vaultURL,
            vaultBytes: vaultBytes ?? 0,
            incomingURL: incomingURL,
            incomingBytes: incomingBytes ?? 0
        )
        return FileDiffEntry(
            relativePath: relativePath,
            status: status,
            vaultByteCount: vaultBytes,
            incomingByteCount: incomingBytes,
            textDiff: textDiff
        )
    }

    private static func missingEntry(_ relativePath: String) -> FileDiffEntry {
        FileDiffEntry(
            relativePath: relativePath,
            status: .unchanged,
            vaultByteCount: nil,
            incomingByteCount: nil,
            textDiff: nil
        )
    }

    private static func byteCount(of node: Node?) -> Int64? {
        switch node {
        case .file(_, let byteCount), .symlink(_, let byteCount):
            return byteCount
        case nil:
            return nil
        }
    }

    private static func filesAreEqual(
        vaultURL: URL,
        vaultBytes: Int64,
        incomingURL: URL,
        incomingBytes: Int64
    ) throws -> Bool {
        if vaultBytes != incomingBytes {
            return false
        }
        if vaultBytes <= Int64(maxTextDiffBytes) {
            return try readRegularFile(at: vaultURL) == readRegularFile(at: incomingURL)
        }
        return try streamedEqual(vaultURL, incomingURL)
    }

    private static func textDiffForFiles(
        vaultURL: URL,
        vaultBytes: Int64,
        incomingURL: URL,
        incomingBytes: Int64
    ) throws -> TextDiffContent {
        try textDiffForOptionalFiles(
            vaultURL: vaultURL,
            vaultBytes: vaultBytes,
            incomingURL: incomingURL,
            incomingBytes: incomingBytes
        )
    }

    private static func textDiffForOptionalFiles(
        vaultURL: URL?,
        vaultBytes: Int64,
        incomingURL: URL?,
        incomingBytes: Int64
    ) throws -> TextDiffContent {
        let vaultSide = try sideText(url: vaultURL, byteCount: vaultBytes)
        let incomingSide = try sideText(url: incomingURL, byteCount: incomingBytes)
        switch (vaultSide, incomingSide) {
        case (.blocked(let reason), _), (_, .blocked(let reason)):
            return .binaryOrTooLarge(reason: reason)
        case let (.text(vaultText), .text(incomingText)):
            return diffLines(vaultText: vaultText, incomingText: incomingText)
        }
    }

    private static func sideText(url: URL?, byteCount: Int64) throws -> SideText {
        if byteCount > Int64(maxTextDiffBytes) {
            return .blocked("超过 \(maxTextDiffBytes) 字节")
        }
        let data: Data
        if let url {
            data = try readRegularFile(at: url)
        } else {
            data = Data()
        }
        if data.contains(0) {
            return .blocked("包含空字节")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return .blocked("不是 UTF-8 文本")
        }
        return .text(text)
    }

    private static func readRegularFile(at url: URL) throws -> Data {
        let fd = try openNoFollow(url)
        defer { close(fd) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        return try handle.readToEnd() ?? Data()
    }

    private static func streamedEqual(_ lhs: URL, _ rhs: URL) throws -> Bool {
        let left = try openNoFollow(lhs)
        defer { close(left) }
        let right = try openNoFollow(rhs)
        defer { close(right) }
        let leftHandle = FileHandle(fileDescriptor: left, closeOnDealloc: false)
        let rightHandle = FileHandle(fileDescriptor: right, closeOnDealloc: false)
        let chunk = 64 * 1024
        while true {
            let leftData = try leftHandle.read(upToCount: chunk) ?? Data()
            let rightData = try rightHandle.read(upToCount: chunk) ?? Data()
            if leftData != rightData {
                return false
            }
            if leftData.isEmpty {
                return true
            }
        }
    }

    private static func openNoFollow(_ url: URL) throws -> Int32 {
        let fd = url.withUnsafeFileSystemRepresentation { pointer -> Int32 in
            guard let pointer else {
                errno = EINVAL
                return -1
            }
            return Darwin.open(pointer, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        if fd < 0 {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(errno),
                userInfo: [NSFilePathErrorKey: url.path]
            )
        }
        return fd
    }

    private static func estimatedTokens(in directory: URL) -> Int {
        let url = directory.appendingPathComponent("SKILL.md", isDirectory: false)
        guard case .regularFile(let byteCount) = LStatEntry.at(url) else {
            return 0
        }
        if byteCount > Int64(maxTextDiffBytes) {
            return Int((byteCount + 3) / 4)
        }
        guard let data = try? readRegularFile(at: url) else {
            return 0
        }
        let text = String(decoding: data, as: UTF8.self)
        return Int(ceil(Double(text.count) / 4.0))
    }

    private static func mockIncomingMarkdown(for discovery: DiscoveredSkill) -> String {
        "---\nname: \(discovery.nativeName)\ndescription: \(discovery.nativeDescription)\n---\n"
    }

    private static func fileSort(_ lhs: FileDiffEntry, _ rhs: FileDiffEntry) -> Bool {
        let lhsSkill = lhs.relativePath == "SKILL.md"
        let rhsSkill = rhs.relativePath == "SKILL.md"
        if lhsSkill != rhsSkill {
            return lhsSkill
        }
        let lhsChanged = lhs.status != .unchanged
        let rhsChanged = rhs.status != .unchanged
        if lhsChanged != rhsChanged {
            return lhsChanged
        }
        return lhs.relativePath < rhs.relativePath
    }
}
