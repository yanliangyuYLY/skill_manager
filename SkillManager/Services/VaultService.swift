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
            return "找不到目标目录：\(id)"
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

struct ProfilePruneOutcome: Equatable, Sendable {
    let updatedProfileIDs: [String]
    let updatedProfileNames: [String]
    let removedEmptyProfileIDs: [String]
    let removedEmptyProfileNames: [String]

    var hasChanges: Bool {
        !updatedProfileIDs.isEmpty || !removedEmptyProfileIDs.isEmpty
    }
}

struct ProfileMembershipOutcome: Equatable, Sendable {
    let skillID: String
    let addedProfileNames: [String]
    let createdProfileNames: [String]
    let removedProfileNames: [String]
    let removedEmptyProfileNames: [String]
    let unchangedProfileNames: [String]

    var hasChanges: Bool {
        !addedProfileNames.isEmpty
            || !createdProfileNames.isEmpty
            || !removedProfileNames.isEmpty
            || !removedEmptyProfileNames.isEmpty
    }
}

struct DeleteSkillPlan: Equatable, Sendable {
    let skillID: String
    let folderName: String
    let mountedTargetIDs: [String]
    let driftedTargetIDs: [String]
    let affectedProfileIDs: [String]
    let affectedProfileNames: [String]
    let profilesToDeleteIfEmptyIDs: [String]
    let profilesToDeleteIfEmptyNames: [String]

    var hasDriftedTargets: Bool { !driftedTargetIDs.isEmpty }
    var hasProfileChanges: Bool { !affectedProfileIDs.isEmpty || !profilesToDeleteIfEmptyIDs.isEmpty }
}

struct DeleteSkillOutcome: Equatable, Sendable {
    let skillID: String
    let folderName: String
    let trashedVaultURL: URL
    let unmountedTargetIDs: [String]
    let trashedDriftedTargetIDs: [String]
    let skippedTargetIDs: [String]
    let profilePrune: ProfilePruneOutcome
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
    let directoryManager: DirectoryMountManager
    let scannerService: ScannerService

    var manifestURL: URL {
        vaultRootURL.appendingPathComponent("vault-manifest.json", isDirectory: false)
    }

