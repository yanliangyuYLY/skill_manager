// Created by a

import Foundation

struct ScanResult: Sendable {
    let manifest: VaultManifest
    let discoveries: [DiscoveredSkill]
}

struct ScannerService: Sendable {
    let vaultRootURL: URL
    let directoryManager: DirectoryMountManager

    init(vaultRootURL: URL, directoryManager: DirectoryMountManager? = nil) {
        self.vaultRootURL = vaultRootURL
        self.directoryManager = directoryManager ?? DirectoryMountManager(vaultRootURL: vaultRootURL)
    }

    func scan(manifest: VaultManifest) throws -> ScanResult {
        var manifest = manifest
        manifest.scanTargets = try mergeProjectTargets(into: manifest.scanTargets, roots: manifest.scanRoots)
        try syncVaultSkills(into: &manifest)
        return try inspectTargets(manifest)
    }

    private func mergeProjectTargets(into existing: [MountTarget], roots: [ScanRoot]) throws -> [MountTarget] {
        var targets = existing
        for root in roots {
            let projectDirs = try projectDirectories(
                root: root.expandedURL,
                maxDepth: root.maxDepth,
                ignoredNames: Set(root.ignoredNames)
            )
            for projectDir in projectDirs {
                for pattern in root.skillDirPatterns {
                    guard let skillDir = skillDirectory(at: projectDir, pattern: pattern) else {
                        continue
                    }
                    if isInsideVault(skillDir) {
                        continue
                    }
                    let standardized = PathLexicon.standardized(skillDir.path)
                    let id = SkillHashing.stableTargetID(prefix: "project", expandedPath: standardized)
                    let alreadyKnown = targets.contains { target in
                        target.id == id
                            || PathLexicon.standardized(target.expandedURL.path) == standardized
                    }
                    if alreadyKnown {
                        continue
                    }
                    targets.append(
                        MountTarget(
                            id: id,
                            name: projectDir.lastPathComponent,
                            path: standardized,
                            type: .project
                        )
                    )
                }
            }
        }
        return targets
    }

    private func projectDirectories(root: URL, maxDepth: Int, ignoredNames: Set<String>) throws -> [URL] {
        guard maxDepth >= 0, LStatEntry.isExistingDirectoryFollowing(root) else {
            return []
        }
        var found: [URL] = []
        func walk(_ directory: URL, depth: Int) throws {
            if depth > maxDepth {
                return
            }
            found.append(directory)
            if depth == maxDepth {
                return
            }
            for child in try childURLs(directory) {
                let name = child.lastPathComponent
                if name.hasPrefix(".") || ignoredNames.contains(name) {
                    continue
                }
                guard case .directory = LStatEntry.at(child) else {
                    continue
                }
                try walk(child, depth: depth + 1)
            }
        }
        try walk(root, depth: 0)
        return found
    }

    private func skillDirectory(at projectDir: URL, pattern: String) -> URL? {
        let parts = pattern.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard !parts.isEmpty else {
            return nil
        }
        var url = projectDir
        for part in parts {
            url = url.appendingPathComponent(part, isDirectory: true)
        }
        guard case .directory = LStatEntry.at(url) else {
            return nil
        }
        return url
    }

    private func syncVaultSkills(into manifest: inout VaultManifest) throws {
        var seenFolders = Set<String>()
        if LStatEntry.isExistingDirectoryFollowing(vaultRootURL) {
            for child in try childURLs(vaultRootURL) {
                let name = child.lastPathComponent
                if name.hasPrefix(".") {
                    continue
                }
                guard case .directory = LStatEntry.at(child) else {
                    continue
                }
                guard hasSkillMarkdown(child) else {
                    continue
                }
                let parsed = try SkillMetadataParser.parseSkillDirectory(at: child)
                seenFolders.insert(name)
                if let key = existingSkillKey(folderName: name, in: manifest) {
                    guard var skill = manifest.skills[key] else {
                        continue
                    }
                    skill.folderName = name
                    applyParsed(parsed, to: &skill)
                    manifest.skills[key] = skill
                } else {
                    manifest.skills[name] = SkillItem(
                        id: name,
                        folderName: name,
                        nativeName: parsed.nativeName,
                        nativeDescription: parsed.nativeDescription,
                        estimatedTokens: parsed.estimatedTokens,
                        updatedAt: Date(),
                        currentSkillMarkdownHash: parsed.skillMarkdownHash,
                        rawSkillMarkdown: parsed.rawSkillMarkdown,
                        fileTree: parsed.fileTree
                    )
                }
            }
        }

        var removedSkillIDs = Set<String>()
        for key in Array(manifest.skills.keys) {
            guard let folderName = manifest.skills[key]?.folderName else {
                manifest.skills.removeValue(forKey: key)
                removedSkillIDs.insert(key)
                continue
            }
            if !seenFolders.contains(folderName) {
                manifest.skills.removeValue(forKey: key)
                removedSkillIDs.insert(key)
            }
        }
        if !removedSkillIDs.isEmpty {
            _ = VaultService.pruneMissingSkillsFromProfiles(removedSkillIDs: removedSkillIDs, in: &manifest)
        }
    }

