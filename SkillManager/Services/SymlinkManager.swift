// Created by a

import Darwin
import Foundation

enum SkillServiceError: Error, Equatable, LocalizedError, Sendable {
    case invalidFolderName(String)
    case missingSkillMarkdown(URL)
    case vaultSkillNotFound(String)
    case targetNotFound(String)
    case targetOccupiedByNonSymlink(path: String)
    case duplicateNativeNameOnTarget(nativeName: String, existingFolderName: String, targetName: String)
    case crossVolumeHashMismatch(source: URL, destination: URL)
    case unsafeUnmountTarget(path: String, reason: String)
    case copyModeDrift(path: String)

    var errorDescription: String? {
        switch self {
        case .invalidFolderName(let name):
            return "非法的文件夹名称：\(name)"
        case .missingSkillMarkdown(let url):
            return "缺少 SKILL.md：\(url.path)"
        case .vaultSkillNotFound(let name):
            return "中心库中不存在 Skill：\(name)"
        case .targetNotFound(let name):
            return "找不到挂载目标：\(name)"
        case .targetOccupiedByNonSymlink(let path):
            return "目标位置已被非软链实体或外部软链占用：\(path)"
        case .duplicateNativeNameOnTarget(let nativeName, let existingFolderName, let targetName):
            return "目标 \(targetName) 上已挂载同名 Skill \(nativeName)（\(existingFolderName)）"
        case .crossVolumeHashMismatch(let source, let destination):
            return "跨卷复制后目录哈希不一致：\(source.path) → \(destination.path)"
        case .unsafeUnmountTarget(let path, let reason):
            return "拒绝卸载 \(path)：\(reason)"
        case .copyModeDrift(let path):
            return "副本与中心库不一致，拒绝删除：\(path)"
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
            url.withUnsafeFileSystemRepresentation { fileSystemPath in
                guard let fileSystemPath else { return Int32(-1) }
                return lstat(fileSystemPath, pointer)
            }
        }
        return result == 0 ? info : nil
    }
}

struct SymlinkManager: Sendable {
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

    func isSymbolicLink(at url: URL) -> Bool {
        LStatEntry.isSymbolicLink(url)
    }

    
    func itemExistsIncludingDanglingSymlink(at url: URL) -> Bool {
        LStatEntry.at(url) != nil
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
        case .symbolicLink:
            if !LStatEntry.targetExistsFollowingLink(mountPoint) {
                return .dangling
            }
            if symlinkReferencesVaultSkill(linkURL: mountPoint, folderName: folderName) {
                return .healthy
            }
            return .conflict(reason: "软链未指向中心库中的该 Skill")
        case .directory, .regularFile, .other:
            return healthOfNonSymlink(at: mountPoint, folderName: folderName, mode: target.mountMode)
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
        if let clash = existingMountedSkillsOnTarget.first(where: {
            $0.folderName != folderName && $0.nativeName == nativeName
        }) {
            throw SkillServiceError.duplicateNativeNameOnTarget(
                nativeName: nativeName,
                existingFolderName: clash.folderName,
                targetName: target.name
            )
        }

        let mountPoint = mountPointURL(folderName, target: target)
        if let kind = LStatEntry.at(mountPoint) {
            switch kind {
            case .symbolicLink:
                if LStatEntry.targetExistsFollowingLink(mountPoint) {
                    if symlinkReferencesVaultSkill(linkURL: mountPoint, folderName: folderName) {
                        return
                    }
                    throw SkillServiceError.targetOccupiedByNonSymlink(path: mountPoint.path)
                }
                try removeSymbolicLinkOnly(at: mountPoint)
            case .directory, .regularFile, .other:
                throw SkillServiceError.targetOccupiedByNonSymlink(path: mountPoint.path)
            }
        }

        try FileManager.default.createDirectory(
            at: mountPoint.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        switch target.mountMode {
        case .symlink:
            try FileManager.default.createSymbolicLink(at: mountPoint, withDestinationURL: vaultURL)
        case .copy:
            try FileManager.default.copyItem(at: vaultURL, to: mountPoint)
        }
    }

    func unmount(skillFolderName: String, from target: MountTarget) throws {
        let folderName = try SkillHashing.validateFolderName(skillFolderName)
        let mountPoint = mountPointURL(folderName, target: target)
        switch target.mountMode {
        case .symlink:
            guard LStatEntry.at(mountPoint) != nil else {
                try removeRenameCoexistAliases(folderName: folderName, in: target)
                return
            }
            guard isSymbolicLink(at: mountPoint) else {
                throw SkillServiceError.unsafeUnmountTarget(path: mountPoint.path, reason: "挂载点不是软链")
            }
            guard symlinkReferencesVaultSkill(linkURL: mountPoint, folderName: folderName) else {
                throw SkillServiceError.unsafeUnmountTarget(path: mountPoint.path, reason: "软链未指向中心库中的该 Skill")
            }
            try removeSymbolicLinkOnly(at: mountPoint)
        case .copy:
            guard LStatEntry.at(mountPoint) != nil else {
                return
            }
            if isSymbolicLink(at: mountPoint) {
                throw SkillServiceError.unsafeUnmountTarget(path: mountPoint.path, reason: "Copy Mode 挂载点不应是软链")
            }
            let vaultURL = vaultSkillURL(folderName)
            guard isRealDirectory(vaultURL) else {
                throw SkillServiceError.vaultSkillNotFound(folderName)
            }
            let vaultHash: String
            let copyHash: String
            do {
                vaultHash = try SkillHashing.directoryContentHash(at: vaultURL)
                copyHash = try SkillHashing.directoryContentHash(at: mountPoint)
            } catch {
                throw SkillServiceError.copyModeDrift(path: mountPoint.path)
            }
            guard vaultHash == copyHash else {
                throw SkillServiceError.copyModeDrift(path: mountPoint.path)
            }
            try FileManager.default.removeItem(at: mountPoint)
        }
    }
    
    func healDanglingSymlinks(in targets: [MountTarget]) throws -> [URL] {
        var removed: [URL] = []
        for target in targets {
            let root = target.expandedURL
            guard LStatEntry.isExistingDirectoryFollowing(root) else {
                continue
            }
            let children = try FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: []
            )
            for child in children.sorted(by: { $0.path < $1.path }) {
                guard isSymbolicLink(at: child) else {
                    continue
                }
                guard !LStatEntry.targetExistsFollowingLink(child) else {
                    continue
                }
                try removeSymbolicLinkOnly(at: child)
                removed.append(child)
            }
        }
        return removed
    }

