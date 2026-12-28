// Created by a

import Darwin
import Foundation

enum SkillServiceError: Error, Equatable, LocalizedError, Sendable {
    case invalidFolderName(String)
    case missingSkillMarkdown(URL)
    case vaultSkillNotFound(String)
    case targetNotFound(String)
    case targetOccupied(path: String)
    case duplicateNativeNameOnTarget(nativeName: String, existingFolderName: String, targetName: String)
    case copyVerificationFailed(source: URL, destination: URL)
    case unsafeUnmountTarget(path: String, reason: String)
    case directoryDrifted(path: String)

    var errorDescription: String? {
        switch self {
        case .invalidFolderName(let name):
            return "非法的文件夹名称：\(name)"
        case .missingSkillMarkdown(let url):
            return "缺少 SKILL.md：\(url.path)"
        case .vaultSkillNotFound(let name):
            return "中心库中不存在 Skill：\(name)"
        case .targetNotFound(let name):
            return "找不到目标目录：\(name)"
        case .targetOccupied(let path):
            return "目标位置已被其他目录或文件占用：\(path)"
        case .duplicateNativeNameOnTarget(let nativeName, let existingFolderName, let targetName):
            return "目标 \(targetName) 上已存在同名 Skill \(nativeName)（\(existingFolderName)）"
        case .copyVerificationFailed(let source, let destination):
            return "复制后目录哈希校验不一致：\(source.path) → \(destination.path)"
        case .unsafeUnmountTarget(let path, let reason):
            return "拒绝卸载 \(path)：\(reason)"
        case .directoryDrifted(let path):
            return "目标目录与中心库内容不一致，拒绝直接删除：\(path)"
        }
    }
}

enum LStatEntry: Sendable {
    case symbolicLink(destination: String)
    case directory
    case regularFile(byteCount: Int64)
    case other

    static func at(_ url: URL) -> LStatEntry? {
        let info = lstatInfo(url)
        guard let info else { return nil }
        let typeBits = mode_t(info.st_mode) & S_IFMT
        if typeBits == S_IFLNK {
            return .symbolicLink(destination: symlinkDestination(url) ?? "")
        }
        if typeBits == S_IFDIR {
            return .directory
        }
        if typeBits == S_IFREG {
            return .regularFile(byteCount: Int64(info.st_size))
        }
        return .other
    }

    static func isSymbolicLink(_ url: URL) -> Bool {
        if case .symbolicLink = at(url) {
            return true
        }
        return false
    }

    static func targetExistsFollowingLink(_ url: URL) -> Bool {
        followedStat(url) != nil
    }

    static func isExistingDirectoryFollowing(_ url: URL) -> Bool {
        guard let info = followedStat(url) else { return false }
        return (mode_t(info.st_mode) & S_IFMT) == S_IFDIR
    }

    private static func followedStat(_ url: URL) -> Darwin.stat? {
        var info = Darwin.stat()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            url.withUnsafeFileSystemRepresentation { fileSystemPath -> Int32 in
                guard let fileSystemPath else { return -1 }
                return fstatat(AT_FDCWD, fileSystemPath, pointer, 0)
            }
        }
        return result == 0 ? info : nil
    }

    static func symlinkDestination(_ url: URL) -> String? {
        url.withUnsafeFileSystemRepresentation { fileSystemPath in
            guard let fileSystemPath else { return nil }
            var capacity = 1024
            while true {
                var buffer = [CChar](repeating: 0, count: capacity)
                let count = readlink(fileSystemPath, &buffer, capacity - 1)
                if count < 0 {
                    return nil
                }
                if count < capacity - 1 {
                    buffer[count] = 0
                    return String(cString: buffer)
                }
                capacity *= 2
            }
        }
    }

    private static func lstatInfo(_ url: URL) -> Darwin.stat? {
        var info = Darwin.stat()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            url.withUnsafeFileSystemRepresentation { fileSystemPath -> Int32 in
                guard let fileSystemPath else { return Int32(-1) }
                return lstat(fileSystemPath, pointer)
            }
        }
        return result == 0 ? info : nil
    }
}

struct DirectoryMountManager: Sendable {
    let vaultRootURL: URL

    init(vaultRootURL: URL) {
        self.vaultRootURL = vaultRootURL
    }

    var trashDirectoryURL: URL {
        vaultRootURL.appendingPathComponent(".trash", isDirectory: true)
    }

