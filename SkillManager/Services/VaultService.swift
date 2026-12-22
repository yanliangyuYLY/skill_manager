// Created by a

import Darwin
import Foundation

enum ProfileServiceError: Error, Equatable, LocalizedError, Sendable {
    case profileNotFound(String)
    case targetNotFound(String)
    case invalidProfileName

    var errorDescription: String? {
        switch self {
        case .profileNotFound(let id):
            return "找不到场景预设：\(id)"
        case .targetNotFound(let id):
            return "找不到挂载目标：\(id)"
        case .invalidProfileName:
            return "预设名称不能为空"
        }
    }
}

enum ProfileApplyMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case exact
    
    case additive

    var id: String { rawValue }
}

struct ProfileApplyPlan: Equatable, Sendable {
    let profileID: String
    let profileName: String
    let targetID: String
    let targetName: String
    let mode: ProfileApplyMode
    let toMountSkillIDs: [String]
    let toUnmountSkillIDs: [String]
    let unchangedSkillIDs: [String]
    let missingSkillIDs: [String]
    let duplicateNativeNameConflicts: [String]
    let currentTokens: Int
    let projectedTokens: Int

    var hasChanges: Bool { !toMountSkillIDs.isEmpty || !toUnmountSkillIDs.isEmpty }
    var tokenDelta: Int { projectedTokens - currentTokens }
}

struct ProfileApplyFailure: Identifiable, Equatable, Sendable {
    var id: String { "\(action)-\(skillID)" }
    let skillID: String
    let action: String
    let reason: String
}

struct ProfileApplyOutcome: Equatable, Sendable {
    let plan: ProfileApplyPlan
    let mountedSkillIDs: [String]
    let unmountedSkillIDs: [String]
    let failures: [ProfileApplyFailure]

    var isFullySucceeded: Bool { failures.isEmpty }
}

enum LocalProjectDirectoryError: Error, Equatable, LocalizedError, Sendable {
    case insideVault
    case invalidRelativePath
    case pathEscapesProject
    case targetIsNotDirectory(String)

    var errorDescription: String? {
        switch self {
        case .insideVault:
            return "不能将中心库目录或其子目录添加为本地项目"
        case .invalidRelativePath:
            return "相对路径不能为空，且不能以 / 或 ~ 开头，也不能包含 . 或 .."
        case .pathEscapesProject:
            return "目标目录不能超出所选项目根目录范围"
        case .targetIsNotDirectory(let path):
            return "目标路径已存在同名非目录文件：\(path)"
        }
    }
}

struct LocalProjectSkillDirectoryPreset: Identifiable, Hashable, Sendable {
    let relativePath: String
    let label: String

    var id: String { relativePath }

    static let all: [LocalProjectSkillDirectoryPreset] = [
        LocalProjectSkillDirectoryPreset(relativePath: ".agents/skills", label: "Agents"),
        LocalProjectSkillDirectoryPreset(relativePath: ".claude/skills", label: "Claude Code"),
        LocalProjectSkillDirectoryPreset(relativePath: ".agent/skills", label: "Antigravity"),
        LocalProjectSkillDirectoryPreset(relativePath: ".cursor/skills", label: "Cursor"),
        LocalProjectSkillDirectoryPreset(relativePath: ".codex/skills", label: "Codex"),
        LocalProjectSkillDirectoryPreset(relativePath: ".gemini/skills", label: "Gemini CLI"),
    ]
}

struct DetectedLocalProjectTarget: Equatable, Sendable {
    let projectName: String
    let toolLabel: String?
    let relativePath: String?
    let directoryURL: URL
}

struct VaultService: Sendable {
    let vaultRootURL: URL
    let symlinkManager: SymlinkManager
    let scannerService: ScannerService

    var manifestURL: URL {
        vaultRootURL.appendingPathComponent("vault-manifest.json", isDirectory: false)
    }

    init(vaultRootURL: URL) {
        self.vaultRootURL = vaultRootURL
        let links = SymlinkManager(vaultRootURL: vaultRootURL)
        self.symlinkManager = links
        self.scannerService = ScannerService(vaultRootURL: vaultRootURL, symlinkManager: links)
    }

    func ensureVaultDirectory() throws {
        try FileManager.default.createDirectory(at: vaultRootURL, withIntermediateDirectories: true)
    }