    init(vaultRootURL: URL) {
        self.vaultRootURL = vaultRootURL
        let manager = DirectoryMountManager(vaultRootURL: vaultRootURL)
        self.directoryManager = manager
        self.scannerService = ScannerService(vaultRootURL: vaultRootURL, directoryManager: manager)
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

    func adopt(_ discovery: DiscoveredSkill, in manifest: inout VaultManifest) throws {
        switch discovery.resolution {
        case .skip:
            return
        case .adopt:
            let folderName = try SkillHashing.validateFolderName(discovery.folderName)
            try ingestNewSkill(discovery, folderName: folderName, attachSourceTarget: true, manifest: &manifest)
        case .renameCoexist(let newName):
            let folderName = try SkillHashing.validateFolderName(newName)
            try ingestNewSkill(discovery, folderName: folderName, attachSourceTarget: false, manifest: &manifest)
        case .mergeDeduplicate:
            try mergeDeduplicate(discovery, manifest: &manifest)
        case .overwriteVault:
            try overwriteVault(discovery, manifest: &manifest)
        case .pushVaultToTarget:
            try pushVaultToDiscoveryTarget(discovery, manifest: &manifest)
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
        try directoryManager.mount(
            skillFolderName: skill.folderName,
            nativeName: skill.nativeName,
            to: target,
            existingMountedSkillsOnTarget: existing
        )
        attachMount(targetID: targetID, to: &skill)
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        try saveManifest(manifest)
    }

    func pushToTarget(skillID: String, to targetID: String, in manifest: inout VaultManifest) throws {
        guard var skill = manifest.skills[skillID] else {
            throw SkillServiceError.vaultSkillNotFound(skillID)
        }
        guard let target = manifest.scanTargets.first(where: { $0.id == targetID }) else {
            throw SkillServiceError.targetNotFound(targetID)
        }
        let existing = manifest.skills.values.filter { $0.mountedTargets.contains(targetID) }
        try directoryManager.pushVaultToTarget(
            skillFolderName: skill.folderName,
            nativeName: skill.nativeName,
            to: target,
            existingMountedSkillsOnTarget: existing
        )
        attachMount(targetID: targetID, to: &skill)
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        try saveManifest(manifest)
    }

    func convertLegacySymlinksToRealDirectories(
        in manifest: inout VaultManifest
    ) -> (convertedCount: Int, failures: [String]) {
        var convertedCount = 0
        var failures: [String] = []

        let sortedSkills = manifest.skills.values.sorted { $0.folderName < $1.folderName }
        for skill in sortedSkills {
            for target in manifest.scanTargets {
                let mountPoint = target.expandedURL.appendingPathComponent(skill.folderName, isDirectory: true)
                guard LStatEntry.isSymbolicLink(mountPoint) else {
                    continue
                }
                do {
                    try pushToTarget(skillID: skill.id, to: target.id, in: &manifest)
                    convertedCount += 1
                } catch {
                    failures.append("[\(skill.folderName) @ \(target.name)] \(error.localizedDescription)")
                }
            }
        }
        return (convertedCount, failures)
    }

    func pullFromTarget(skillID: String, from targetID: String, in manifest: inout VaultManifest) throws {
        guard var skill = manifest.skills[skillID] else {
            throw SkillServiceError.vaultSkillNotFound(skillID)
        }
        guard let target = manifest.scanTargets.first(where: { $0.id == targetID }) else {
            throw SkillServiceError.targetNotFound(targetID)
        }
        let targetSkillURL = target.expandedURL.appendingPathComponent(skill.folderName, isDirectory: true)
        guard case .directory = LStatEntry.at(targetSkillURL), !isInsideVault(targetSkillURL) else {
            throw SkillServiceError.targetOccupied(path: targetSkillURL.path)
        }
        let destination = vaultDirectory(skill.folderName)
        guard case .directory = LStatEntry.at(destination) else {
            throw SkillServiceError.vaultSkillNotFound(skill.folderName)
        }
        _ = try SkillMetadataParser.parseSkillDirectory(at: targetSkillURL)

        let backupURL = try directoryManager.moveToTrash(itemAt: destination)
        do {
            try directoryManager.copyDirectoryVerified(from: targetSkillURL, to: destination)
        } catch {
            directoryManager.rollbackItem(backupURL: backupURL, to: destination)
            throw error
        }
        let parsed = try SkillMetadataParser.parseSkillDirectory(at: destination)
        applyParsed(parsed, to: &skill)
        attachMount(targetID: targetID, to: &skill)
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        try saveManifest(manifest)
    }

    func unmount(
        skillID: String,
        from targetID: String,
        trashIfDrifted: Bool = false,
        in manifest: inout VaultManifest
    ) throws {
        guard var skill = manifest.skills[skillID] else {
            throw SkillServiceError.vaultSkillNotFound(skillID)
        }
        guard let target = manifest.scanTargets.first(where: { $0.id == targetID }) else {
            throw SkillServiceError.targetNotFound(targetID)
        }
        try directoryManager.unmount(
            skillFolderName: skill.folderName,
            from: target,
            trashIfDrifted: trashIfDrifted
        )
        skill.mountedTargets.removeAll { $0 == targetID }
        skill.mountHealthByTargetID[targetID] = .unmounted
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        try saveManifest(manifest)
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

    static func pruneMissingSkillsFromProfiles(
        removedSkillIDs: Set<String>? = nil,
        in manifest: inout VaultManifest
    ) -> ProfilePruneOutcome {
        var updatedProfileIDs: [String] = []
        var updatedProfileNames: [String] = []
        var removedEmptyProfileIDs: [String] = []
        var removedEmptyProfileNames: [String] = []
        var survivingProfiles: [SkillProfile] = []

        for var profile in manifest.profiles {
            let filtered = profile.skillIDs.filter { id in
                if let removedSkillIDs {
                    return !removedSkillIDs.contains(id)
                }
                return manifest.skills[id] != nil
            }
            if filtered == profile.skillIDs {
                survivingProfiles.append(profile)
                continue
            }
            if filtered.isEmpty {
                removedEmptyProfileIDs.append(profile.id)
                removedEmptyProfileNames.append(profile.name)
            } else {
                profile.skillIDs = filtered
                survivingProfiles.append(profile)
                updatedProfileIDs.append(profile.id)
                updatedProfileNames.append(profile.name)
            }
        }

        manifest.profiles = survivingProfiles
        return ProfilePruneOutcome(
            updatedProfileIDs: updatedProfileIDs,
            updatedProfileNames: updatedProfileNames,
            removedEmptyProfileIDs: removedEmptyProfileIDs,
            removedEmptyProfileNames: removedEmptyProfileNames
        )
    }

    static func buildDeleteSkillPlan(
        skillID: String,
        in manifest: VaultManifest,
        driftedTargetIDs: [String]? = nil
    ) throws -> DeleteSkillPlan {
        guard let skill = manifest.skills[skillID] else {
            throw SkillServiceError.vaultSkillNotFound(skillID)
        }

        let resolvedDrifted: [String]
        if let driftedTargetIDs {
            resolvedDrifted = Array(Set(driftedTargetIDs)).sorted()
        } else {
            resolvedDrifted = skill.mountHealthByTargetID
                .compactMap { targetID, health in health == .drifted ? targetID : nil }
                .sorted()
        }

        var affectedProfileIDs: [String] = []
        var affectedProfileNames: [String] = []
        var profilesToDeleteIfEmptyIDs: [String] = []
        var profilesToDeleteIfEmptyNames: [String] = []

        for profile in manifest.profiles where profile.skillIDs.contains(skillID) {
            let remaining = profile.skillIDs.filter { $0 != skillID }
            if remaining.isEmpty {
                profilesToDeleteIfEmptyIDs.append(profile.id)
                profilesToDeleteIfEmptyNames.append(profile.name)
            } else {
                affectedProfileIDs.append(profile.id)
                affectedProfileNames.append(profile.name)
            }
        }

        return DeleteSkillPlan(
            skillID: skill.id,
            folderName: skill.folderName,
            mountedTargetIDs: skill.mountedTargets.sorted(),
            driftedTargetIDs: resolvedDrifted,
            affectedProfileIDs: affectedProfileIDs,
            affectedProfileNames: affectedProfileNames,
            profilesToDeleteIfEmptyIDs: profilesToDeleteIfEmptyIDs,
            profilesToDeleteIfEmptyNames: profilesToDeleteIfEmptyNames
        )
    }

    static func applyProfileMembershipUpdate(
        skillID: String,
        addToProfiles: [String] = [],
        removeFromProfiles: [String] = [],
        in manifest: inout VaultManifest
    ) throws -> ProfileMembershipOutcome {
        guard manifest.skills[skillID] != nil else {
            throw SkillServiceError.vaultSkillNotFound(skillID)
        }

        let normalizedAdds = deduplicatedTrimmed(addToProfiles)
        let normalizedRemoves = deduplicatedTrimmed(removeFromProfiles)

        var addedProfileNames: [String] = []
        var createdProfileNames: [String] = []
        var removedProfileNames: [String] = []
        var removedEmptyProfileNames: [String] = []
        var unchangedProfileNames: [String] = []

        for key in normalizedAdds {
            if let index = matchProfileIndex(key: key, in: manifest.profiles) {
                if manifest.profiles[index].skillIDs.contains(skillID) {
                    unchangedProfileNames.append(manifest.profiles[index].name)
                } else {
                    manifest.profiles[index].skillIDs.append(skillID)
                    manifest.profiles[index].skillIDs = Array(Set(manifest.profiles[index].skillIDs)).sorted()
                    addedProfileNames.append(manifest.profiles[index].name)
                }
            } else {
                let profile = SkillProfile(
                    id: "profile-\(UUID().uuidString.prefix(8).lowercased())",
                    name: key,
                    targetID: "",
                    skillIDs: [skillID]
                )
                manifest.profiles.append(profile)
                createdProfileNames.append(profile.name)
            }
        }

        for key in normalizedRemoves {
            guard let index = matchProfileIndex(key: key, in: manifest.profiles) else {
                continue
            }
            guard manifest.profiles[index].skillIDs.contains(skillID) else {
                continue
            }
            let name = manifest.profiles[index].name
            manifest.profiles[index].skillIDs.removeAll { $0 == skillID }
            if manifest.profiles[index].skillIDs.isEmpty {
                manifest.profiles.remove(at: index)
                removedEmptyProfileNames.append(name)
            } else {
                removedProfileNames.append(name)
            }
        }

        return ProfileMembershipOutcome(
            skillID: skillID,
            addedProfileNames: addedProfileNames,
            createdProfileNames: createdProfileNames,
            removedProfileNames: removedProfileNames,
            removedEmptyProfileNames: removedEmptyProfileNames,
            unchangedProfileNames: unchangedProfileNames
        )
    }

    func planDeleteSkill(skillID: String, in manifest: VaultManifest) throws -> DeleteSkillPlan {
        guard let skill = manifest.skills[skillID] else {
            throw SkillServiceError.vaultSkillNotFound(skillID)
        }
        var drifted: [String] = []
        var liveMounted: [String] = []
        for target in manifest.scanTargets {
            switch directoryManager.inspectMountHealth(skillFolderName: skill.folderName, in: target) {
            case .synced:
                liveMounted.append(target.id)
            case .drifted:
                liveMounted.append(target.id)
                drifted.append(target.id)
            case .unmounted, .conflict:
                break
            }
        }
        var snapshot = manifest
        if var updatedSkill = snapshot.skills[skillID] {
            updatedSkill.mountedTargets = Array(Set(liveMounted)).sorted()
            snapshot.skills[skillID] = updatedSkill
        }
        return try Self.buildDeleteSkillPlan(
            skillID: skillID,
            in: snapshot,
            driftedTargetIDs: drifted
        )
    }

    func deleteSkill(
        skillID: String,
        unmountTargets: Bool = true,
        trashDriftedTargets: Bool = false,
        in manifest: inout VaultManifest
    ) throws -> DeleteSkillOutcome {
        guard let skill = manifest.skills[skillID] else {
            throw SkillServiceError.vaultSkillNotFound(skillID)
        }
        let folderName = try SkillHashing.validateFolderName(skill.folderName)
        let vaultURL = vaultDirectory(folderName)
        guard case .directory = LStatEntry.at(vaultURL) else {
            throw SkillServiceError.vaultSkillNotFound(folderName)
        }

        var syncedTargets: [MountTarget] = []
        var driftedTargets: [MountTarget] = []
        var skippedTargetIDs: [String] = []

        if unmountTargets {
            for target in manifest.scanTargets {
                switch directoryManager.inspectMountHealth(skillFolderName: folderName, in: target) {
                case .synced:
                    syncedTargets.append(target)
                case .drifted:
                    driftedTargets.append(target)
                case .conflict:
                    skippedTargetIDs.append(target.id)
                case .unmounted:
                    break
                }
            }

            if !driftedTargets.isEmpty && !trashDriftedTargets {
                let firstPath = driftedTargets[0].expandedURL
                    .appendingPathComponent(folderName, isDirectory: true)
                    .path
                throw SkillServiceError.directoryDrifted(path: firstPath)
            }
        }

        var unmountedTargetIDs: [String] = []
        var trashedDriftedTargetIDs: [String] = []

        if unmountTargets {
            for target in syncedTargets {
                try directoryManager.unmount(skillFolderName: folderName, from: target, trashIfDrifted: false)
                unmountedTargetIDs.append(target.id)
            }
            for target in driftedTargets {
                try directoryManager.unmount(skillFolderName: folderName, from: target, trashIfDrifted: true)
                trashedDriftedTargetIDs.append(target.id)
            }
        }

        let trashedVaultURL = try directoryManager.moveToTrash(itemAt: vaultURL)
        manifest.skills.removeValue(forKey: skillID)
        let profilePrune = Self.pruneMissingSkillsFromProfiles(removedSkillIDs: [skillID], in: &manifest)
        try saveManifest(manifest)

        return DeleteSkillOutcome(
            skillID: skillID,
            folderName: folderName,
            trashedVaultURL: trashedVaultURL,
            unmountedTargetIDs: unmountedTargetIDs.sorted(),
            trashedDriftedTargetIDs: trashedDriftedTargetIDs.sorted(),
            skippedTargetIDs: skippedTargetIDs.sorted(),
            profilePrune: profilePrune
        )
    }

    func importSkill(
        from sourceURL: URL,
        folderName requestedFolderName: String? = nil,
        sourceTargetID: String? = nil,
        in manifest: inout VaultManifest
    ) throws -> SkillItem {
        let standardizedSource = sourceURL.standardizedFileURL
        guard case .directory = LStatEntry.at(standardizedSource) else {
            throw SkillServiceError.targetOccupied(path: standardizedSource.path)
        }
        guard !isInsideVault(standardizedSource) else {
            throw SkillServiceError.targetOccupied(path: standardizedSource.path)
        }
        _ = try SkillMetadataParser.parseSkillDirectory(at: standardizedSource)

        let rawFolderName = requestedFolderName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderName = try SkillHashing.validateFolderName(
            (rawFolderName?.isEmpty == false) ? rawFolderName! : standardizedSource.lastPathComponent
        )
        let destination = vaultDirectory(folderName)
        let alreadyExists = manifest.skills[folderName] != nil
            || manifest.skills.values.contains(where: { $0.folderName == folderName })
            || LStatEntry.at(destination) != nil
        guard !alreadyExists else {
            throw SkillServiceError.targetOccupied(path: destination.path)
        }

        try ensureVaultDirectory()
        try directoryManager.copyDirectoryVerified(from: standardizedSource, to: destination)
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
        if let sourceTargetID,
           let target = manifest.scanTargets.first(where: { $0.id == sourceTargetID }) {
            let expectedPath = target.expandedURL
                .appendingPathComponent(folderName, isDirectory: true)
                .resolvingSymlinksInPath()
                .standardizedFileURL.path
            let actualSourcePath = standardizedSource
                .resolvingSymlinksInPath()
                .standardizedFileURL.path
            if expectedPath == actualSourcePath {
                attachMount(targetID: target.id, to: &skill)
            }
        }
        manifest.skills[folderName] = skill
        try saveManifest(manifest)
        return skill
    }

    func updateProfileMemberships(
        skillID: String,
        addToProfiles: [String] = [],
        removeFromProfiles: [String] = [],
        in manifest: inout VaultManifest
    ) throws -> ProfileMembershipOutcome {
        let outcome = try Self.applyProfileMembershipUpdate(
            skillID: skillID,
            addToProfiles: addToProfiles,
            removeFromProfiles: removeFromProfiles,
            in: &manifest
        )
        if outcome.hasChanges {
            try saveManifest(manifest)
        }
        return outcome
    }

    private static func matchProfileIndex(key: String, in profiles: [SkillProfile]) -> Int? {
        if let byID = profiles.firstIndex(where: { $0.id == key }) {
            return byID
        }
        return profiles.firstIndex(where: { $0.name == key })
    }

    private static func deduplicatedTrimmed(_ values: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in values {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else {
                continue
            }
            result.append(trimmed)
        }
        return result
    }

    private func attachMount(targetID: String?, to skill: inout SkillItem) {
        guard let targetID else { return }
        if !skill.mountedTargets.contains(targetID) {
            skill.mountedTargets.append(targetID)
            skill.mountedTargets.sort()
        }
        skill.mountHealthByTargetID[targetID] = .synced
    }

    private func ingestNewSkill(
        _ discovery: DiscoveredSkill,
        folderName: String,
        attachSourceTarget: Bool,
        manifest: inout VaultManifest
    ) throws {
        let source = try sourceDirectory(of: discovery)
        let destination = vaultDirectory(folderName)
        let alreadyExists = manifest.skills[folderName] != nil
            || manifest.skills.values.contains(where: { $0.folderName == folderName })
            || LStatEntry.at(destination) != nil

        if alreadyExists {
            if attachSourceTarget,
               case .adopt = discovery.resolution,
               case .directory = LStatEntry.at(destination),
               let existing = manifest.skills[folderName],
               let sourceHash = try? SkillHashing.directoryContentHash(at: source),
               let vaultHash = try? SkillHashing.directoryContentHash(at: destination),
               sourceHash == vaultHash {
                var updated = existing
                let parsed = try SkillMetadataParser.parseSkillDirectory(at: destination)
                applyParsed(parsed, to: &updated)
                attachMount(targetID: discovery.sourceTargetID, to: &updated)
                updated.updatedAt = Date()
                manifest.skills[folderName] = updated
                try saveManifest(manifest)
                return
            }
            throw SkillServiceError.targetOccupied(path: destination.path)
        }

        try ensureVaultDirectory()
        try directoryManager.copyDirectoryVerified(from: source, to: destination)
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
        if attachSourceTarget {
            attachMount(targetID: discovery.sourceTargetID, to: &skill)
        }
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
        let sourceHash = try SkillHashing.directoryContentHash(at: source)
        let vaultHash = try SkillHashing.directoryContentHash(at: destination)
        guard sourceHash == vaultHash else {
            throw SkillServiceError.copyVerificationFailed(source: source, destination: destination)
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

    private func overwriteVault(_ discovery: DiscoveredSkill, manifest: inout VaultManifest) throws {
        let existing = try existingSkill(for: discovery, in: manifest)
        let destination = vaultDirectory(existing.folderName)
        guard case .directory = LStatEntry.at(destination) else {
            throw SkillServiceError.vaultSkillNotFound(existing.folderName)
        }
        let source = try sourceDirectory(of: discovery)
        _ = try SkillMetadataParser.parseSkillDirectory(at: source)

        let backupURL = try directoryManager.moveToTrash(itemAt: destination)
        do {
            try directoryManager.copyDirectoryVerified(from: source, to: destination)
        } catch {
            directoryManager.rollbackItem(backupURL: backupURL, to: destination)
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

    private func pushVaultToDiscoveryTarget(_ discovery: DiscoveredSkill, manifest: inout VaultManifest) throws {
        let existing = try existingSkill(for: discovery, in: manifest)
        let vaultURL = vaultDirectory(existing.folderName)
        guard case .directory = LStatEntry.at(vaultURL) else {
            throw SkillServiceError.vaultSkillNotFound(existing.folderName)
        }
        let targetDir = try sourceDirectory(of: discovery)
        let backupURL = try directoryManager.moveToTrash(itemAt: targetDir)
        do {
            try directoryManager.copyDirectoryVerified(from: vaultURL, to: targetDir)
        } catch {
            directoryManager.rollbackItem(backupURL: backupURL, to: targetDir)
            throw error
        }
        guard var skill = manifest.skills[existing.id] else {
            throw SkillServiceError.vaultSkillNotFound(existing.id)
        }
        let parsed = try SkillMetadataParser.parseSkillDirectory(at: vaultURL)
        applyParsed(parsed, to: &skill)
        attachMount(targetID: discovery.sourceTargetID, to: &skill)
        skill.updatedAt = Date()
        manifest.skills[existing.id] = skill
        try saveManifest(manifest)
    }

    private func existingSkill(for discovery: DiscoveredSkill, in manifest: VaultManifest) throws -> SkillItem {
        let preferredID: String?
        switch discovery.conflict {
        case .identicalDuplicate(let id), .contentDiffers(let id):
            preferredID = id
        case .none:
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
            throw SkillServiceError.targetOccupied(path: source.path)
        }
        if isInsideVault(source) {
            throw SkillServiceError.targetOccupied(path: source.path)
        }
        return source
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