    private func inspectTargets(_ manifest: VaultManifest) throws -> ScanResult {
        var manifest = manifest
        var keyByFolder: [String: String] = [:]
        for (key, skill) in manifest.skills {
            keyByFolder[skill.folderName] = key
        }
        for key in Array(manifest.skills.keys) {
            guard var skill = manifest.skills[key] else {
                continue
            }
            skill.mountedTargets = []
            var health: [String: MountHealth] = [:]
            for target in manifest.scanTargets {
                health[target.id] = .unmounted
            }
            skill.mountHealthByTargetID = health
            manifest.skills[key] = skill
        }

        var discoveries: [DiscoveredSkill] = []
        var seenDiscoveryPaths = Set<String>()

        for target in manifest.scanTargets {
            let root = target.expandedURL
            guard LStatEntry.isExistingDirectoryFollowing(root) else {
                continue
            }
            for child in try childURLs(root) {
                let name = child.lastPathComponent
                if name.hasPrefix(".") {
                    continue
                }
                guard let kind = LStatEntry.at(child) else {
                    continue
                }
                switch kind {
                case .directory:
                    if isInsideVault(child) {
                        continue
                    }
                    try classifyDirectory(
                        child,
                        name: name,
                        target: target,
                        keyByFolder: keyByFolder,
                        manifest: &manifest,
                        discoveries: &discoveries,
                        seenDiscoveryPaths: &seenDiscoveryPaths
                    )
                case .symbolicLink:
                    if keyByFolder[name] != nil {
                        recordMount(
                            folderName: name,
                            targetID: target.id,
                            health: .conflict(reason: "目标路径存在遗留软链，非真实目录"),
                            countsAsMounted: false,
                            manifest: &manifest,
                            keyByFolder: keyByFolder
                        )
                    }
                case .regularFile, .other:
                    if keyByFolder[name] != nil {
                        recordMount(
                            folderName: name,
                            targetID: target.id,
                            health: .conflict(reason: "目标路径已被非目录文件占用"),
                            countsAsMounted: false,
                            manifest: &manifest,
                            keyByFolder: keyByFolder
                        )
                    }
                }
            }
        }

        for key in Array(manifest.skills.keys) {
            guard var skill = manifest.skills[key] else {
                continue
            }
            skill.mountedTargets = Array(Set(skill.mountedTargets)).sorted()
            manifest.skills[key] = skill
        }

        discoveries.sort { lhs, rhs in
            if lhs.folderName != rhs.folderName {
                return lhs.folderName < rhs.folderName
            }
            return lhs.discoveredPath < rhs.discoveredPath
        }
        return ScanResult(manifest: manifest, discoveries: discoveries)
    }

    private func classifyDirectory(
        _ directory: URL,
        name: String,
        target: MountTarget,
        keyByFolder: [String: String],
        manifest: inout VaultManifest,
        discoveries: inout [DiscoveredSkill],
        seenDiscoveryPaths: inout Set<String>
    ) throws {
        guard hasSkillMarkdown(directory) else {
            if keyByFolder[name] != nil {
                recordMount(
                    folderName: name,
                    targetID: target.id,
                    health: .conflict(reason: "目标路径已存在同名目录（缺少 SKILL.md）"),
                    countsAsMounted: false,
                    manifest: &manifest,
                    keyByFolder: keyByFolder
                )
            }
            return
        }

        if let existingKey = keyByFolder[name], let existing = manifest.skills[existingKey] {
            let vaultURL = vaultRootURL.appendingPathComponent(name, isDirectory: true)
            if case .directory = LStatEntry.at(vaultURL) {
                let vaultHash = try SkillHashing.directoryContentHash(at: vaultURL)
                let copyHash = try SkillHashing.directoryContentHash(at: directory)
                if vaultHash == copyHash {
                    recordMount(
                        folderName: name,
                        targetID: target.id,
                        health: .synced,
                        countsAsMounted: true,
                        manifest: &manifest,
                        keyByFolder: keyByFolder
                    )
                    return
                }
                recordMount(
                    folderName: name,
                    targetID: target.id,
                    health: .drifted,
                    countsAsMounted: true,
                    manifest: &manifest,
                    keyByFolder: keyByFolder
                )
                let path = PathLexicon.standardized(directory.path)
                if seenDiscoveryPaths.insert(path).inserted {
                    let parsed = try SkillMetadataParser.parseSkillDirectory(at: directory)
                    discoveries.append(
                        DiscoveredSkill(
                            id: UUID(),
                            folderName: name,
                            discoveredPath: path,
                            sourceTargetID: target.id,
                            nativeName: parsed.nativeName,
                            nativeDescription: parsed.nativeDescription,
                            directoryContentHash: copyHash,
                            estimatedTokens: parsed.estimatedTokens,
                            conflict: .contentDiffers(existingSkillID: existing.id),
                            resolution: .skip,
                            isSelected: false
                        )
                    )
                }
                return
            }
        }

        let path = PathLexicon.standardized(directory.path)
        if !seenDiscoveryPaths.insert(path).inserted {
            return
        }
        let discovery = try makeDiscovery(at: directory, folderName: name, path: path, target: target, manifest: manifest)
        discoveries.append(discovery)
    }

