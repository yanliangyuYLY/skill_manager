// Created by a

import Darwin
import Foundation

enum TrashServiceError: Error, Equatable, LocalizedError, Sendable {
    case itemNotFound(String)
    case unsafePath(String)
    case notAValidSkillDirectory(String)

    var errorDescription: String? {
        switch self {
        case .itemNotFound(let id):
            return "废纸篓中找不到项目：\(id)"
        case .unsafePath(let path):
            return "拒绝操作废纸篓以外的路径：\(path)"
        case .notAValidSkillDirectory(let id):
            return "该项目不是可还原的 Skill 目录：\(id)"
        }
    }
}

struct TrashItem: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let originalName: String
    let url: URL
    let trashedAt: Date
    let byteSize: Int64
    let isDirectory: Bool
    let isRestorableSkill: Bool

    var formattedByteSize: String {
        ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }
}

struct TrashService: Sendable {
    let vaultRootURL: URL

    var trashDirectoryURL: URL {
        vaultRootURL.appendingPathComponent(".trash", isDirectory: true)
    }

    init(vaultRootURL: URL) {
        self.vaultRootURL = vaultRootURL
    }

    func listItems() throws -> [TrashItem] {
        guard LStatEntry.at(trashDirectoryURL) != nil else {
            return []
        }
        let trash = try realTrashDirectory()
        let children = try FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil, options: [])
        var items: [TrashItem] = []
        for child in children {
            let name = child.lastPathComponent
            if name.hasPrefix(".") {
                continue
            }
            items.append(makeItem(id: name, url: child))
        }
        items.sort { lhs, rhs in
            if lhs.trashedAt != rhs.trashedAt {
                return lhs.trashedAt > rhs.trashedAt
            }
            return lhs.id > rhs.id
        }
        return items
    }

    func restoreToVault(itemID: String, preferredFolderName: String? = nil) throws -> String {
        let source = try guardedChildURL(itemID: itemID)
        guard case .directory = LStatEntry.at(source) else {
            throw TrashServiceError.notAValidSkillDirectory(itemID)
        }
        guard hasRestorableSkillMarkdown(source) else {
            throw TrashServiceError.notAValidSkillDirectory(itemID)
        }
        let base = sanitizedFolderName(preferredFolderName ?? originalName(from: itemID))
        let folderName = availableFolderName(base: base)
        let destination = vaultRootURL.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.moveItem(at: source, to: destination)
        return folderName
    }

    func deleteItem(id: String) throws {
        let url = try guardedChildURL(itemID: id)
        try FileManager.default.removeItem(at: url)
    }

    func emptyTrash() throws -> Int {
        guard LStatEntry.at(trashDirectoryURL) != nil else {
            return 0
        }
        let trash = try realTrashDirectory()
        let children = try FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil, options: [])
        var removed = 0
        for child in children {
            let name = child.lastPathComponent
            if name.hasPrefix(".") {
                continue
            }
            try deleteItem(id: name)
            removed += 1
        }
        return removed
    }

    private func realTrashDirectory() throws -> URL {
        guard case .directory = LStatEntry.at(trashDirectoryURL) else {
            throw TrashServiceError.unsafePath(trashDirectoryURL.path)
        }
        return trashDirectoryURL
    }

    private func guardedChildURL(itemID: String) throws -> URL {
        if itemID.isEmpty || itemID.hasPrefix(".") || itemID.contains("/") || itemID.contains("..") || itemID.contains("\0") {
            throw TrashServiceError.unsafePath(itemID)
        }
        let trash = try realTrashDirectory()
        let child = trash.appendingPathComponent(itemID, isDirectory: false)
        let trashPath = lexicalPath(trash)
        let childPath = lexicalPath(child)
        guard childPath == trashPath + "/" + itemID else {
            throw TrashServiceError.unsafePath(itemID)
        }
        guard LStatEntry.at(child) != nil else {
            throw TrashServiceError.itemNotFound(itemID)
        }
        return child
    }

    private func lexicalPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        if path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    private func sanitizedFolderName(_ raw: String) -> String {
        if let valid = try? SkillHashing.validateFolderName(raw) {
            return valid
        }
        return "restored-skill"
    }

    private func availableFolderName(base: String) -> String {
        if !occupiesVaultName(base) {
            return base
        }
        let restored = base + "-restored"
        if !occupiesVaultName(restored) {
            return restored
        }
        var index = 2
        while occupiesVaultName("\(base)-restored-\(index)") {
            index += 1
        }
        return "\(base)-restored-\(index)"
    }

    private func occupiesVaultName(_ name: String) -> Bool {
        LStatEntry.at(vaultRootURL.appendingPathComponent(name, isDirectory: false)) != nil
    }

    private func makeItem(id: String, url: URL) -> TrashItem {
        let kind = LStatEntry.at(url)
        let isDirectory: Bool
        if case .directory = kind {
            isDirectory = true
        } else {
            isDirectory = false
        }
        return TrashItem(
            id: id,
            originalName: originalName(from: id),
            url: url,
            trashedAt: trashedAt(id: id, url: url),
            byteSize: byteSize(at: url),
            isDirectory: isDirectory,
            isRestorableSkill: isDirectory && hasRestorableSkillMarkdown(url)
        )
    }

    private func originalName(from id: String) -> String {
        guard let name = stampAndName(from: id)?.name, !name.isEmpty else {
            return id
        }
        return name
    }

    private func trashedAt(id: String, url: URL) -> Date {
        if let stamp = stampAndName(from: id)?.stamp, let date = dateFromStamp(stamp) {
            return date
        }
        return modificationDate(url)
    }

    private func dateFromStamp(_ stamp: String) -> Date? {
        let parts = stamp.split(separator: "-")
        guard parts.count == 2, parts[0].count == 8, parts[1].count == 6 else {
            return nil
        }
        let day = parts[0]
        let clock = parts[1]
        guard let year = Int(day.prefix(4)),
              let month = Int(day.dropFirst(4).prefix(2)),
              let dayOfMonth = Int(day.suffix(2)),
              let hour = Int(clock.prefix(2)),
              let minute = Int(clock.dropFirst(2).prefix(2)),
              let second = Int(clock.suffix(2)),
              (1...12).contains(month),
              (1...31).contains(dayOfMonth),
              (0...23).contains(hour),
              (0...59).contains(minute),
              (0...59).contains(second)
        else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        calendar.locale = Locale(identifier: "en_US_POSIX")
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = dayOfMonth
        components.hour = hour
        components.minute = minute
        components.second = second
        guard let date = calendar.date(from: components) else {
            return nil
        }
        let resolved = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard resolved.year == year,
              resolved.month == month,
              resolved.day == dayOfMonth,
              resolved.hour == hour,
              resolved.minute == minute,
              resolved.second == second
        else {
            return nil
        }
        return date
    }

    private func stampAndName(from id: String) -> (stamp: String, name: String)? {
        // yyyyMMdd-HHmmss-name：8 + 1 + 6 + 1
        guard id.count > 16 else {
            return nil
        }
        let characters = Array(id)
        guard characters[8] == "-", characters[15] == "-" else {
            return nil
        }
        let date = String(characters[0..<8])
        let time = String(characters[9..<15])
        guard date.allSatisfy(\.isNumber), time.allSatisfy(\.isNumber) else {
            return nil
        }
        let name = String(characters[16...])
        guard !name.isEmpty else {
            return nil
        }
        return (date + "-" + time, name)
    }

    private func modificationDate(_ url: URL) -> Date {
        var info = Darwin.stat()
        let ok = url.withUnsafeFileSystemRepresentation { pointer -> Bool in
            guard let pointer else {
                return false
            }
            return lstat(pointer, &info) == 0
        }
        guard ok else {
            return Date()
        }
        let seconds = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000
        return Date(timeIntervalSince1970: seconds)
    }

    private func byteSize(at url: URL) -> Int64 {
        guard let kind = LStatEntry.at(url) else {
            return 0
        }
        switch kind {
        case .regularFile(let byteCount):
            return byteCount
        case .directory:
            guard let children = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: []) else {
                return 0
            }
            return children.reduce(Int64(0)) { partial, child in
                partial + byteSize(at: child)
            }
        case .symbolicLink, .other:
            return 0
        }
    }

    private func hasRestorableSkillMarkdown(_ directory: URL) -> Bool {
        let url = directory.appendingPathComponent("SKILL.md", isDirectory: false)
        guard let kind = LStatEntry.at(url) else {
            return false
        }
        switch kind {
        case .regularFile:
            return true
        case .symbolicLink:
            return LStatEntry.targetExistsFollowingLink(url)
        case .directory, .other:
            return false
        }
    }
}
