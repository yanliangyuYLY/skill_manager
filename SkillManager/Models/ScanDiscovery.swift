// Created by a

import Foundation

enum ConflictKind: Hashable, Sendable {
    case none
    case identicalDuplicate(existingSkillID: String)
    case contentDiffers(existingSkillID: String)
}

enum ConflictResolution: Hashable, Sendable {
    case adopt
    case mergeDeduplicate
    case renameCoexist(newName: String)
    case overwriteVault
    case pushVaultToTarget
    case skip
}

struct DiscoveredSkill: Identifiable, Hashable, Sendable {
    let id: UUID
    let folderName: String
    let discoveredPath: String
    let sourceTargetID: String?
    let nativeName: String
    let nativeDescription: String
    let directoryContentHash: String
    let estimatedTokens: Int
    let conflict: ConflictKind
    var resolution: ConflictResolution
    var isSelected: Bool

    init(
        id: UUID,
        folderName: String,
        discoveredPath: String,
        sourceTargetID: String?,
        nativeName: String,
        nativeDescription: String,
        directoryContentHash: String,
        estimatedTokens: Int,
        conflict: ConflictKind,
        resolution: ConflictResolution,
        isSelected: Bool
    ) {
        self.id = id
        self.folderName = folderName
        self.discoveredPath = discoveredPath
        self.sourceTargetID = sourceTargetID
        self.nativeName = nativeName
        self.nativeDescription = nativeDescription
        self.directoryContentHash = directoryContentHash
        self.estimatedTokens = estimatedTokens
        self.conflict = conflict
        self.resolution = resolution
        self.isSelected = isSelected
    }

    var assetStatus: AssetStatus {
        .unmanaged
    }
}