    private func makeDiscovery(
        at directory: URL,
        folderName: String,
        path: String,
        target: MountTarget,
        manifest: VaultManifest
    ) throws -> DiscoveredSkill {
        let parsed = try SkillMetadataParser.parseSkillDirectory(at: directory)
        let hash = try SkillHashing.directoryContentHash(at: directory)
        let conflict: ConflictKind
        let resolution: ConflictResolution
        let isSelected: Bool
        if let existing = manifest.skills.values.first(where: { $0.folderName == folderName }) {
            let vaultURL = vaultRootURL.appendingPathComponent(folderName, isDirectory: true)
            let vaultHash = try SkillHashing.directoryContentHash(at: vaultURL)
            if vaultHash == hash {
                conflict = .identicalDuplicate(existingSkillID: existing.id)
                resolution = .mergeDeduplicate
                isSelected = true
            } else {
                conflict = .contentDiffers(existingSkillID: existing.id)
                resolution = .skip
                isSelected = false
            }
        } else {
            conflict = .none
            resolution = .adopt
            isSelected = true
        }
        return DiscoveredSkill(
            id: UUID(),
            folderName: folderName,
            discoveredPath: path,
            sourceTargetID: target.id,
            nativeName: parsed.nativeName,
            nativeDescription: parsed.nativeDescription,
            directoryContentHash: hash,
            estimatedTokens: parsed.estimatedTokens,
            conflict: conflict,
            resolution: resolution,
            isSelected: isSelected
        )
    }

    private func recordMount(
        folderName: String,
        targetID: String,
        health: MountHealth,
        countsAsMounted: Bool,
        manifest: inout VaultManifest,
        keyByFolder: [String: String]
    ) {
        guard let key = keyByFolder[folderName], var skill = manifest.skills[key] else {
            return
        }
        if countsAsMounted, !skill.mountedTargets.contains(targetID) {
            skill.mountedTargets.append(targetID)
        }
        skill.mountHealthByTargetID[targetID] = health
        manifest.skills[key] = skill
    }

    private func existingSkillKey(folderName: String, in manifest: VaultManifest) -> String? {
        if let key = manifest.skills.first(where: { $0.value.folderName == folderName })?.key {
            return key
        }
        if manifest.skills[folderName] != nil {
            return folderName
        }
        return nil
    }

    private func applyParsed(_ parsed: ParsedSkillMetadata, to skill: inout SkillItem) {
        skill.nativeName = parsed.nativeName
        skill.nativeDescription = parsed.nativeDescription
        skill.estimatedTokens = parsed.estimatedTokens
        skill.currentSkillMarkdownHash = parsed.skillMarkdownHash
        skill.rawSkillMarkdown = parsed.rawSkillMarkdown
        skill.fileTree = parsed.fileTree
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

    private func childURLs(_ directory: URL) throws -> [URL] {
        let children = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        )
        return children.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func isInsideVault(_ url: URL) -> Bool {
        let root = PathLexicon.standardized(vaultRootURL.resolvingSymlinksInPath().path)
        let path = PathLexicon.standardized(url.resolvingSymlinksInPath().path)
        return path == root || path.hasPrefix(root + "/")
    }
}

private enum PathLexicon {
    static func standardized(_ path: String) -> String {
        let isAbsolute = path.hasPrefix("/")
        var parts: [String] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." {
                continue
            }
            if part == ".." {
                if !parts.isEmpty, parts[parts.count - 1] != ".." {
                    parts.removeLast()
                } else if !isAbsolute {
                    parts.append("..")
                }
                continue
            }
            parts.append(String(part))
        }
        let joined = parts.joined(separator: "/")
        return isAbsolute ? "/" + joined : joined
    }
}