    private func removeRenameCoexistAliases(folderName: String, in target: MountTarget) throws {
        let root = target.expandedURL
        guard LStatEntry.isExistingDirectoryFollowing(root) else {
            return
        }
        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: []
            )
        } catch {
            return
        }
        for child in children {
            guard isSymbolicLink(at: child) else {
                continue
            }
            guard symlinkReferencesVaultSkill(linkURL: child, folderName: folderName) else {
                continue
            }
            try removeSymbolicLinkOnly(at: child)
        }
    }

    private func healthOfNonSymlink(at mountPoint: URL, folderName: String, mode: MountMode) -> MountHealth {
        guard mode == .copy else {
            return .conflict(reason: "目标路径已存在同名非软链实体")
        }
        let vaultURL = vaultSkillURL(folderName)
        guard isRealDirectory(vaultURL), isRealDirectory(mountPoint) else {
            return .conflict(reason: "副本与中心库目录哈希不一致")
        }
        do {
            let vaultHash = try SkillHashing.directoryContentHash(at: vaultURL)
            let copyHash = try SkillHashing.directoryContentHash(at: mountPoint)
            if vaultHash == copyHash {
                return .copySynced
            }
            return .conflict(reason: "副本与中心库目录哈希不一致")
        } catch {
            return .conflict(reason: "副本与中心库目录哈希不一致")
        }
    }

    private func symlinkReferencesVaultSkill(linkURL: URL, folderName: String) -> Bool {
        guard let destination = immediateDestinationURL(of: linkURL) else {
            return false
        }
        let expected = vaultSkillURL(folderName)
        if standardizedPath(destination) == standardizedPath(expected) {
            return true
        }
        
        guard LStatEntry.targetExistsFollowingLink(linkURL) else {
            return false
        }
        return canonicalPath(destination) == canonicalPath(expected)
    }

    private func immediateDestinationURL(of linkURL: URL) -> URL? {
        guard let raw = LStatEntry.symlinkDestination(linkURL) else {
            return nil
        }
        if raw.hasPrefix("/") {
            return URL(fileURLWithPath: (raw as NSString).standardizingPath, isDirectory: false)
        }
        let basePath = linkURL.deletingLastPathComponent().path
        let combined = (basePath as NSString).appendingPathComponent(raw)
        return URL(fileURLWithPath: (combined as NSString).standardizingPath, isDirectory: false)
    }

    
    private func removeSymbolicLinkOnly(at url: URL) throws {
        guard isSymbolicLink(at: url) else {
            throw SkillServiceError.unsafeUnmountTarget(path: url.path, reason: "拒绝删除非软链实体")
        }
        try FileManager.default.removeItem(at: url)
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

    private func standardizedPath(_ url: URL) -> String {
        (url.path as NSString).standardizingPath
    }

    private func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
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
                    removePartialTrashCopy(at: destination)
                    throw SkillServiceError.crossVolumeHashMismatch(source: source, destination: destination)
                }
            } catch {
                removePartialTrashCopy(at: destination)
                throw error
            }
            try removeSourceAfterTrashVerification(source: source, destination: destination)
        case .regularFile:
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                let sourceHash = SkillHashing.sha256Hex(of: try Data(contentsOf: source))
                let destinationHash = SkillHashing.sha256Hex(of: try Data(contentsOf: destination))
                guard sourceHash == destinationHash else {
                    removePartialTrashCopy(at: destination)
                    throw SkillServiceError.crossVolumeHashMismatch(source: source, destination: destination)
                }
            } catch {
                removePartialTrashCopy(at: destination)
                throw error
            }
            try removeSourceAfterTrashVerification(source: source, destination: destination)
        case .symbolicLink(let linkTarget):
            try FileManager.default.createSymbolicLink(atPath: destination.path, withDestinationPath: linkTarget)
            do {
                try removeSymbolicLinkOnly(at: source)
            } catch {
                removePartialTrashCopy(at: destination)
                throw error
            }
        case .other:
            try FileManager.default.moveItem(at: source, to: destination)
        }
    }

    private func removeSourceAfterTrashVerification(source: URL, destination: URL) throws {
        do {
            try FileManager.default.removeItem(at: source)
        } catch {
            if LStatEntry.at(source) != nil {
                removePartialTrashCopy(at: destination)
            }
            throw error
        }
    }

    private func removePartialTrashCopy(at destination: URL) {
        guard LStatEntry.at(destination) != nil else { return }
        try? FileManager.default.removeItem(at: destination)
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