    func loadManifest() throws -> VaultManifest {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            return VaultManifest.defaultEmpty()
        }
        let data = try Data(contentsOf: manifestURL)
        return try VaultManifestCodec.decode(from: data)
    }

    func saveManifest(_ manifest: VaultManifest) throws {
        try ensureVaultDirectory()
        let data = try VaultManifestCodec.encode(manifest)
        try data.write(to: manifestURL, options: .atomic)
    }

    func scanAll(currentManifest: VaultManifest) throws -> ScanResult {
        let result = try scannerService.scan(manifest: currentManifest)
        try saveManifest(result.manifest)
        return result
    }

    func adopt(
        _ discovery: DiscoveredSkill,
        in manifest: inout VaultManifest,
        forceCrossVolumeCopy: Bool = false
    ) throws {
        if discovery.isExternalSymlink {
            try adoptExternalSymlink(discovery, in: &manifest)
            return
        }
        switch discovery.resolution {
        case .skip:
            return
        case .adopt:
            let folderName = try SkillHashing.validateFolderName(discovery.folderName)
            try ingestNewSkill(
                discovery,
                folderName: folderName,
                manifest: &manifest,
                forceCrossVolumeCopy: forceCrossVolumeCopy
            )
        case .renameCoexist(let newName):
            let folderName = try SkillHashing.validateFolderName(newName)
            try ingestNewSkill(
                discovery,
                folderName: folderName,
                manifest: &manifest,
                forceCrossVolumeCopy: forceCrossVolumeCopy
            )
        case .mergeDeduplicate:
            try mergeDeduplicate(discovery, manifest: &manifest)
        case .overwriteVault:
            try overwriteVault(
                discovery,
                manifest: &manifest,
                forceCrossVolumeCopy: forceCrossVolumeCopy
            )
        }
    }

    func mount(skillID: String, to targetID: String, in manifest: inout VaultManifest) throws {
        guard var skill = manifest.skills[skillID] else {
            throw SkillServiceError.vaultSkillNotFound(skillID)
        }
        guard let target = manifest.scanTargets.first(where: { $0.id == targetID }) else {
            throw SkillServiceError.targetNotFound(targetID)
        }
        let existing = manifest.skills.values.filter { $0.mountedTargets.contains(targetID) }
        try symlinkManager.mount(
            skillFolderName: skill.folderName,
            nativeName: skill.nativeName,
            to: target,
            existingMountedSkillsOnTarget: existing
        )
        if !skill.mountedTargets.contains(targetID) {
            skill.mountedTargets.append(targetID)
            skill.mountedTargets.sort()
        }
        skill.mountHealthByTargetID[targetID] = target.mountMode == .copy ? .copySynced : .healthy
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        try saveManifest(manifest)
    }

    func unmount(skillID: String, from targetID: String, in manifest: inout VaultManifest) throws {
        guard var skill = manifest.skills[skillID] else {
            throw SkillServiceError.vaultSkillNotFound(skillID)
        }
        guard let target = manifest.scanTargets.first(where: { $0.id == targetID }) else {
            throw SkillServiceError.targetNotFound(targetID)
        }
        try symlinkManager.unmount(skillFolderName: skill.folderName, from: target)
        skill.mountedTargets.removeAll { $0 == targetID }
        skill.mountHealthByTargetID[targetID] = .unmounted
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        try saveManifest(manifest)
    }

    func healDanglingSymlinks(in manifest: VaultManifest) throws -> [URL] {
        try symlinkManager.healDanglingSymlinks(in: manifest.scanTargets)
    }

    static func buildProfileApplyPlan(
        profileID: String,
        mode: ProfileApplyMode = .exact,
        targetID: String? = nil,
        in manifest: VaultManifest
    ) throws -> ProfileApplyPlan {
        guard let profile = manifest.profiles.first(where: { $0.id == profileID }) else {
            throw ProfileServiceError.profileNotFound(profileID)
        }
        let resolvedTargetID = targetID ?? profile.targetID
        guard let target = manifest.scanTargets.first(where: { $0.id == resolvedTargetID }) else {
            throw ProfileServiceError.targetNotFound(resolvedTargetID)
        }

        let requested = Array(Set(profile.skillIDs)).sorted()
        let mountedSkills = manifest.skills.values
            .filter { $0.mountedTargets.contains(target.id) }
            .sorted { $0.id < $1.id }
        let mountedIDs = Set(mountedSkills.map(\.id))
        let requestedSet = Set(requested)

        var toMountSkillIDs: [String] = []
        var unchangedSkillIDs: [String] = []
        var missingSkillIDs: [String] = []
        for skillID in requested {
            guard manifest.skills[skillID] != nil else {
                missingSkillIDs.append(skillID)
                continue
            }
            if mountedIDs.contains(skillID) {
                unchangedSkillIDs.append(skillID)
            } else {
                toMountSkillIDs.append(skillID)
            }
        }

        let toUnmountSkillIDs: [String]
        if mode == .additive {
            toUnmountSkillIDs = []
        } else {
            toUnmountSkillIDs = mountedSkills.map(\.id).filter { !requestedSet.contains($0) }.sorted()
        }

        let projectedSkills: [SkillItem]
        if mode == .additive {
            let projectedIDs = mountedIDs.union(toMountSkillIDs)
            projectedSkills = projectedIDs.compactMap { manifest.skills[$0] }
        } else {
            projectedSkills = (toMountSkillIDs + unchangedSkillIDs).compactMap { manifest.skills[$0] }
        }

        return ProfileApplyPlan(
            profileID: profile.id,
            profileName: profile.name,
            targetID: target.id,
            targetName: target.name,
            mode: mode,
            toMountSkillIDs: toMountSkillIDs,
            toUnmountSkillIDs: toUnmountSkillIDs,
            unchangedSkillIDs: unchangedSkillIDs,
            missingSkillIDs: missingSkillIDs,
            duplicateNativeNameConflicts: duplicateNativeNames(in: projectedSkills),
            currentTokens: mountedSkills.reduce(0) { $0 + $1.estimatedTokens },
            projectedTokens: projectedSkills.reduce(0) { $0 + $1.estimatedTokens }
        )
    }

    func planProfileApply(
        profileID: String,
        mode: ProfileApplyMode = .exact,
        targetID: String? = nil,
        in manifest: VaultManifest
    ) throws -> ProfileApplyPlan {
        try Self.buildProfileApplyPlan(profileID: profileID, mode: mode, targetID: targetID, in: manifest)
    }

    func applyProfile(
        profileID: String,
        mode: ProfileApplyMode = .exact,
        targetID: String? = nil,
        in manifest: inout VaultManifest
    ) throws -> ProfileApplyOutcome {
        let plan = try planProfileApply(profileID: profileID, mode: mode, targetID: targetID, in: manifest)
        guard plan.hasChanges else {
            return ProfileApplyOutcome(
                plan: plan,
                mountedSkillIDs: [],
                unmountedSkillIDs: [],
                failures: []
            )
        }

        var unmountedSkillIDs: [String] = []
        var mountedSkillIDs: [String] = []
        var failures: [ProfileApplyFailure] = []

        for skillID in plan.toUnmountSkillIDs {
            do {
                try unmount(skillID: skillID, from: plan.targetID, in: &manifest)
                unmountedSkillIDs.append(skillID)
            } catch {
                failures.append(
                    ProfileApplyFailure(
                        skillID: skillID,
                        action: "unmount",
                        reason: error.localizedDescription
                    )
                )
            }
        }
        for skillID in plan.toMountSkillIDs {
            do {
                try mount(skillID: skillID, to: plan.targetID, in: &manifest)
                mountedSkillIDs.append(skillID)
            } catch {
                failures.append(
                    ProfileApplyFailure(
                        skillID: skillID,
                        action: "mount",
                        reason: error.localizedDescription
                    )
                )
            }
        }

        return ProfileApplyOutcome(
            plan: plan,
            mountedSkillIDs: mountedSkillIDs,
            unmountedSkillIDs: unmountedSkillIDs,
            failures: failures
        )
    }

    private static func duplicateNativeNames(in skills: [SkillItem]) -> [String] {
        var foldersByName: [String: Set<String>] = [:]
        for skill in skills {
            foldersByName[skill.nativeName, default: []].insert(skill.folderName)
        }
        return foldersByName.compactMap { name, folders in
            folders.count > 1 ? name : nil
        }.sorted()
    }


    private func adoptExternalSymlink(
        _ discovery: DiscoveredSkill,
        in manifest: inout VaultManifest
    ) throws {
        switch discovery.resolution {
        case .skip:
            return
        case .adopt:
            let folderName = try SkillHashing.validateFolderName(discovery.folderName)
            try ingestExternalSymlink(discovery, folderName: folderName, manifest: &manifest)
        case .renameCoexist(let newName):
            let folderName = try SkillHashing.validateFolderName(newName)
            try ingestExternalSymlink(discovery, folderName: folderName, manifest: &manifest)
        case .mergeDeduplicate:
            let existing = try existingSkill(for: discovery, in: manifest)
            let destination = vaultDirectory(existing.folderName)
            guard case .directory = LStatEntry.at(destination) else {
                throw SkillServiceError.vaultSkillNotFound(existing.folderName)
            }
            let linkURL = try validatedExternalSymlinkURL(of: discovery)
            try replaceSymbolicLinkOnly(at: linkURL, pointingTo: destination)
            guard var skill = manifest.skills[existing.id] else {
                throw SkillServiceError.vaultSkillNotFound(existing.id)
            }
            let parsed = try SkillMetadataParser.parseSkillDirectory(at: destination)
            applyParsed(parsed, to: &skill)
            attachMount(targetID: discovery.sourceTargetID, to: &skill)
            skill.updatedAt = Date()
            manifest.skills[existing.id] = skill
            try saveManifest(manifest)
        case .overwriteVault:
            let existing = try existingSkill(for: discovery, in: manifest)
            let destination = vaultDirectory(existing.folderName)
            guard case .directory = LStatEntry.at(destination) else {
                throw SkillServiceError.vaultSkillNotFound(existing.folderName)
            }
            let linkURL = try validatedExternalSymlinkURL(of: discovery)
            let externalTarget = try validatedExternalTargetDirectory(of: discovery)
            let backupURL = try symlinkManager.moveToTrash(itemAt: destination)
            do {
                try copyAndVerifyIntoVault(from: externalTarget, to: destination)
                try replaceSymbolicLinkOnly(at: linkURL, pointingTo: destination)
            } catch {
                rollbackVaultDirectory(backupURL: backupURL, to: destination)
                throw error
            }
            guard var skill = manifest.skills[existing.id] else {
                throw SkillServiceError.vaultSkillNotFound(existing.id)
            }
            let parsed = try SkillMetadataParser.parseSkillDirectory(at: destination)
            applyParsed(parsed, to: &skill)
            attachMount(targetID: discovery.sourceTargetID, to: &skill)
            skill.updatedAt = Date()
            manifest.skills[existing.id] = skill
            try saveManifest(manifest)
        }
    }

    private func ingestExternalSymlink(
        _ discovery: DiscoveredSkill,
        folderName: String,
        manifest: inout VaultManifest
    ) throws {
        let linkURL = try validatedExternalSymlinkURL(of: discovery)
        let externalTarget = try validatedExternalTargetDirectory(of: discovery)
        let destination = vaultDirectory(folderName)

        if LStatEntry.at(destination) != nil {
            guard case .directory = LStatEntry.at(destination) else {
                throw SkillServiceError.targetOccupiedByNonSymlink(path: destination.path)
            }
            let sourceHash = try SkillHashing.directoryContentHash(at: externalTarget)
            let existingHash = try SkillHashing.directoryContentHash(at: destination)
            guard sourceHash == existingHash else {
                throw SkillServiceError.targetOccupiedByNonSymlink(path: destination.path)
            }
        } else {
            try copyAndVerifyIntoVault(from: externalTarget, to: destination)
        }

        try replaceSymbolicLinkOnly(at: linkURL, pointingTo: destination)
        let parsed = try SkillMetadataParser.parseSkillDirectory(at: destination)
        if var existing = manifest.skills[folderName] {
            applyParsed(parsed, to: &existing)
            attachMount(targetID: discovery.sourceTargetID, to: &existing)
            existing.updatedAt = Date()
            manifest.skills[folderName] = existing
        } else {
            var skill = SkillItem(
                id: folderName,
                folderName: folderName,
                nativeName: parsed.nativeName,
                nativeDescription: parsed.nativeDescription,
                estimatedTokens: parsed.estimatedTokens,
                updatedAt: Date(),
                currentSkillMarkdownHash: parsed.skillMarkdownHash,
                rawSkillMarkdown: parsed.rawSkillMarkdown,
                fileTree: parsed.fileTree
            )
            attachMount(targetID: discovery.sourceTargetID, to: &skill)
            manifest.skills[folderName] = skill
        }
        try saveManifest(manifest)
    }

    private func validatedExternalSymlinkURL(of discovery: DiscoveredSkill) throws -> URL {
        let linkURL = URL(fileURLWithPath: discovery.discoveredPath, isDirectory: false)
        guard LStatEntry.isSymbolicLink(linkURL) else {
            throw SkillServiceError.targetOccupiedByNonSymlink(path: linkURL.path)
        }
        return linkURL
    }

    private func validatedExternalTargetDirectory(of discovery: DiscoveredSkill) throws -> URL {
        guard let targetPath = discovery.externalSymlinkTargetPath else {
            throw SkillServiceError.targetOccupiedByNonSymlink(path: discovery.discoveredPath)
        }
        let targetURL = URL(fileURLWithPath: targetPath, isDirectory: true)
        guard LStatEntry.isExistingDirectoryFollowing(targetURL), !isInsideVault(targetURL) else {
            throw SkillServiceError.targetOccupiedByNonSymlink(path: targetURL.path)
        }
        return targetURL
    }

    private func copyAndVerifyIntoVault(from source: URL, to destination: URL) throws {
        try ensureVaultDirectory()
        guard LStatEntry.at(destination) == nil else {
            throw SkillServiceError.targetOccupiedByNonSymlink(path: destination.path)
        }
        do {
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            removePartialCopy(at: destination)
            throw error
        }
        let sourceHash: String
        let destinationHash: String
        do {
            sourceHash = try SkillHashing.directoryContentHash(at: source)
            destinationHash = try SkillHashing.directoryContentHash(at: destination)
        } catch {
            removePartialCopy(at: destination)
            throw error
        }
        guard sourceHash == destinationHash else {
            removePartialCopy(at: destination)
            throw SkillServiceError.crossVolumeHashMismatch(source: source, destination: destination)
        }
    }


    private func replaceSymbolicLinkOnly(at linkURL: URL, pointingTo vaultDirectory: URL) throws {
        guard LStatEntry.isSymbolicLink(linkURL) else {
            throw SkillServiceError.unsafeUnmountTarget(path: linkURL.path, reason: "目标不是软链，拒绝替换")
        }
        try FileManager.default.removeItem(at: linkURL)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: vaultDirectory)
    }

    private func attachMount(targetID: String?, to skill: inout SkillItem) {
        guard let targetID else { return }
        if !skill.mountedTargets.contains(targetID) {
            skill.mountedTargets.append(targetID)
            skill.mountedTargets.sort()
        }
        skill.mountHealthByTargetID[targetID] = .healthy
    }


    private func ingestNewSkill(
        _ discovery: DiscoveredSkill,
        folderName: String,
        manifest: inout VaultManifest,
        forceCrossVolumeCopy: Bool
    ) throws {
        let source = try sourceDirectory(of: discovery)
        let destination = vaultDirectory(folderName)
        let alreadyExists = manifest.skills[folderName] != nil
            || manifest.skills.values.contains(where: { $0.folderName == folderName })
            || LStatEntry.at(destination) != nil

        if alreadyExists {
            if case .adopt = discovery.resolution,
               case .directory = LStatEntry.at(destination),
               let existing = manifest.skills[folderName],
               let sourceHash = try? SkillHashing.directoryContentHash(at: source),
               let vaultHash = try? SkillHashing.directoryContentHash(at: destination),
               sourceHash == vaultHash {
                _ = try symlinkManager.moveToTrash(itemAt: source)
                try linkOriginalLocation(source, to: destination)
                var updated = existing
                let parsed = try SkillMetadataParser.parseSkillDirectory(at: destination)
                applyParsed(parsed, to: &updated)
                attachMount(targetID: discovery.sourceTargetID, to: &updated)
                updated.updatedAt = Date()
                manifest.skills[folderName] = updated
                try saveManifest(manifest)
                return
            }
            throw SkillServiceError.targetOccupiedByNonSymlink(path: destination.path)
        }

        try placeInVault(from: source, to: destination, forceCrossVolumeCopy: forceCrossVolumeCopy)
        try linkOriginalLocation(source, to: destination)
        let parsed = try SkillMetadataParser.parseSkillDirectory(at: destination)
        var skill = SkillItem(
            id: folderName,
            folderName: folderName,
            nativeName: parsed.nativeName,
            nativeDescription: parsed.nativeDescription,
            estimatedTokens: parsed.estimatedTokens,
            updatedAt: Date(),
            currentSkillMarkdownHash: parsed.skillMarkdownHash,
            rawSkillMarkdown: parsed.rawSkillMarkdown,
            fileTree: parsed.fileTree
        )
        attachMount(targetID: discovery.sourceTargetID, to: &skill)
        manifest.skills[folderName] = skill
        try saveManifest(manifest)
    }

    private func mergeDeduplicate(_ discovery: DiscoveredSkill, manifest: inout VaultManifest) throws {
        let existing = try existingSkill(for: discovery, in: manifest)
        let destination = vaultDirectory(existing.folderName)
        guard case .directory = LStatEntry.at(destination) else {
            throw SkillServiceError.vaultSkillNotFound(existing.folderName)
        }
        let source = try sourceDirectory(of: discovery)
        _ = try symlinkManager.moveToTrash(itemAt: source)
        try linkOriginalLocation(source, to: destination)
        guard var skill = manifest.skills[existing.id] else {
            throw SkillServiceError.vaultSkillNotFound(existing.id)
        }
        let parsed = try SkillMetadataParser.parseSkillDirectory(at: destination)
        applyParsed(parsed, to: &skill)
        if let targetID = discovery.sourceTargetID, !skill.mountedTargets.contains(targetID) {
            skill.mountedTargets.append(targetID)
            skill.mountedTargets.sort()
        }
        if let targetID = discovery.sourceTargetID {
            skill.mountHealthByTargetID[targetID] = .healthy
        }
        skill.updatedAt = Date()
        manifest.skills[existing.id] = skill
        try saveManifest(manifest)
    }

    private func overwriteVault(
        _ discovery: DiscoveredSkill,
        manifest: inout VaultManifest,
        forceCrossVolumeCopy: Bool
    ) throws {
        let existing = try existingSkill(for: discovery, in: manifest)
        let destination = vaultDirectory(existing.folderName)
        guard case .directory = LStatEntry.at(destination) else {
            throw SkillServiceError.vaultSkillNotFound(existing.folderName)
        }
        let source = try sourceDirectory(of: discovery)
        let backupURL = try symlinkManager.moveToTrash(itemAt: destination)
        do {
            try placeInVault(from: source, to: destination, forceCrossVolumeCopy: forceCrossVolumeCopy)
            try linkOriginalLocation(source, to: destination)
        } catch {
            rollbackVaultDirectory(backupURL: backupURL, to: destination)
            throw error
        }
        guard var skill = manifest.skills[existing.id] else {
            throw SkillServiceError.vaultSkillNotFound(existing.id)
        }
        let parsed = try SkillMetadataParser.parseSkillDirectory(at: destination)

        applyParsed(parsed, to: &skill)
        if let targetID = discovery.sourceTargetID, !skill.mountedTargets.contains(targetID) {
            skill.mountedTargets.append(targetID)
            skill.mountedTargets.sort()
        }
        if let targetID = discovery.sourceTargetID {
            skill.mountHealthByTargetID[targetID] = .healthy
        }
        skill.updatedAt = Date()
        manifest.skills[existing.id] = skill
        try saveManifest(manifest)
    }

    private func existingSkill(for discovery: DiscoveredSkill, in manifest: VaultManifest) throws -> SkillItem {
        let preferredID: String?
        switch discovery.conflict {
        case .identicalDuplicate(let id), .contentDiffers(let id):
            preferredID = id
        case .none, .targetOccupiedByDirectory:
            preferredID = nil
        }
        if let preferredID, let skill = manifest.skills[preferredID] {
            return skill
        }
        if let skill = manifest.skills.values.first(where: { $0.folderName == discovery.folderName }) {
            return skill
        }
        throw SkillServiceError.vaultSkillNotFound(discovery.folderName)
    }

    private func sourceDirectory(of discovery: DiscoveredSkill) throws -> URL {
        let source = URL(fileURLWithPath: discovery.discoveredPath, isDirectory: true)
        guard case .directory = LStatEntry.at(source) else {
            throw SkillServiceError.targetOccupiedByNonSymlink(path: source.path)
        }
        if isInsideVault(source) {
            throw SkillServiceError.targetOccupiedByNonSymlink(path: source.path)
        }
        return source
    }

    private func placeInVault(from source: URL, to destination: URL, forceCrossVolumeCopy: Bool) throws {
        try ensureVaultDirectory()
        guard LStatEntry.at(destination) == nil else {
            throw SkillServiceError.targetOccupiedByNonSymlink(path: destination.path)
        }
        let copyAcrossVolumes = forceCrossVolumeCopy || !isSameVolume(source, vaultRootURL)
        if !copyAcrossVolumes {
            try FileManager.default.moveItem(at: source, to: destination)
            return
        }

        do {
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            removePartialCopy(at: destination)
            throw error
        }

        let sourceHash: String
        let destinationHash: String
        do {
            sourceHash = try SkillHashing.directoryContentHash(at: source)
            destinationHash = try SkillHashing.directoryContentHash(at: destination)
        } catch {
            removePartialCopy(at: destination)
            throw error
        }
        guard sourceHash == destinationHash else {
            removePartialCopy(at: destination)
            throw SkillServiceError.crossVolumeHashMismatch(source: source, destination: destination)
        }

        do {
            try FileManager.default.removeItem(at: source)
        } catch {
            if LStatEntry.at(source) != nil {
                removePartialCopy(at: destination)
            }
            throw error
        }
    }

    private func linkOriginalLocation(_ original: URL, to vaultDirectory: URL) throws {
        try FileManager.default.createSymbolicLink(at: original, withDestinationURL: vaultDirectory)
    }

    private func removePartialCopy(at destination: URL) {
        guard LStatEntry.at(destination) != nil else {
            return
        }
        try? FileManager.default.removeItem(at: destination)
    }

    private func rollbackVaultDirectory(backupURL: URL, to destination: URL) {
        guard LStatEntry.at(destination) == nil, LStatEntry.at(backupURL) != nil else {
            return
        }
        try? FileManager.default.moveItem(at: backupURL, to: destination)
    }

    private func applyParsed(_ parsed: ParsedSkillMetadata, to skill: inout SkillItem) {
        skill.nativeName = parsed.nativeName
        skill.nativeDescription = parsed.nativeDescription
        skill.estimatedTokens = parsed.estimatedTokens
        skill.currentSkillMarkdownHash = parsed.skillMarkdownHash
        skill.rawSkillMarkdown = parsed.rawSkillMarkdown
        skill.fileTree = parsed.fileTree
    }

    private func vaultDirectory(_ folderName: String) -> URL {
        vaultRootURL.appendingPathComponent(folderName, isDirectory: true)
    }

    private func isSameVolume(_ source: URL, _ other: URL) -> Bool {
        guard let sourceDevice = deviceID(source), let otherDevice = deviceID(other) else {
            return false
        }
        return sourceDevice == otherDevice
    }

    private func deviceID(_ url: URL) -> dev_t? {
        var info = Darwin.stat()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return fstatat(AT_FDCWD, path, pointer, 0)
            }
        }
        return result == 0 ? info.st_dev : nil
    }

    func isInsideVaultDirectory(_ url: URL) -> Bool {
        isInsideVault(url)
    }

    func detectLocalProjectSkillDirectories(at directoryURL: URL) -> [DetectedLocalProjectTarget] {
        let standardizedRoot = directoryURL.standardizedFileURL
        guard LStatEntry.isExistingDirectoryFollowing(standardizedRoot), !isInsideVault(standardizedRoot) else {
            return []
        }

        let projectName = standardizedRoot.lastPathComponent
        var detected: [DetectedLocalProjectTarget] = []
        var seenPaths = Set<String>()

        for preset in LocalProjectSkillDirectoryPreset.all {
            let candidate = appendRelativePath(preset.relativePath, to: standardizedRoot).standardizedFileURL
            guard LStatEntry.isExistingDirectoryFollowing(candidate), !isInsideVault(candidate) else {
                continue
            }
            let key = candidate.resolvingSymlinksInPath().standardizedFileURL.path
            guard seenPaths.insert(key).inserted else {
                continue
            }
            detected.append(
                DetectedLocalProjectTarget(
                    projectName: projectName,
                    toolLabel: preset.label,
                    relativePath: preset.relativePath,
                    directoryURL: candidate
                )
            )
        }

        if !detected.isEmpty {
            return detected
        }

        if let matchedPreset = matchingPresetSuffix(for: standardizedRoot) {
            let inferredProject = projectRoot(byStripping: matchedPreset.relativePath, from: standardizedRoot)
            return [
                DetectedLocalProjectTarget(
                    projectName: inferredProject.lastPathComponent.isEmpty ? projectName : inferredProject.lastPathComponent,
                    toolLabel: matchedPreset.label,
                    relativePath: matchedPreset.relativePath,
                    directoryURL: standardizedRoot
                )
            ]
        }

        if containsDirectSkillSubdirectory(at: standardizedRoot) {
            return [
                DetectedLocalProjectTarget(
                    projectName: projectName,
                    toolLabel: nil,
                    relativePath: nil,
                    directoryURL: standardizedRoot
                )
            ]
        }

        return []
    }

    func createLocalProjectSkillDirectory(under projectURL: URL, relativePath: String) throws -> URL {
        let standardizedProject = projectURL.standardizedFileURL
        guard !isInsideVault(standardizedProject) else {
            throw LocalProjectDirectoryError.insideVault
        }
        let segments = try validateProjectRelativePath(relativePath)
        var targetURL = standardizedProject
        for segment in segments {
            targetURL = targetURL.appendingPathComponent(segment, isDirectory: true)
        }
        targetURL = targetURL.standardizedFileURL

        guard !isInsideVault(targetURL) else {
            throw LocalProjectDirectoryError.insideVault
        }

        if let existingKind = LStatEntry.at(targetURL) {
            switch existingKind {
            case .directory:
                break
            case .symbolicLink:
                guard LStatEntry.isExistingDirectoryFollowing(targetURL) else {
                    throw LocalProjectDirectoryError.targetIsNotDirectory(targetURL.path)
                }
            case .regularFile, .other:
                throw LocalProjectDirectoryError.targetIsNotDirectory(targetURL.path)
            }
        } else {
            try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: true)
        }

        let resolvedProject = standardizedProject.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedTarget = targetURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolvedTarget == resolvedProject || resolvedTarget.hasPrefix(resolvedProject + "/") else {
            throw LocalProjectDirectoryError.pathEscapesProject
        }
        guard !isInsideVault(targetURL) else {
            throw LocalProjectDirectoryError.insideVault
        }
        return targetURL
    }

    private func validateProjectRelativePath(_ relativePath: String) throws -> [String] {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else {
            throw LocalProjectDirectoryError.invalidRelativePath
        }
        let rawSegments = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var segments: [String] = []
        for segment in rawSegments {
            if segment.isEmpty {
                continue
            }
            if segment == "." || segment == ".." {
                throw LocalProjectDirectoryError.invalidRelativePath
            }
            segments.append(segment)
        }
        guard !segments.isEmpty else {
            throw LocalProjectDirectoryError.invalidRelativePath
        }
        return segments
    }

    private func appendRelativePath(_ relativePath: String, to baseURL: URL) -> URL {
        var url = baseURL
        for part in relativePath.split(separator: "/").map(String.init) where !part.isEmpty {
            url = url.appendingPathComponent(part, isDirectory: true)
        }
        return url
    }

    private func matchingPresetSuffix(for directoryURL: URL) -> LocalProjectSkillDirectoryPreset? {
        let components = directoryURL.pathComponents
        for preset in LocalProjectSkillDirectoryPreset.all {
            let suffix = preset.relativePath.split(separator: "/").map(String.init)
            guard !suffix.isEmpty, components.count > suffix.count else {
                continue
            }
            if Array(components.suffix(suffix.count)) == suffix {
                return preset
            }
        }
        return nil
    }

    private func projectRoot(byStripping relativePath: String, from skillDirectoryURL: URL) -> URL {
        let count = relativePath.split(separator: "/").count
        var url = skillDirectoryURL
        for _ in 0..<count {
            url = url.deletingLastPathComponent()
        }
        return url
    }

    private func containsDirectSkillSubdirectory(at directoryURL: URL) -> Bool {
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return false
        }
        for child in children {
            if child.lastPathComponent.hasPrefix(".") {
                continue
            }
            guard LStatEntry.isExistingDirectoryFollowing(child) else {
                continue
            }
            let skillMarkdown = child.appendingPathComponent("SKILL.md", isDirectory: false)
            if let kind = LStatEntry.at(skillMarkdown) {
                switch kind {
                case .regularFile:
                    return true
                case .symbolicLink where LStatEntry.targetExistsFollowingLink(skillMarkdown):
                    return true
                default:
                    break
                }
            }
        }
        return false
    }

    private func isInsideVault(_ url: URL) -> Bool {
        let root = vaultRootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path == root || path.hasPrefix(root + "/")
    }
}