    func moveToTrash(itemAt url: URL, forceCrossVolumeCopy: Bool = false) throws -> URL {
        let trash = trashDirectoryURL
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let baseName = "\(Self.trashStamp(for: Date()))-\(url.lastPathComponent)"
        var destination = trash.appendingPathComponent(baseName, isDirectory: false)
        var suffix = 2
        while LStatEntry.at(destination) != nil {
            destination = trash.appendingPathComponent("\(baseName)-\(suffix)", isDirectory: false)
            suffix += 1
        }
        let crossVolume = forceCrossVolumeCopy || !isSameVolume(itemAt: url, directory: trash)
        if !crossVolume {
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
        try copyVerifyAndRemoveAcrossVolumes(from: url, to: destination)
        return destination
    }

    func copyDirectoryVerified(from source: URL, to destination: URL) throws {
        guard isRealDirectory(source) else {
            throw SkillServiceError.targetOccupied(path: source.path)
        }
        guard LStatEntry.at(destination) == nil else {
            throw SkillServiceError.targetOccupied(path: destination.path)
        }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        do {
            try FileManager.default.copyItem(at: source, to: destination)
            let sourceHash = try SkillHashing.directoryContentHash(at: source)
            let destinationHash = try SkillHashing.directoryContentHash(at: destination)
            guard sourceHash == destinationHash else {
                removePartialCopy(at: destination)
                throw SkillServiceError.copyVerificationFailed(source: source, destination: destination)
            }
        } catch let error as SkillServiceError {
            removePartialCopy(at: destination)
            throw error
        } catch {
            removePartialCopy(at: destination)
            throw error
        }
    }

    func inspectMountHealth(skillFolderName: String, in target: MountTarget) -> MountHealth {
        guard let folderName = try? SkillHashing.validateFolderName(skillFolderName) else {
            return .conflict(reason: "非法的文件夹名称")
        }
        let mountPoint = mountPointURL(folderName, target: target)
        guard let kind = LStatEntry.at(mountPoint) else {
            return .unmounted
        }
        switch kind {
        case .directory:
            let vaultURL = vaultSkillURL(folderName)
            guard isRealDirectory(vaultURL) else {
                return .conflict(reason: "中心库缺少对应 Skill 目录")
            }
            guard hasSkillMarkdown(mountPoint) else {
                return .conflict(reason: "目标路径已存在同名目录（缺少 SKILL.md）")
            }
            do {
                let vaultHash = try SkillHashing.directoryContentHash(at: vaultURL)
                let copyHash = try SkillHashing.directoryContentHash(at: mountPoint)
                return vaultHash == copyHash ? .synced : .drifted
            } catch {
                return .drifted
            }
        case .symbolicLink:
            return .conflict(reason: "目标路径存在遗留软链，非真实目录")
        case .regularFile, .other:
            return .conflict(reason: "目标路径已被非目录文件占用")
        }
    }

    func mount(
        skillFolderName: String,
        nativeName: String,
        to target: MountTarget,
        existingMountedSkillsOnTarget: [SkillItem]
    ) throws {
        let folderName = try SkillHashing.validateFolderName(skillFolderName)
        let vaultURL = vaultSkillURL(folderName)
        guard isRealDirectory(vaultURL) else {
            throw SkillServiceError.vaultSkillNotFound(folderName)
        }
        try checkDuplicateNativeName(
            folderName: folderName,
            nativeName: nativeName,
            target: target,
            existingMountedSkillsOnTarget: existingMountedSkillsOnTarget
        )

        let mountPoint = mountPointURL(folderName, target: target)
        if let kind = LStatEntry.at(mountPoint) {
            if case .directory = kind,
               let vaultHash = try? SkillHashing.directoryContentHash(at: vaultURL),
               let copyHash = try? SkillHashing.directoryContentHash(at: mountPoint),
               vaultHash == copyHash {
                return
            }
            throw SkillServiceError.targetOccupied(path: mountPoint.path)
        }

        try copyDirectoryVerified(from: vaultURL, to: mountPoint)
    }

    func pushVaultToTarget(
        skillFolderName: String,
        nativeName: String,
        to target: MountTarget,
        existingMountedSkillsOnTarget: [SkillItem]
    ) throws {
        let folderName = try SkillHashing.validateFolderName(skillFolderName)
        let vaultURL = vaultSkillURL(folderName)
        guard isRealDirectory(vaultURL) else {
            throw SkillServiceError.vaultSkillNotFound(folderName)
        }
        try checkDuplicateNativeName(
            folderName: folderName,
            nativeName: nativeName,
            target: target,
            existingMountedSkillsOnTarget: existingMountedSkillsOnTarget
        )

        let mountPoint = mountPointURL(folderName, target: target)
        if let kind = LStatEntry.at(mountPoint), case .directory = kind,
           let vaultHash = try? SkillHashing.directoryContentHash(at: vaultURL),
           let copyHash = try? SkillHashing.directoryContentHash(at: mountPoint),
           vaultHash == copyHash {
            return
        }

        var backupURL: URL?
        if LStatEntry.at(mountPoint) != nil {
            backupURL = try moveToTrash(itemAt: mountPoint)
        }
        do {
            try copyDirectoryVerified(from: vaultURL, to: mountPoint)
        } catch {
            if let backupURL {
                rollbackItem(backupURL: backupURL, to: mountPoint)
            }
            throw error
        }
    }

    func unmount(skillFolderName: String, from target: MountTarget, trashIfDrifted: Bool = false) throws {
        let folderName = try SkillHashing.validateFolderName(skillFolderName)
        let mountPoint = mountPointURL(folderName, target: target)
        guard let kind = LStatEntry.at(mountPoint) else {
            return
        }
        guard case .directory = kind else {
            throw SkillServiceError.unsafeUnmountTarget(path: mountPoint.path, reason: "目标挂载点不是真实目录")
        }
        let vaultURL = vaultSkillURL(folderName)
        guard isRealDirectory(vaultURL) else {
            throw SkillServiceError.vaultSkillNotFound(folderName)
        }
        let isSynced: Bool
        do {
            let vaultHash = try SkillHashing.directoryContentHash(at: vaultURL)
            let copyHash = try SkillHashing.directoryContentHash(at: mountPoint)
            isSynced = (vaultHash == copyHash)
        } catch {
            isSynced = false
        }

        if isSynced {
            try FileManager.default.removeItem(at: mountPoint)
            return
        }
        if trashIfDrifted {
            _ = try moveToTrash(itemAt: mountPoint)
            return
        }
        throw SkillServiceError.directoryDrifted(path: mountPoint.path)
    }

    func rollbackItem(backupURL: URL, to destination: URL) {
        guard LStatEntry.at(destination) == nil, LStatEntry.at(backupURL) != nil else {
            return
        }
        try? FileManager.default.moveItem(at: backupURL, to: destination)
    }

    private func checkDuplicateNativeName(
        folderName: String,
        nativeName: String,
        target: MountTarget,
        existingMountedSkillsOnTarget: [SkillItem]
    ) throws {
        if let clash = existingMountedSkillsOnTarget.first(where: {
            $0.folderName != folderName && $0.nativeName == nativeName
        }) {
            throw SkillServiceError.duplicateNativeNameOnTarget(
                nativeName: nativeName,
                existingFolderName: clash.folderName,
                targetName: target.name
            )
        }
    }

    private func hasSkillMarkdown(_ directory: URL) -> Bool {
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

    private func vaultSkillURL(_ folderName: String) -> URL {
        vaultRootURL.appendingPathComponent(folderName, isDirectory: true)
    }

    private func mountPointURL(_ folderName: String, target: MountTarget) -> URL {
        target.expandedURL.appendingPathComponent(folderName, isDirectory: true)
    }

    private func isRealDirectory(_ url: URL) -> Bool {
        if case .directory = LStatEntry.at(url) {
            return true
        }
        return false
    }

    private func removePartialCopy(at destination: URL) {
        guard LStatEntry.at(destination) != nil else { return }
        try? FileManager.default.removeItem(at: destination)
    }

    private func copyVerifyAndRemoveAcrossVolumes(from source: URL, to destination: URL) throws {
        guard let kind = LStatEntry.at(source) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: source.path])
        }
        switch kind {
        case .directory:
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                let sourceHash = try SkillHashing.directoryContentHash(at: source)
                let destinationHash = try SkillHashing.directoryContentHash(at: destination)
                guard sourceHash == destinationHash else {
                    removePartialCopy(at: destination)
                    throw SkillServiceError.copyVerificationFailed(source: source, destination: destination)
                }
            } catch {
                removePartialCopy(at: destination)
                throw error
            }
            try removeSourceAfterTrashVerification(source: source, destination: destination)
        case .regularFile:
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                let sourceHash = SkillHashing.sha256Hex(of: try Data(contentsOf: source))
                let destinationHash = SkillHashing.sha256Hex(of: try Data(contentsOf: destination))
                guard sourceHash == destinationHash else {
                    removePartialCopy(at: destination)
                    throw SkillServiceError.copyVerificationFailed(source: source, destination: destination)
                }
            } catch {
                removePartialCopy(at: destination)
                throw error
            }
            try removeSourceAfterTrashVerification(source: source, destination: destination)
        case .symbolicLink, .other:
            try FileManager.default.moveItem(at: source, to: destination)
        }
    }

    private func removeSourceAfterTrashVerification(source: URL, destination: URL) throws {
        do {
            try FileManager.default.removeItem(at: source)
        } catch {
            if LStatEntry.at(source) != nil {
                removePartialCopy(at: destination)
            }
            throw error
        }
    }

    private func isSameVolume(itemAt source: URL, directory: URL) -> Bool {
        guard let sourceDevice = lstatDeviceID(source),
              let dirDevice = followedDeviceID(directory) else {
            return false
        }
        return sourceDevice == dirDevice
    }

    private func lstatDeviceID(_ url: URL) -> dev_t? {
        var info = Darwin.stat()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return lstat(path, pointer)
            }
        }
        return result == 0 ? info.st_dev : nil
    }

    private func followedDeviceID(_ url: URL) -> dev_t? {
        var info = Darwin.stat()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return fstatat(AT_FDCWD, path, pointer, 0)
            }
        }
        return result == 0 ? info.st_dev : nil
    }

    private static func trashStamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
