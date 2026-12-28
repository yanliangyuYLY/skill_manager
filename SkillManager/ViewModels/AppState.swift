// Created by a

import AppKit
import Darwin
import Foundation
import Observation
import SwiftUI

enum SidebarFilter: Hashable, Sendable {
    case all
    case active
    case stored
    case unmanaged
    case target(String)
    case profile(String)
    case tag(String)
}

enum SkillPreviewTab: String, CaseIterable, Hashable, Sendable {
    case markdown = "SKILL.md"
    case files = "文件结构"
}

struct MountConflictAlert: Identifiable, Equatable, Sendable {
    let id: UUID
    let skillID: String
    let targetID: String
    let targetName: String
    let reason: String
}

struct DriftedUnmountAlert: Identifiable, Equatable, Sendable {
    let id: UUID
    let skillID: String
    let targetID: String
    let targetName: String
    let reason: String
}

enum ConflictDiffContext: Equatable, Sendable {
    case discovery(UUID)
    case mountedDrift(skillID: String, targetID: String, targetName: String)
}

enum AppAppearanceMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system:
            return "跟随系统"
        case .light:
            return "浅色"
        case .dark:
            return "深色"
        }
    }

    var symbolName: String {
        switch self {
        case .system:
            return "circle.lefthalf.filled"
        case .light:
            return "sun.max"
        case .dark:
            return "moon"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        case .dark:
            return NSAppearance(named: .darkAqua)
        }
    }
}

enum SkillSortOrder: String, CaseIterable, Identifiable, Hashable, Sendable {
    case nameAscending
    case tokensDescending
    case updatedDescending
    case mountsDescending
    case staleFirst

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nameAscending:
            return "名称 A–Z"
        case .tokensDescending:
            return "Token 从高到低"
        case .updatedDescending:
            return "最近更新"
        case .mountsDescending:
            return "挂载数量"
        case .staleFirst:
            return "简介过期优先"
        }
    }
}

struct TokenBudgetSummary: Equatable, Sendable {
    static let highLoadThreshold = 20_000

    let skillCount: Int
    let totalTokens: Int

    var isHighLoad: Bool { totalTokens >= Self.highLoadThreshold }

    var formattedTotalTokens: String {
        if totalTokens < 1000 {
            return "~\(totalTokens) tokens"
        }
        let tenths = (totalTokens * 10 + 500) / 1000
        let whole = tenths / 10
        let fraction = tenths % 10
        return "~\(whole).\(fraction)k tokens"
    }
}

struct ProfileEditorContext: Identifiable, Equatable, Sendable {
    let id: UUID
    let editingProfileID: String?
    let initialName: String
    let initialTargetID: String
    let initialSkillIDs: [String]
}

enum BatchSummaryScope: String, CaseIterable, Identifiable, Hashable, Sendable {
    case missingAndStale
    case missingOnly
    case allNonManual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .missingAndStale:
            return "缺失与过期 AI 简介"
        case .missingOnly:
            return "仅缺失简介"
        case .allNonManual:
            return "全部非手写简介"
        }
    }
}

struct PendingLocalProjectSetup: Identifiable, Equatable, Sendable {
    let id = UUID()
    let projectURL: URL

    var projectName: String {
        projectURL.lastPathComponent
    }
}

@MainActor
@Observable
final class AppState {
    static let vaultRootDefaultsKey = "vaultRootPath"
    static let fileWatcherEnabledDefaultsKey = "fileWatcherEnabled"
    static let dismissedGlobalTargetIDsDefaultsKey = "dismissedGlobalTargetIDs"
    static let appearanceModeDefaultsKey = "appAppearanceMode"

    var manifest: VaultManifest
    var discoveries: [DiscoveredSkill]
    var selectedFilter: SidebarFilter = .all
    var selectedSkillID: String?
    var selectedDiscoveryID: UUID?
    var searchText: String = ""
    var isScanning: Bool = false {
        didSet {
            if oldValue, !isScanning {
                flushPendingWatchRescan()
            }
        }
    }
    var isAdopting: Bool = false {
        didSet {
            if oldValue, !isAdopting {
                flushPendingWatchRescan()
            }
        }
    }
    var isPresentingScanSheet: Bool = false
    var previewTab: SkillPreviewTab = .markdown
    var toastMessage: String?
    var pendingConflictAlert: MountConflictAlert?
    var pendingDriftedUnmount: DriftedUnmountAlert?
    var vaultRootPath: String
    var pendingErrorMessage: String?
    var pendingRemoveMountsSkillID: String?
    var pendingDeleteSkillPlan: DeleteSkillPlan?
    var isDeletingSkill: Bool = false {
        didSet {
            if oldValue, !isDeletingSkill {
                flushPendingWatchRescan()
            }
        }
    }
    var recentlyAddedSkillIDs: [String] = []
    var preferredPromptMode: AIPromptTaskMode?
    var listRevision: Int = 0
    var sortOrder: SkillSortOrder = .nameAscending
    var profileEditorContext: ProfileEditorContext?
    var pendingProfileApplyID: String?
    var isApplyingProfile: Bool = false {
        didSet {
            if oldValue, !isApplyingProfile {
                flushPendingWatchRescan()
            }
        }
    }
    var isConvertingLegacySymlinks: Bool = false {
        didSet {
            if oldValue, !isConvertingLegacySymlinks {
                flushPendingWatchRescan()
            }
        }
    }
    var isPresentingBatchSummarySheet: Bool = false
    var isFileWatcherEnabled: Bool
    var appearanceMode: AppAppearanceMode
    var isFileWatcherActive: Bool = false
    var watchedDirectoryCount: Int = 0
    var activeConflictDiffContext: ConflictDiffContext?
    var activeConflictDiff: SkillDirectoryDiff?
    var activeConflictDiffError: String?
    var isLoadingConflictDiff: Bool = false
    var isPresentingTrashSheet: Bool = false
    var trashItems: [TrashItem] = []
    var isLoadingTrash: Bool = false
    var pendingLocalProjectSetup: PendingLocalProjectSetup?

    var activeConflictDiffDiscoveryID: UUID? {
        if case .discovery(let id) = activeConflictDiffContext {
            return id
        }
        return nil
    }

    private(set) var vaultService: VaultService?
    private let fileWatcher: any FileWatcherProtocol
    private let watchDebounceNanoseconds: UInt64
    private let selfWriteSuppressionDuration: TimeInterval
    private var watcherSuppressedUntil = Date.distantPast
    private var watchDebounceTask: Task<Void, Never>?
    private var hasPendingWatchRescan = false
    private var manifestReloadDebounceTask: Task<Void, Never>?
    private var hasPendingManifestReload = false
    private var watcherSessionStarted = false
    private var isFlushingWatchRescan = false
    private var conflictDiffGeneration = 0
    private var vaultSessionGeneration = 0
    private let userDefaults: UserDefaults
    private var toastGeneration = 0
    private var toastTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var scanGeneration = 0

    var isLiveMode: Bool { vaultService != nil }

    init(
        manifest: VaultManifest,
        discoveries: [DiscoveredSkill],
        selectedSkillID: String? = nil,
        vaultService: VaultService? = nil,
        vaultRootPath: String = "~/.skill-vault",
        userDefaults: UserDefaults = .standard,
        fileWatcher: (any FileWatcherProtocol)? = nil,
        watchDebounceNanoseconds: UInt64 = 800_000_000,
        selfWriteSuppressionDuration: TimeInterval = 1.5
    ) {
        self.manifest = manifest
        self.discoveries = discoveries
        self.selectedSkillID = selectedSkillID
        self.vaultService = vaultService
        self.vaultRootPath = vaultRootPath
        self.userDefaults = userDefaults
        self.fileWatcher = fileWatcher ?? NoOpFileWatcher()
        self.watchDebounceNanoseconds = watchDebounceNanoseconds
        self.selfWriteSuppressionDuration = selfWriteSuppressionDuration
        if userDefaults.object(forKey: Self.fileWatcherEnabledDefaultsKey) == nil {
            self.isFileWatcherEnabled = true
        } else {
            self.isFileWatcherEnabled = userDefaults.bool(forKey: Self.fileWatcherEnabledDefaultsKey)
        }
        if let rawAppearance = userDefaults.string(forKey: Self.appearanceModeDefaultsKey),
           let savedAppearance = AppAppearanceMode(rawValue: rawAppearance) {
            self.appearanceMode = savedAppearance
        } else {
            self.appearanceMode = .system
        }
    }

    convenience init(
        vaultService: VaultService,
        vaultRootPath: String? = nil,
        userDefaults: UserDefaults = .standard,
        fileWatcher: (any FileWatcherProtocol)? = nil,
        watchDebounceNanoseconds: UInt64 = 800_000_000,
        selfWriteSuppressionDuration: TimeInterval = 1.5
    ) {
        let displayPath = vaultRootPath ?? Self.tildeDisplayPath(for: vaultService.vaultRootURL)
        let loaded: VaultManifest
        let loadError: String?
        do {
            try vaultService.ensureVaultDirectory()
            loaded = try vaultService.loadManifest()
            loadError = nil
        } catch {
            loaded = VaultManifest.defaultEmpty()
            loadError = error.localizedDescription
        }
        self.init(
            manifest: loaded,
            discoveries: [],
            vaultService: vaultService,
            vaultRootPath: displayPath,
            userDefaults: userDefaults,
            fileWatcher: fileWatcher,
            watchDebounceNanoseconds: watchDebounceNanoseconds,
            selfWriteSuppressionDuration: selfWriteSuppressionDuration
        )
        pendingErrorMessage = loadError
    }

    static func mock() -> AppState {
        let state = AppState(
            manifest: MockData.sampleManifest,
            discoveries: MockData.sampleDiscoveries,
            fileWatcher: NoOpFileWatcher()
        )
        state.isFileWatcherEnabled = true
        state.appearanceMode = .system
        state.selectedSkillID = state.allSkillsSorted.first?.id
        return state
    }

    static func empty() -> AppState {
        let state = AppState(
            manifest: VaultManifest.defaultEmpty(),
            discoveries: [],
            fileWatcher: NoOpFileWatcher()
        )
        state.isFileWatcherEnabled = true
        state.appearanceMode = .system
        return state
    }

    func setAppearanceMode(_ mode: AppAppearanceMode) {
        appearanceMode = mode
        if isLiveMode {
            userDefaults.set(mode.rawValue, forKey: Self.appearanceModeDefaultsKey)
            applyAppearanceToApplication()
        }
    }

    func applyAppearanceToApplication() {
        guard isLiveMode, let application = NSApp else { return }
        let targetAppearance = appearanceMode.nsAppearance
        application.appearance = targetAppearance
        for window in application.windows {
            window.appearance = targetAppearance
            window.viewsNeedDisplay = true
            window.contentView?.needsLayout = true
            window.contentView?.needsDisplay = true
        }
    }

    static func live(userDefaults: UserDefaults = .standard) -> AppState {
        let stored = userDefaults.string(forKey: vaultRootDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let path = (stored?.isEmpty == false) ? stored! : "~/.skill-vault"
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        return AppState(
            vaultService: VaultService(vaultRootURL: url),
            vaultRootPath: path,
            userDefaults: userDefaults,
            fileWatcher: FSEventsFileWatcher()
        )
    }

    var trashTotalByteSize: Int64 {
        trashItems.reduce(Int64(0)) { $0 + $1.byteSize }
    }

    var formattedTrashTotalSize: String {
        ByteCountFormatter.string(fromByteCount: trashTotalByteSize, countStyle: .file)
    }

    var allSkillsSorted: [SkillItem] {
        manifest.skills.values.sorted {
            $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending
        }
    }

    struct SidebarStats: Equatable, Sendable {
        let totalCount: Int
        let activeCount: Int
        let storedCount: Int
        let mountedCountsByTargetID: [String: Int]
        let allTags: [String]
    }

    var filteredSkills: [SkillItem] {
        if selectedFilter == .unmanaged {
            return []
        }
        let matched = manifest.skills.values.filter { skill in
            matches(skill, filter: selectedFilter) && skill.matches(query: searchText)
        }
        return sorted(matched)
    }

    var filteredDiscoveries: [DiscoveredSkill] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched: [DiscoveredSkill]
        if query.isEmpty {
            matched = discoveries
        } else {
            matched = discoveries.filter { discovery in
                discovery.folderName.localizedCaseInsensitiveContains(query)
                    || discovery.nativeName.localizedCaseInsensitiveContains(query)
                    || discovery.nativeDescription.localizedCaseInsensitiveContains(query)
                    || discovery.discoveredPath.localizedCaseInsensitiveContains(query)
            }
        }
        return matched.sorted {
            $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending
        }
    }

    var selectedSkill: SkillItem? {
        guard let selectedSkillID else { return nil }
        return manifest.skills[selectedSkillID]
    }

    var selectedDiscovery: DiscoveredSkill? {
        guard let selectedDiscoveryID else { return nil }
        return discoveries.first { $0.id == selectedDiscoveryID }
    }

    var globalTargets: [MountTarget] {
        manifest.scanTargets.filter { $0.type == .global }
    }

    var projectTargets: [MountTarget] {
        manifest.scanTargets.filter { $0.type == .project }
    }

    var sidebarStats: SidebarStats {
        var active = 0
        var stored = 0
        var mountedCounts: [String: Int] = [:]
        var tagSet = Set<String>()
        for skill in manifest.skills.values {
            if skill.assetStatus == .active {
                active += 1
            } else {
                stored += 1
            }
            for targetID in skill.mountedTargets {
                mountedCounts[targetID, default: 0] += 1
            }
            for tag in skill.tags {
                tagSet.insert(tag)
            }
        }
        return SidebarStats(
            totalCount: manifest.skills.count,
            activeCount: active,
            storedCount: stored,
            mountedCountsByTargetID: mountedCounts,
            allTags: tagSet.sorted()
        )
    }

    var allTags: [String] {
        Array(Set(manifest.skills.values.flatMap(\.tags))).sorted()
    }

    var totalCount: Int { manifest.skills.count }
    var activeCount: Int { manifest.skills.values.filter { $0.assetStatus == .active }.count }
    var storedCount: Int { manifest.skills.values.filter { $0.assetStatus == .stored }.count }
    var unmanagedCount: Int { discoveries.count }

    var legacySymlinkConflictCount: Int {
        var count = 0
        for skill in manifest.skills.values {
            for health in skill.mountHealthByTargetID.values {
                if case .conflict(let reason) = health, reason.contains("软链") {
                    count += 1
                }
            }
        }
        return count
    }

    var selectedTarget: MountTarget? {
        guard case .target(let id) = selectedFilter else { return nil }
        return manifest.scanTargets.first { $0.id == id }
    }

    var selectedProfile: SkillProfile? {
        guard case .profile(let id) = selectedFilter else { return nil }
        return manifest.profiles.first { $0.id == id }
    }

    var currentTokenBudget: TokenBudgetSummary {
        if case .target(let id) = selectedFilter,
           searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return tokenBudget(forTargetID: id)
        }
        if selectedFilter == .unmanaged {
            return TokenBudgetSummary(
                skillCount: filteredDiscoveries.count,
                totalTokens: filteredDiscoveries.reduce(0) { $0 + $1.estimatedTokens }
            )
        }
        return TokenBudgetSummary(
            skillCount: filteredSkills.count,
            totalTokens: filteredSkills.reduce(0) { $0 + $1.estimatedTokens }
        )
    }

    var vaultDirectoryURL: URL {
        if let vaultService {
            return vaultService.vaultRootURL
        }
        let expanded = (vaultRootPath as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    var trashDirectoryURL: URL {
        vaultDirectoryURL.appendingPathComponent(".trash", isDirectory: true)
    }

    func skillDirectoryURL(for skillID: String) -> URL? {
        guard let skill = manifest.skills[skillID] else { return nil }
        return vaultDirectoryURL.appendingPathComponent(skill.folderName, isDirectory: true)
    }

    func skillMarkdownURL(for skillID: String) -> URL? {
        skillDirectoryURL(for: skillID)?.appendingPathComponent("SKILL.md", isDirectory: false)
    }

    func updateUserSummary(_ summary: String, for skillID: String) {
        guard var skill = manifest.skills[skillID] else { return }
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        skill.userSummary = trimmed.isEmpty ? nil : trimmed
        if let hash = skill.currentSkillMarkdownHash {
            skill.summaryBasedOnHash = hash
        }
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        persistManifestIfLive()
    }

    func updateUserNotes(_ notes: String, for skillID: String) {
        guard var skill = manifest.skills[skillID] else { return }
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let newValue = trimmed.isEmpty ? nil : trimmed
        guard skill.userNotes != newValue else { return }
        skill.userNotes = newValue
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        persistManifestIfLive()
    }

    func addTag(_ tag: String, to skillID: String) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var skill = manifest.skills[skillID] else { return }
        guard !skill.tags.contains(trimmed) else { return }
        skill.tags.append(trimmed)
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        persistManifestIfLive()
    }

    func removeTag(_ tag: String, from skillID: String) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var skill = manifest.skills[skillID] else { return }
        let original = skill.tags
        skill.tags.removeAll { $0 == trimmed }
        guard skill.tags != original else { return }
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        persistManifestIfLive()
    }

    func toggleMount(skillID: String, targetID: String) {
        guard let skill = manifest.skills[skillID] else { return }
        let targetName = manifest.scanTargets.first { $0.id == targetID }?.name ?? targetID
        let alreadyMounted = skill.mountedTargets.contains(targetID)

        if !alreadyMounted {
            if case .conflict(let reason) = skill.mountHealthByTargetID[targetID] {
                pendingConflictAlert = MountConflictAlert(
                    id: UUID(),
                    skillID: skillID,
                    targetID: targetID,
                    targetName: targetName,
                    reason: reason
                )
                return
            }
            if let other = manifest.skills.values.first(where: { other in
                other.id != skillID
                    && other.nativeName == skill.nativeName
                    && other.mountedTargets.contains(targetID)
            }) {
                pendingConflictAlert = MountConflictAlert(
                    id: UUID(),
                    skillID: skillID,
                    targetID: targetID,
                    targetName: targetName,
                    reason: "同一目标已挂载同名 Skill「\(other.folderName)」"
                )
                return
            }
        }

        if vaultService != nil {
            toggleMountOnDisk(skillID: skillID, targetID: targetID, targetName: targetName, alreadyMounted: alreadyMounted)
            return
        }

        guard var skill = manifest.skills[skillID] else { return }
        if alreadyMounted {
            if skill.mountHealthByTargetID[targetID] == .drifted {
                pendingDriftedUnmount = DriftedUnmountAlert(
                    id: UUID(),
                    skillID: skillID,
                    targetID: targetID,
                    targetName: targetName,
                    reason: "该目标目录内容已与中心库不一致，直接卸载可能丢失本地修改。"
                )
                return
            }
            skill.mountedTargets.removeAll { $0 == targetID }
            skill.mountHealthByTargetID[targetID] = .unmounted
            skill.updatedAt = Date()
            manifest.skills[skillID] = skill
            showToast("已从 \(targetName) 卸载")
            return
        }

        skill.mountedTargets.append(targetID)
        skill.mountedTargets.sort()
        skill.mountHealthByTargetID[targetID] = .synced
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        showToast("已复制到 \(targetName)")
    }

    func confirmTrashAndUnmount(skillID: String, targetID: String) {
        pendingDriftedUnmount = nil
        let targetName = manifest.scanTargets.first { $0.id == targetID }?.name ?? targetID
        if let vaultService {
            suppressWatcherEvents()
            do {
                try vaultService.unmount(skillID: skillID, from: targetID, trashIfDrifted: true, in: &manifest)
                refreshTrashItems()
                showToast("已将 \(targetName) 副本移入废纸篓并卸载")
                scanFromDisk(presentSheetIfDiscoveriesFound: false)
            } catch {
                pendingErrorMessage = error.localizedDescription
            }
            return
        }

        guard var skill = manifest.skills[skillID] else { return }
        skill.mountedTargets.removeAll { $0 == targetID }
        skill.mountHealthByTargetID[targetID] = .unmounted
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        showToast("已从 \(targetName) 卸载（内存态）")
    }

    func pushVaultToTarget(skillID: String, targetID: String) {
        let targetName = manifest.scanTargets.first { $0.id == targetID }?.name ?? targetID
        if let vaultService {
            suppressWatcherEvents()
            do {
                try vaultService.pushToTarget(skillID: skillID, to: targetID, in: &manifest)
                closeConflictDiff()
                refreshTrashItems()
                showToast("已用中心库覆盖 \(targetName)（旧副本已移入废纸篓）")
                scanFromDisk(presentSheetIfDiscoveriesFound: false)
            } catch let error as SkillServiceError {
                if !presentConflict(error, skillID: skillID, targetID: targetID, targetName: targetName) {
                    pendingErrorMessage = error.localizedDescription
                }
            } catch {
                pendingErrorMessage = error.localizedDescription
            }
            return
        }

        guard var skill = manifest.skills[skillID] else { return }
        if !skill.mountedTargets.contains(targetID) {
            skill.mountedTargets.append(targetID)
            skill.mountedTargets.sort()
        }
        skill.mountHealthByTargetID[targetID] = .synced
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        closeConflictDiff()
        showToast("已用中心库覆盖 \(targetName)（内存态）")
    }

    func pullTargetToVault(skillID: String, targetID: String) {
        let targetName = manifest.scanTargets.first { $0.id == targetID }?.name ?? targetID
        if let vaultService {
            suppressWatcherEvents()
            do {
                try vaultService.pullFromTarget(skillID: skillID, from: targetID, in: &manifest)
                closeConflictDiff()
                refreshTrashItems()
                showToast("已用 \(targetName) 覆盖中心库（旧版本已移入废纸篓）")
                scanFromDisk(presentSheetIfDiscoveriesFound: false)
            } catch {
                pendingErrorMessage = error.localizedDescription
            }
            return
        }

        guard var skill = manifest.skills[skillID] else { return }
        if !skill.mountedTargets.contains(targetID) {
            skill.mountedTargets.append(targetID)
            skill.mountedTargets.sort()
        }
        skill.mountHealthByTargetID[targetID] = .synced
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        closeConflictDiff()
        showToast("已用 \(targetName) 覆盖中心库（内存态）")
    }

    func convertAllLegacySymlinksToRealDirectories() {
        guard !isConvertingLegacySymlinks else { return }

        if let service = vaultService {
            suppressWatcherEvents()
            isConvertingLegacySymlinks = true
            let snapshot = manifest
            let vaultSession = vaultSessionGeneration
            Task { @MainActor in
                let outcome: Result<(ScanResult, Int, [String]), Error>
                do {
                    let value = try await Task.detached(priority: .userInitiated) {
                        var working = snapshot
                        let result = service.convertLegacySymlinksToRealDirectories(in: &working)
                        let scanned = try service.scannerService.scan(manifest: working)
                        return (scanned, result.convertedCount, result.failures)
                    }.value
                    outcome = .success(value)
                } catch {
                    outcome = .failure(error)
                }
                guard !Task.isCancelled, vaultSession == self.vaultSessionGeneration else {
                    if vaultSession == self.vaultSessionGeneration {
                        self.isConvertingLegacySymlinks = false
                    }
                    return
                }
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    switch outcome {
                    case .success(let (scanned, convertedCount, failures)):
                        self.manifest = self.mergeDiskScanManifest(scanned.manifest, snapshot: snapshot)
                        self.persistManifestIfLive()
                        self.discoveries = scanned.discoveries
                        self.listRevision += 1
                        self.reconcileSelection()
                        self.suppressWatcherEvents()
                        self.refreshTrashItems()
                        if failures.isEmpty {
                            self.showToast(
                                convertedCount > 0
                                    ? "已将 \(convertedCount) 处遗留软链转为真实目录"
                                    : "没有需要转换的遗留软链"
                            )
                        } else {
                            self.pendingErrorMessage = failures.joined(separator: "\n")
                            self.showToast("已转换 \(convertedCount) 处，另有 \(failures.count) 处失败")
                        }
                    case .failure(let error):
                        if !(error is CancellationError) {
                            self.pendingErrorMessage = error.localizedDescription
                        }
                    }
                    self.isConvertingLegacySymlinks = false
                }
            }
            return
        }

        var converted = 0
        for (skillID, var skill) in manifest.skills {
            var changed = false
            for (targetID, health) in skill.mountHealthByTargetID {
                if case .conflict(let reason) = health, reason.contains("软链") {
                    if !skill.mountedTargets.contains(targetID) {
                        skill.mountedTargets.append(targetID)
                        skill.mountedTargets.sort()
                    }
                    skill.mountHealthByTargetID[targetID] = .synced
                    converted += 1
                    changed = true
                }
            }
            if changed {
                skill.updatedAt = Date()
                manifest.skills[skillID] = skill
            }
        }
        showToast(converted > 0 ? "已转换 \(converted) 处遗留软链（内存态）" : "没有需要转换的遗留软链")
    }

    func recordRecentlyAddedSkills(_ newSkillIDs: [String]) {
        let valid = newSkillIDs.filter { manifest.skills[$0] != nil }
        guard !valid.isEmpty else { return }
        var combined = recentlyAddedSkillIDs.filter { manifest.skills[$0] != nil }
        for id in valid where !combined.contains(id) {
            combined.append(id)
        }
        recentlyAddedSkillIDs = combined
    }

    func clearRecentlyAddedSkillIDs() {
        recentlyAddedSkillIDs = []
    }

    func openIncrementalSummaryPrompt(for skillIDs: [String]? = nil) {
        if let skillIDs {
            recentlyAddedSkillIDs = skillIDs.filter { manifest.skills[$0] != nil }
        }
        preferredPromptMode = .incrementalSummarizeAndAssign
        isPresentingBatchSummarySheet = true
    }

    func profilesContaining(skillID: String) -> [SkillProfile] {
        manifest.profiles.filter { $0.skillIDs.contains(skillID) }
    }

    var unorganizedSkillIDs: [String] {
        let assigned = Set(manifest.profiles.flatMap(\.skillIDs))
        return allSkillsSorted.compactMap { skill in
            let manual = skill.userSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let ai = skill.aiSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let missingSummary = manual.isEmpty && ai.isEmpty
            let unassigned = !assigned.contains(skill.id)
            return (missingSummary || unassigned) ? skill.id : nil
        }
    }

    func requestDeleteSkill(skillID: String) {
        do {
            if let vaultService {
                pendingDeleteSkillPlan = try vaultService.planDeleteSkill(skillID: skillID, in: manifest)
            } else {
                pendingDeleteSkillPlan = try VaultService.buildDeleteSkillPlan(skillID: skillID, in: manifest)
            }
        } catch {
            pendingErrorMessage = error.localizedDescription
        }
    }

    func confirmDeleteSkill(skillID: String, trashDriftedTargets: Bool = false) {
        pendingDeleteSkillPlan = nil
        guard let skill = manifest.skills[skillID] else { return }
        let folderName = skill.folderName

        if let vaultService {
            guard !isDeletingSkill else { return }
            isDeletingSkill = true
            suppressWatcherEvents()
            defer { isDeletingSkill = false }
            do {
                let outcome = try vaultService.deleteSkill(
                    skillID: skillID,
                    unmountTargets: true,
                    trashDriftedTargets: trashDriftedTargets,
                    in: &manifest
                )
                recentlyAddedSkillIDs.removeAll { $0 == skillID }
                listRevision += 1
                reconcileSelection()
                refreshTrashItems()
                suppressWatcherEvents()
                showToast(deleteToastMessage(folderName: folderName, prune: outcome.profilePrune))
            } catch let error as SkillServiceError {
                if case .directoryDrifted = error {
                    pendingErrorMessage = "目标目录存在未同步的本地修改，请先对比差异，或确认将其一并移入废纸篓后再删除。"
                } else {
                    pendingErrorMessage = error.localizedDescription
                }
            } catch {
                pendingErrorMessage = error.localizedDescription
            }
            return
        }

        manifest.skills.removeValue(forKey: skillID)
        let prune = VaultService.pruneMissingSkillsFromProfiles(removedSkillIDs: [skillID], in: &manifest)
        recentlyAddedSkillIDs.removeAll { $0 == skillID }
        listRevision += 1
        reconcileSelection()
        showToast(deleteToastMessage(folderName: folderName, prune: prune) + "（内存态）")
    }

    func toggleSkillProfileMembership(skillID: String, profileID: String) {
        guard let profile = manifest.profiles.first(where: { $0.id == profileID }) else { return }
        let alreadyMember = profile.skillIDs.contains(skillID)
        updateSkillProfileMembership(
            skillID: skillID,
            addToProfiles: alreadyMember ? [] : [profile.id],
            removeFromProfiles: alreadyMember ? [profile.id] : []
        )
    }

    func addSkill(_ skillID: String, toProfileNamed rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        updateSkillProfileMembership(skillID: skillID, addToProfiles: [name], removeFromProfiles: [])
    }

    func updateSkillProfileMembership(
        skillID: String,
        addToProfiles: [String],
        removeFromProfiles: [String]
    ) {
        do {
            let outcome: ProfileMembershipOutcome
            if let vaultService {
                suppressWatcherEvents()
                outcome = try vaultService.updateProfileMemberships(
                    skillID: skillID,
                    addToProfiles: addToProfiles,
                    removeFromProfiles: removeFromProfiles,
                    in: &manifest
                )
                suppressWatcherEvents()
            } else {
                outcome = try VaultService.applyProfileMembershipUpdate(
                    skillID: skillID,
                    addToProfiles: addToProfiles,
                    removeFromProfiles: removeFromProfiles,
                    in: &manifest
                )
            }
            reconcileSelection()
            if !outcome.removedEmptyProfileNames.isEmpty {
                showToast("已移出并自动清理空场景「\(outcome.removedEmptyProfileNames.joined(separator: "、"))」")
            } else if !outcome.createdProfileNames.isEmpty {
                showToast("已新建场景「\(outcome.createdProfileNames.joined(separator: "、"))」并加入")
            } else if !outcome.addedProfileNames.isEmpty {
                showToast("已加入场景「\(outcome.addedProfileNames.joined(separator: "、"))」")
            } else if !outcome.removedProfileNames.isEmpty {
                showToast("已从场景「\(outcome.removedProfileNames.joined(separator: "、"))」移出")
            }
        } catch {
            pendingErrorMessage = error.localizedDescription
        }
    }

    func importLocalSkillDirectory(from directoryURL: URL) {
        guard let vaultService else {
            showToast("导入本地 Skill 仅在真实模式下可用")
            return
        }
        suppressWatcherEvents()
        do {
            let imported = try vaultService.importSkill(from: directoryURL, in: &manifest)
            selectedFilter = .all
            selectedSkillID = imported.id
            recordRecentlyAddedSkills([imported.id])
            listRevision += 1
            suppressWatcherEvents()
            showToast("已导入「\(imported.folderName)」，可一键补简介并归入场景")
        } catch {
            pendingErrorMessage = error.localizedDescription
        }
    }

    private func deleteToastMessage(folderName: String, prune: ProfilePruneOutcome) -> String {
        var parts: [String] = ["已将「\(folderName)」移入废纸篓"]
        if !prune.removedEmptyProfileNames.isEmpty {
            parts.append("自动删除 \(prune.removedEmptyProfileNames.count) 个空场景")
        } else if !prune.updatedProfileNames.isEmpty {
            parts.append("已同步更新 \(prune.updatedProfileNames.count) 个场景")
        }
        return parts.joined(separator: "，")
    }

    func removeAllMounts(skillID: String) {
        pendingRemoveMountsSkillID = nil
        guard let skill = manifest.skills[skillID] else { return }
        let previous = skill.mountedTargets
        guard !previous.isEmpty else {
            showToast("没有可卸载的目标副本")
            return
        }

        if let vaultService {
            suppressWatcherEvents()
            var failures: [String] = []
            var removedCount = 0
            for targetID in previous {
                do {
                    try vaultService.unmount(skillID: skillID, from: targetID, in: &manifest)
                    removedCount += 1
                } catch {
                    failures.append(error.localizedDescription)
                }
            }
            if failures.isEmpty {
                showToast("已卸载 \(removedCount) 处目标副本")
            } else {
                pendingErrorMessage = failures.joined(separator: "\n")
                showToast("部分漂移副本未卸载，请先对比差异")
            }
            return
        }

        guard var skill = manifest.skills[skillID] else { return }
        for targetID in previous {
            skill.mountHealthByTargetID[targetID] = .unmounted
        }
        skill.mountedTargets = []
        skill.updatedAt = Date()
        manifest.skills[skillID] = skill
        showToast("已卸载所有目标副本（内存态）")
    }

    func applySelectedDiscoveries() {
        let selected = discoveries.filter(\.isSelected)
        guard !selected.isEmpty else {
            showToast("请先选择要纳管的 Skill")
            return
        }

        if let service = vaultService {
            guard !isAdopting else { return }
            suppressWatcherEvents()
            scanGeneration += 1
            let generation = scanGeneration
            let vaultSession = vaultSessionGeneration
            isAdopting = true
            isScanning = true
            let snapshot = manifest
            let selectedCopy = selected
            scanTask?.cancel()
            scanTask = Task { @MainActor in
                let outcome: Result<(ScanResult, [String]), Error>
                do {
                    let result = try await Task.detached(priority: .userInitiated) {
                        var working = snapshot
                        var failures: [String] = []
                        for discovery in selectedCopy {
                            do {
                                try service.adopt(discovery, in: &working)
                            } catch {
                                failures.append(error.localizedDescription)
                            }
                        }
                        let scanned = try service.scannerService.scan(manifest: working)
                        return (scanned, failures)
                    }.value
                    outcome = .success(result)
                } catch {
                    outcome = .failure(error)
                }
                guard !Task.isCancelled,
                      generation == self.scanGeneration,
                      vaultSession == self.vaultSessionGeneration else { return }
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    switch outcome {
                    case .success(let (scanned, failures)):
                        let previousSkillIDs = Set(snapshot.skills.keys)
                        self.manifest = self.mergeDiskScanManifest(scanned.manifest, snapshot: snapshot)
                        self.persistManifestIfLive()
                        self.discoveries = scanned.discoveries
                        let newlyAdded = Set(self.manifest.skills.keys)
                            .subtracting(previousSkillIDs)
                            .sorted()
                        self.recordRecentlyAddedSkills(newlyAdded)
                        self.listRevision += 1
                        self.reconcileSelection()
                        self.suppressWatcherEvents()
                        self.refreshWatcherPathsIfNeeded()
                        self.refreshTrashItems()
                        if failures.isEmpty {
                            if newlyAdded.isEmpty {
                                self.showToast("已完成纳管")
                            } else {
                                self.showToast("已纳管 \(newlyAdded.count) 个新 Skill，可点击上方补简介并归入场景")
                            }
                        } else {
                            self.pendingErrorMessage = failures.joined(separator: "\n")
                            self.showToast("部分 Skill 未能纳管")
                        }
                    case .failure(let error):
                        if !(error is CancellationError) {
                            self.pendingErrorMessage = error.localizedDescription
                        }
                    }
                    self.isAdopting = false
                    self.isScanning = false
                }
            }
            return
        }

        var remaining: [DiscoveredSkill] = []
        let previousSkillIDs = Set(manifest.skills.keys)
        for discovery in discoveries {
            guard discovery.isSelected else {
                remaining.append(discovery)
                continue
            }
            switch discovery.resolution {
            case .skip:
                remaining.append(discovery)
            case .adopt:
                if !ingest(discovery, folderName: discovery.folderName, attachSourceTarget: true) {
                    remaining.append(discovery)
                }
            case .renameCoexist(let newName):
                if !ingest(discovery, folderName: newName, attachSourceTarget: false) {
                    remaining.append(discovery)
                }
            case .mergeDeduplicate:
                guard let existingID = existingSkillID(for: discovery.conflict),
                      manifest.skills[existingID] != nil else {
                    remaining.append(discovery)
                    break
                }
                mergeMount(existingSkillID: existingID, sourceTargetID: discovery.sourceTargetID)
            case .overwriteVault:
                guard let existingID = existingSkillID(for: discovery.conflict),
                      manifest.skills[existingID] != nil else {
                    remaining.append(discovery)
                    break
                }
                overwriteSkill(existingSkillID: existingID, with: discovery)
            case .pushVaultToTarget:
                guard let existingID = existingSkillID(for: discovery.conflict),
                      manifest.skills[existingID] != nil else {
                    remaining.append(discovery)
                    break
                }
                mergeMount(existingSkillID: existingID, sourceTargetID: discovery.sourceTargetID)
            }
        }
        discoveries = remaining
        let newlyAdded = Set(manifest.skills.keys)
            .subtracting(previousSkillIDs)
            .sorted()
        recordRecentlyAddedSkills(newlyAdded)
        if let selectedDiscoveryID, !discoveries.contains(where: { $0.id == selectedDiscoveryID }) {
            self.selectedDiscoveryID = filteredDiscoveries.first?.id
        }
        showToast("已在内存中完成纳管")
    }

    func triggerMockScan() {
        if isLiveMode {
            scanFromDisk(presentSheetIfDiscoveriesFound: true)
            return
        }
        isPresentingScanSheet = true
        isScanning = true
        scanTask?.cancel()
        scanTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 600_000_000)
            } catch {
                return
            }
            isScanning = false
        }
    }

    func scanFromDisk(presentSheetIfDiscoveriesFound: Bool = false) {
        guard let service = vaultService else {
            if presentSheetIfDiscoveriesFound {
                triggerMockScan()
            }
            return
        }
        suppressWatcherEvents()
        scanGeneration += 1
        let generation = scanGeneration
        let vaultSession = vaultSessionGeneration
        isScanning = true
        let snapshot = manifest
        scanTask?.cancel()
        scanTask = Task { @MainActor in
            let outcome: Result<ScanResult, Error>
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    try service.scannerService.scan(manifest: snapshot)
                }.value
                outcome = .success(value)
            } catch {
                outcome = .failure(error)
            }
            guard !Task.isCancelled,
                  generation == self.scanGeneration,
                  vaultSession == self.vaultSessionGeneration else { return }
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                switch outcome {
                case .success(let result):
                    self.manifest = self.mergeDiskScanManifest(result.manifest, snapshot: snapshot)
                    self.persistManifestIfLive()
                    self.discoveries = result.discoveries
                    self.listRevision += 1
                    self.reconcileSelection()
                    if presentSheetIfDiscoveriesFound, !self.discoveries.isEmpty {
                        self.isPresentingScanSheet = true
                    }
                    self.suppressWatcherEvents()
                    self.refreshWatcherPathsIfNeeded()
                case .failure(let error):
                    if !(error is CancellationError) {
                        self.pendingErrorMessage = error.localizedDescription
                    }
                }
                self.isScanning = false
            }
        }
    }

    func updateVaultRootPath(_ newPath: String, userDefaults: UserDefaults? = nil) {
        let trimmed = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        vaultSessionGeneration += 1
        scanGeneration += 1
        scanTask?.cancel()
        scanTask = nil
        watchDebounceTask?.cancel()
        watchDebounceTask = nil
        hasPendingWatchRescan = false
        manifestReloadDebounceTask?.cancel()
        manifestReloadDebounceTask = nil
        hasPendingManifestReload = false
        closeConflictDiff()
        profileEditorContext = nil
        pendingProfileApplyID = nil
        isApplyingProfile = false
        isScanning = false
        isAdopting = false
        pendingConflictAlert = nil
        pendingDriftedUnmount = nil
        pendingRemoveMountsSkillID = nil

        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        let service = VaultService(vaultRootURL: url)
        (userDefaults ?? self.userDefaults).set(trimmed, forKey: Self.vaultRootDefaultsKey)
        vaultRootPath = trimmed
        vaultService = service
        do {
            try service.ensureVaultDirectory()
            manifest = try service.loadManifest()
            pendingErrorMessage = nil
        } catch {
            manifest = VaultManifest.defaultEmpty()
            pendingErrorMessage = error.localizedDescription
        }
        discoveries = []
        selectedSkillID = nil
        selectedDiscoveryID = nil
        refreshTrashItems()
        refreshWatcherPathsIfNeeded()
        scanFromDisk(presentSheetIfDiscoveriesFound: false)
    }

    func addScanRoot(path: String, maxDepth: Int = 3) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let standardized = (expanded as NSString).standardizingPath
        let id = SkillHashing.stableTargetID(prefix: "root", expandedPath: standardized)
        guard !manifest.scanRoots.contains(where: { $0.id == id }) else {
            showToast("扫描目录已存在")
            return
        }
        manifest.scanRoots.append(
            ScanRoot(id: id, path: trimmed, maxDepth: max(0, maxDepth))
        )
        persistManifestIfLive()
    }

    func updateScanRootDepth(id: String, maxDepth: Int) {
        guard let index = manifest.scanRoots.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(0, maxDepth)
        guard manifest.scanRoots[index].maxDepth != clamped else { return }
        manifest.scanRoots[index].maxDepth = clamped
        persistManifestIfLive()
    }

    func removeScanRoot(id: String) {
        let before = manifest.scanRoots.count
        manifest.scanRoots.removeAll { $0.id == id }
        guard manifest.scanRoots.count != before else { return }
        persistManifestIfLive()
    }

    private static let knownGlobalTargetCandidates: [(id: String, name: String, path: String)] = [
        ("claude-global", "Claude Code (Global)", "~/.claude/skills"),
        ("gemini-global", "Gemini CLI (Global)", "~/.gemini/skills"),
        ("cursor-global", "Cursor (Global)", "~/.cursor/skills"),
        ("codex-global", "Codex (Global)", "~/.codex/skills"),
        ("gemini-config-global", "Antigravity (Global)", "~/.gemini/config/skills"),
        ("agents-global", "Agents (Global)", "~/.agents/skills"),
        ("grok-global", "Grok (Global)", "~/.grok/skills"),
    ]

    @discardableResult
    func discoverAdditionalGlobalTargets(includeDismissed: Bool = false) -> Int {
        guard isLiveMode else { return 0 }
        var dismissed = dismissedGlobalTargetIDs()
        if includeDismissed {
            dismissed.removeAll()
            saveDismissedGlobalTargetIDs(dismissed)
        }

        var added = 0
        var changed = false

        for index in manifest.scanTargets.indices {
            if manifest.scanTargets[index].id == "gemini-config-global",
               manifest.scanTargets[index].name == "Gemini Config (Global)" {
                manifest.scanTargets[index].name = "Antigravity (Global)"
                changed = true
            }
        }

        let knownIDs = Set(Self.knownGlobalTargetCandidates.map(\.id))
        let referencedByProfiles = Set(manifest.profiles.map(\.targetID))
        let referencedByMounts = Set(manifest.skills.values.flatMap(\.mountedTargets))
        let beforeCount = manifest.scanTargets.count
        manifest.scanTargets.removeAll { target in
            guard target.type == .global, knownIDs.contains(target.id) else {
                return false
            }
            if referencedByProfiles.contains(target.id) || referencedByMounts.contains(target.id) {
                return false
            }
            return !LStatEntry.isExistingDirectoryFollowing(target.expandedURL)
        }
        if manifest.scanTargets.count != beforeCount {
            changed = true
            if case .target(let selected) = selectedFilter,
               !manifest.scanTargets.contains(where: { $0.id == selected }) {
                selectedFilter = .all
            }
        }

        for item in Self.knownGlobalTargetCandidates {
            if dismissed.contains(item.id) {
                continue
            }
            let expanded = (item.path as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            guard LStatEntry.isExistingDirectoryFollowing(url) else {
                continue
            }
            let standardized = url.standardizedFileURL.path
            let exists = manifest.scanTargets.contains { target in
                target.id == item.id || target.expandedURL.standardizedFileURL.path == standardized
            }
            guard !exists else { continue }
            manifest.scanTargets.append(
                MountTarget(
                    id: item.id,
                    name: item.name,
                    path: item.path,
                    type: .global
                )
            )
            added += 1
            changed = true
        }

        if changed {
            persistManifestIfLive()
            refreshWatcherPathsIfNeeded()
        }
        return added
    }

    func targetDirectoryExists(for target: MountTarget) -> Bool {
        guard isLiveMode else { return true }
        return LStatEntry.isExistingDirectoryFollowing(target.expandedURL)
    }

    private func dismissedGlobalTargetIDs() -> Set<String> {
        Set(userDefaults.stringArray(forKey: Self.dismissedGlobalTargetIDsDefaultsKey) ?? [])
    }

    private func saveDismissedGlobalTargetIDs(_ ids: Set<String>) {
        userDefaults.set(Array(ids).sorted(), forKey: Self.dismissedGlobalTargetIDsDefaultsKey)
    }

    func addCustomGlobalTarget(name: String, path: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedPath.isEmpty else { return }
        let expanded = (trimmedPath as NSString).expandingTildeInPath
        let standardized = (expanded as NSString).standardizingPath
        let id = SkillHashing.stableTargetID(prefix: "global", expandedPath: standardized)
        let expandedURL = URL(fileURLWithPath: standardized, isDirectory: true).standardizedFileURL.path
        let duplicate = manifest.scanTargets.contains { target in
            target.id == id || target.expandedURL.standardizedFileURL.path == expandedURL
        }
        guard !duplicate else {
            showToast("挂载目标已存在")
            return
        }
        manifest.scanTargets.append(
            MountTarget(
                id: id,
                name: trimmedName,
                path: trimmedPath,
                type: .global
            )
        )
        persistManifestIfLive()
        refreshWatcherPathsIfNeeded()
    }

    func removeTarget(id: String) {
        let before = manifest.scanTargets.count
        manifest.scanTargets.removeAll { $0.id == id }
        guard manifest.scanTargets.count != before else { return }
        if Self.knownGlobalTargetCandidates.contains(where: { $0.id == id }) {
            var dismissed = dismissedGlobalTargetIDs()
            dismissed.insert(id)
            saveDismissedGlobalTargetIDs(dismissed)
        }
        if case .target(let selected) = selectedFilter, selected == id {
            selectedFilter = .all
        }
        persistManifestIfLive()
        refreshWatcherPathsIfNeeded()
    }

    func removeLocalProject(id: String) {
        let targetName = manifest.scanTargets.first(where: { $0.id == id })?.name
        removeTarget(id: id)
        if let targetName {
            showToast("已移除本地项目「\(targetName)」")
        }
    }

    func revealTargetInFinder(id: String) {
        guard let target = manifest.scanTargets.first(where: { $0.id == id }) else { return }
        guard isLiveMode else {
            showToast("内存态无法打开 Finder")
            return
        }
        let url = target.expandedURL
        guard LStatEntry.isExistingDirectoryFollowing(url) else {
            showToast("目标目录尚不存在")
            return
        }
        if !NSWorkspace.shared.open(url) {
            showToast("无法在 Finder 中打开目录")
        }
    }

    func beginAddingLocalProject(at directoryURL: URL) {
        let standardizedURL = directoryURL.standardizedFileURL
        if let vaultService {
            guard LStatEntry.isExistingDirectoryFollowing(standardizedURL) else {
                showToast("所选目录不存在")
                return
            }
            if vaultService.isInsideVaultDirectory(standardizedURL) {
                showToast(LocalProjectDirectoryError.insideVault.localizedDescription)
                return
            }
            let detected = vaultService.detectLocalProjectSkillDirectories(at: standardizedURL)
            if !detected.isEmpty {
                addDetectedLocalProjectTargets(detected)
                return
            }
        }
        pendingLocalProjectSetup = PendingLocalProjectSetup(projectURL: standardizedURL)
    }

    @discardableResult
    func confirmAddingLocalProject(
        projectURL: URL,
        relativePath: String,
        toolLabel: String?
    ) -> Bool {
        let standardizedProject = projectURL.standardizedFileURL
        let createdURL: URL
        if let vaultService {
            do {
                createdURL = try vaultService.createLocalProjectSkillDirectory(
                    under: standardizedProject,
                    relativePath: relativePath
                )
            } catch {
                pendingErrorMessage = error.localizedDescription
                return false
            }
        } else {
            let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else {
                pendingErrorMessage = LocalProjectDirectoryError.invalidRelativePath.localizedDescription
                return false
            }
            var url = standardizedProject
            for part in trimmed.split(separator: "/").map(String.init) where !part.isEmpty {
                if part == "." || part == ".." {
                    pendingErrorMessage = LocalProjectDirectoryError.invalidRelativePath.localizedDescription
                    return false
                }
                url = url.appendingPathComponent(part, isDirectory: true)
            }
            createdURL = url.standardizedFileURL
        }

        pendingLocalProjectSetup = nil
        let target = DetectedLocalProjectTarget(
            projectName: standardizedProject.lastPathComponent,
            toolLabel: toolLabel,
            relativePath: relativePath,
            directoryURL: createdURL
        )
        addDetectedLocalProjectTargets([target])
        return true
    }

    private func addDetectedLocalProjectTargets(_ detected: [DetectedLocalProjectTarget]) {
        let hasMultipleInBatch = detected.count > 1
        var addedTargets: [MountTarget] = []
        var existingMatchID: String?

        for item in detected {
            let standardizedPath = item.directoryURL.standardizedFileURL.path
            let id = SkillHashing.stableTargetID(prefix: "project", expandedPath: standardizedPath)
            if let existing = manifest.scanTargets.first(where: { target in
                target.id == id || target.expandedURL.standardizedFileURL.path == standardizedPath
            }) {
                if existingMatchID == nil {
                    existingMatchID = existing.id
                }
                continue
            }

            let hasSameProjectNameAlready = manifest.scanTargets.contains { target in
                target.type == .project
                    && (target.name == item.projectName || target.name.hasPrefix("\(item.projectName) ("))
            }
            let displayName: String
            if (hasMultipleInBatch || hasSameProjectNameAlready), let toolLabel = item.toolLabel, !toolLabel.isEmpty {
                displayName = "\(item.projectName) (\(toolLabel))"
            } else {
                displayName = item.projectName
            }

            let newTarget = MountTarget(
                id: id,
                name: displayName,
                path: standardizedPath,
                type: .project
            )
            manifest.scanTargets.append(newTarget)
            addedTargets.append(newTarget)
        }

        if let firstAdded = addedTargets.first {
            selectedFilter = .target(firstAdded.id)
            persistManifestIfLive()
            refreshWatcherPathsIfNeeded()
            if addedTargets.count == 1 {
                showToast("已添加本地项目「\(firstAdded.name)」")
            } else {
                showToast("已添加 \(addedTargets.count) 个本地项目目录")
            }
            if isLiveMode {
                scanFromDisk(presentSheetIfDiscoveriesFound: true)
            }
        } else if let existingMatchID {
            selectedFilter = .target(existingMatchID)
            showToast("该本地项目已在列表中")
            if isLiveMode {
                scanFromDisk(presentSheetIfDiscoveriesFound: true)
            }
        }
    }

    func revealInFinder(skillID: String) {
        guard isLiveMode, let url = skillDirectoryURL(for: skillID) else {
            showToast("将在 M4 接入 Finder 打开")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openInEditor(skillID: String) {
        guard isLiveMode, let url = skillMarkdownURL(for: skillID) else {
            showToast("将在 M4 接入编辑器打开")
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openVaultInFinder() {
        guard isLiveMode else {
            showToast("将在 M4 接入 Finder 打开")
            return
        }
        NSWorkspace.shared.open(vaultDirectoryURL)
    }

    func openTrashInFinder() {
        guard isLiveMode else {
            showToast("将在 M4 接入 Finder 打开")
            return
        }
        guard LStatEntry.isExistingDirectoryFollowing(trashDirectoryURL) else {
            showToast("废纸篓目前为空，尚未生成目录")
            return
        }
        if !NSWorkspace.shared.open(trashDirectoryURL) {
            showToast("无法在 Finder 中打开废纸篓")
        }
    }

    func openConflictDiff(for discoveryID: UUID) {
        guard let discovery = discoveries.first(where: { $0.id == discoveryID }) else { return }
        conflictDiffGeneration += 1
        let generation = conflictDiffGeneration
        activeConflictDiffContext = .discovery(discoveryID)
        activeConflictDiff = nil
        activeConflictDiffError = nil
        guard let service = vaultService else {
            let existingID = existingSkillID(for: discovery.conflict)
            let existing = existingID.flatMap { manifest.skills[$0] }
            activeConflictDiff = SkillDiffService.mockDiff(for: discovery, existingSkill: existing)
            isLoadingConflictDiff = false
            return
        }
        let folderName = discovery.folderName
        let vaultURL = conflictVaultURL(for: discovery, vaultRoot: service.vaultRootURL)
        let incomingURL = conflictIncomingURL(for: discovery)
        loadDirectoryDiffAsync(
            generation: generation,
            vaultURL: vaultURL,
            incomingURL: incomingURL,
            folderName: folderName
        )
    }

    func openMountedDriftDiff(skillID: String, targetID: String) {
        guard let skill = manifest.skills[skillID],
              let target = manifest.scanTargets.first(where: { $0.id == targetID }) else { return }
        conflictDiffGeneration += 1
        let generation = conflictDiffGeneration
        activeConflictDiffContext = .mountedDrift(skillID: skillID, targetID: targetID, targetName: target.name)
        activeConflictDiff = nil
        activeConflictDiffError = nil
        guard let service = vaultService else {
            let mockDiscovery = DiscoveredSkill(
                id: UUID(),
                folderName: skill.folderName,
                discoveredPath: target.expandedURL.appendingPathComponent(skill.folderName, isDirectory: true).path,
                sourceTargetID: targetID,
                nativeName: skill.nativeName,
                nativeDescription: skill.nativeDescription + "\n（目标目录已修改）",
                directoryContentHash: "",
                estimatedTokens: skill.estimatedTokens + 40,
                conflict: .contentDiffers(existingSkillID: skill.id),
                resolution: .skip,
                isSelected: false
            )
            activeConflictDiff = SkillDiffService.mockDiff(for: mockDiscovery, existingSkill: skill)
            isLoadingConflictDiff = false
            return
        }
        let vaultURL = service.vaultRootURL.appendingPathComponent(skill.folderName, isDirectory: true)
        let targetURL = target.expandedURL.appendingPathComponent(skill.folderName, isDirectory: true)
        loadDirectoryDiffAsync(
            generation: generation,
            vaultURL: vaultURL,
            incomingURL: targetURL,
            folderName: skill.folderName
        )
    }

    private func loadDirectoryDiffAsync(
        generation: Int,
        vaultURL: URL,
        incomingURL: URL,
        folderName: String
    ) {
        isLoadingConflictDiff = true
        Task { @MainActor in
            let outcome: Result<SkillDirectoryDiff, Error>
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    try SkillDiffService.compareDirectories(
                        vaultURL: vaultURL,
                        incomingURL: incomingURL,
                        folderName: folderName
                    )
                }.value
                outcome = .success(value)
            } catch {
                outcome = .failure(error)
            }
            guard generation == self.conflictDiffGeneration else { return }
            self.isLoadingConflictDiff = false
            switch outcome {
            case .success(let diff):
                self.activeConflictDiff = diff
                self.activeConflictDiffError = nil
            case .failure(let error):
                self.activeConflictDiff = nil
                self.activeConflictDiffError = error.localizedDescription
            }
        }
    }

    func closeConflictDiff() {
        conflictDiffGeneration += 1
        activeConflictDiffContext = nil
        activeConflictDiff = nil
        activeConflictDiffError = nil
        isLoadingConflictDiff = false
    }

    func applyConflictDecision(_ resolution: ConflictResolution, for discoveryID: UUID) {
        if let index = discoveries.firstIndex(where: { $0.id == discoveryID }) {
            discoveries[index].resolution = resolution
            if case .skip = resolution {
                discoveries[index].isSelected = false
            } else {
                discoveries[index].isSelected = true
            }
        }
        closeConflictDiff()
    }

    func desiredWatchedPaths() -> [String] {
        var raw = [canonicalWatchPath(vaultDirectoryURL.path)]
        for target in manifest.scanTargets {
            let path = canonicalWatchPath(target.expandedURL.path)
            var isDirectory = ObjCBool(false)
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                raw.append(path)
            }
        }
        var seen = Set<String>()
        var result: [String] = []
        for path in raw.sorted() where !path.isEmpty && path != "." {
            if seen.insert(path).inserted {
                result.append(path)
            }
        }
        return result
    }

    func startFileWatcherIfNeeded() {
        guard isFileWatcherEnabled else {
            stopFileWatcher()
            return
        }
        watcherSessionStarted = true
        installWatcher()
    }

    func stopFileWatcher() {
        watcherSessionStarted = false
        watchDebounceTask?.cancel()
        watchDebounceTask = nil
        hasPendingWatchRescan = false
        manifestReloadDebounceTask?.cancel()
        manifestReloadDebounceTask = nil
        hasPendingManifestReload = false
        fileWatcher.stop()
        syncWatcherStatus()
    }

    func setFileWatcherEnabled(_ enabled: Bool) {
        isFileWatcherEnabled = enabled
        userDefaults.set(enabled, forKey: Self.fileWatcherEnabledDefaultsKey)
        if enabled {
            watcherSessionStarted = true
            installWatcher()
        } else {
            stopFileWatcher()
        }
    }

    func refreshTrashItems() {
        guard let service = vaultService else {
            isLoadingTrash = false
            return
        }
        isLoadingTrash = true
        do {
            trashItems = try TrashService(vaultRootURL: service.vaultRootURL).listItems()
        } catch {
            trashItems = []
            pendingErrorMessage = error.localizedDescription
        }
        isLoadingTrash = false
    }

    func restoreTrashItem(id: String) {
        guard let service = vaultService else {
            showToast("内存态无法还原废纸篓")
            return
        }
        suppressWatcherEvents()
        do {
            let restoredName = try TrashService(vaultRootURL: service.vaultRootURL).restoreToVault(itemID: id)
            suppressWatcherEvents()
            refreshTrashItems()
            showToast("已还原为 \(restoredName)")
            scanFromDisk(presentSheetIfDiscoveriesFound: false)
        } catch {
            pendingErrorMessage = error.localizedDescription
            showToast("废纸篓操作失败")
        }
    }

    func deleteTrashItem(id: String) {
        guard let service = vaultService else {
            showToast("内存态无法删除废纸篓项目")
            return
        }
        suppressWatcherEvents()
        do {
            try TrashService(vaultRootURL: service.vaultRootURL).deleteItem(id: id)
            suppressWatcherEvents()
            refreshTrashItems()
            showToast("已删除废纸篓项目")
        } catch {
            pendingErrorMessage = error.localizedDescription
            showToast("废纸篓操作失败")
        }
    }

    func emptyTrash() {
        guard let service = vaultService else {
            showToast("内存态无法清空废纸篓")
            return
        }
        suppressWatcherEvents()
        do {
            let removed = try TrashService(vaultRootURL: service.vaultRootURL).emptyTrash()
            suppressWatcherEvents()
            refreshTrashItems()
            showToast("已清空 \(removed) 项")
        } catch {
            pendingErrorMessage = error.localizedDescription
            showToast("废纸篓操作失败")
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        toastGeneration += 1
        let generation = toastGeneration
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
            } catch {
                return
            }
            guard generation == toastGeneration else { return }
            toastMessage = nil
        }
    }

    func mountedSkillCount(forTargetID targetID: String) -> Int {
        manifest.skills.values.filter { $0.mountedTargets.contains(targetID) }.count
    }

    var mountedSkillCountsByTargetID: [String: Int] {
        var counts: [String: Int] = [:]
        for skill in manifest.skills.values {
            for targetID in skill.mountedTargets {
                counts[targetID, default: 0] += 1
            }
        }
        return counts
    }

    func tokenBudget(forTargetID targetID: String) -> TokenBudgetSummary {
        let skills = manifest.skills.values.filter { $0.mountedTargets.contains(targetID) }
        return TokenBudgetSummary(
            skillCount: skills.count,
            totalTokens: skills.reduce(0) { $0 + $1.estimatedTokens }
        )
    }

    func tokenBudget(forProfileID profileID: String) -> TokenBudgetSummary {
        guard let profile = manifest.profiles.first(where: { $0.id == profileID }) else {
            return TokenBudgetSummary(skillCount: 0, totalTokens: 0)
        }
        let ids = Set(profile.skillIDs)
        let skills = manifest.skills.values.filter { ids.contains($0.id) }
        return TokenBudgetSummary(
            skillCount: skills.count,
            totalTokens: skills.reduce(0) { $0 + $1.estimatedTokens }
        )
    }

    func beginCreatingProfile(fromTargetID targetID: String? = nil) {
        if let targetID, let target = manifest.scanTargets.first(where: { $0.id == targetID }) {
            let skillIDs = manifest.skills.values
                .filter { $0.mountedTargets.contains(target.id) }
                .map(\.id)
                .sorted()
            profileEditorContext = ProfileEditorContext(
                id: UUID(),
                editingProfileID: nil,
                initialName: "\(target.name) 预设",
                initialTargetID: target.id,
                initialSkillIDs: skillIDs
            )
            return
        }
        guard let target = manifest.scanTargets.first else {
            showToast("请先配置至少一个挂载目标")
            return
        }
        profileEditorContext = ProfileEditorContext(
            id: UUID(),
            editingProfileID: nil,
            initialName: "",
            initialTargetID: target.id,
            initialSkillIDs: []
        )
    }

    func beginEditingProfile(id: String) {
        guard let profile = manifest.profiles.first(where: { $0.id == id }) else { return }
        profileEditorContext = ProfileEditorContext(
            id: UUID(),
            editingProfileID: profile.id,
            initialName: profile.name,
            initialTargetID: profile.targetID,
            initialSkillIDs: profile.skillIDs
        )
    }

    @discardableResult
    func saveProfile(
        editingProfileID: String?,
        name: String,
        targetID: String,
        skillIDs: [String]
    ) -> SkillProfile? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard targetID.isEmpty || manifest.scanTargets.contains(where: { $0.id == targetID }) else { return nil }
        let ids = Array(Set(skillIDs)).sorted()

        if let editingProfileID {
            guard let index = manifest.profiles.firstIndex(where: { $0.id == editingProfileID }) else {
                return nil
            }
            manifest.profiles[index].name = trimmed
            manifest.profiles[index].targetID = targetID
            manifest.profiles[index].skillIDs = ids
            let saved = manifest.profiles[index]
            persistManifestIfLive()
            profileEditorContext = nil
            showToast("已更新预设「\(trimmed)」")
            return saved
        }

        let profile = SkillProfile(
            id: "profile-\(UUID().uuidString.prefix(8).lowercased())",
            name: trimmed,
            targetID: targetID,
            skillIDs: ids
        )
        manifest.profiles.append(profile)
        persistManifestIfLive()
        profileEditorContext = nil
        showToast("已创建预设「\(trimmed)」")
        return profile
    }

    @discardableResult
    func duplicateProfile(id: String) -> SkillProfile? {
        guard let source = manifest.profiles.first(where: { $0.id == id }) else { return nil }
        guard let copy = saveProfile(
            editingProfileID: nil,
            name: source.name + " 副本",
            targetID: source.targetID,
            skillIDs: source.skillIDs
        ) else {
            return nil
        }
        showToast("已复制预设「\(copy.name)」")
        return copy
    }

    func deleteProfile(id: String) {
        guard let profile = manifest.profiles.first(where: { $0.id == id }) else { return }
        manifest.profiles.removeAll { $0.id == id }
        if case .profile(let selected) = selectedFilter, selected == id {
            selectedFilter = .all
        }
        if profileEditorContext?.editingProfileID == id {
            profileEditorContext = nil
        }
        persistManifestIfLive()
        showToast("已删除预设「\(profile.name)」")
    }

    func previewProfileApply(
        profileID: String,
        mode: ProfileApplyMode = .exact,
        targetID: String? = nil
    ) -> ProfileApplyPlan? {
        try? VaultService.buildProfileApplyPlan(profileID: profileID, mode: mode, targetID: targetID, in: manifest)
    }

    func applyProfile(
        profileID: String,
        mode: ProfileApplyMode = .exact,
        targetID: String? = nil
    ) {
        let plan: ProfileApplyPlan
        do {
            plan = try VaultService.buildProfileApplyPlan(profileID: profileID, mode: mode, targetID: targetID, in: manifest)
        } catch {
            pendingProfileApplyID = nil
            pendingErrorMessage = error.localizedDescription
            return
        }

        guard let service = vaultService else {
            applyProfileInMemory(plan)
            pendingProfileApplyID = nil
            return
        }
        guard !isApplyingProfile else { return }

        suppressWatcherEvents()
        isApplyingProfile = true
        let snapshot = manifest
        let vaultSession = vaultSessionGeneration
        let resolvedTargetID = plan.targetID
        Task { @MainActor in
            let outcome: Result<(ScanResult, ProfileApplyOutcome), Error>
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    var working = snapshot
                    let applied = try service.applyProfile(
                        profileID: profileID,
                        mode: mode,
                        targetID: resolvedTargetID,
                        in: &working
                    )
                    let scanned = try service.scannerService.scan(manifest: working)
                    return (scanned, applied)
                }.value
                outcome = .success(value)
            } catch {
                outcome = .failure(error)
            }
            guard !Task.isCancelled, vaultSession == self.vaultSessionGeneration else {
                if vaultSession == self.vaultSessionGeneration {
                    self.isApplyingProfile = false
                    self.pendingProfileApplyID = nil
                }
                return
            }
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                switch outcome {
                case .success(let (scanned, applied)):
                    self.manifest = self.mergeDiskScanManifest(scanned.manifest, snapshot: snapshot)
                    self.persistManifestIfLive()
                    self.discoveries = scanned.discoveries
                    self.listRevision += 1
                    self.reconcileSelection()
                    self.suppressWatcherEvents()
                    self.refreshWatcherPathsIfNeeded()
                    if applied.isFullySucceeded {
                        self.showToast("已部署 \(applied.mountedSkillIDs.count) 个，已卸载 \(applied.unmountedSkillIDs.count) 个")
                    } else {
                        self.pendingErrorMessage = applied.failures
                            .map { "[\($0.action)] \($0.skillID)：\($0.reason)" }
                            .joined(separator: "\n")
                        self.showToast("部分预设项未能应用")
                    }
                case .failure(let error):
                    if !(error is CancellationError) {
                        self.pendingErrorMessage = error.localizedDescription
                    }
                }
                self.pendingProfileApplyID = nil
                self.isApplyingProfile = false
            }
        }
    }

    func batchSummaryCandidates(for scope: BatchSummaryScope) -> [SkillItem] {
        manifest.skills.values
            .filter { skill in
                guard !Self.hasManualSummary(skill) else { return false }
                switch scope {
                case .missingAndStale:
                    return !Self.hasAISummary(skill) || skill.isSummaryStale
                case .missingOnly:
                    return !Self.hasAISummary(skill)
                case .allNonManual:
                    return true
                }
            }
            .sorted { $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending }
    }

    private static func hasManualSummary(_ skill: SkillItem) -> Bool {
        let manual = skill.userSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !manual.isEmpty
    }

    private static func hasAISummary(_ skill: SkillItem) -> Bool {
        let summary = skill.aiSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !summary.isEmpty
    }

    private func toggleMountOnDisk(
        skillID: String,
        targetID: String,
        targetName: String,
        alreadyMounted: Bool
    ) {
        guard let vaultService else { return }
        suppressWatcherEvents()
        do {
            if alreadyMounted {
                try vaultService.unmount(skillID: skillID, from: targetID, in: &manifest)
                showToast("已从 \(targetName) 卸载")
            } else {
                try vaultService.mount(skillID: skillID, to: targetID, in: &manifest)
                showToast("已复制到 \(targetName)")
            }
        } catch SkillServiceError.directoryDrifted(let path) {
            pendingDriftedUnmount = DriftedUnmountAlert(
                id: UUID(),
                skillID: skillID,
                targetID: targetID,
                targetName: targetName,
                reason: "目标目录与中心库内容不一致：\(path)"
            )
        } catch let error as SkillServiceError {
            if !presentConflict(error, skillID: skillID, targetID: targetID, targetName: targetName) {
                pendingErrorMessage = error.localizedDescription
            }
        } catch {
            pendingErrorMessage = error.localizedDescription
        }
    }

    private func presentConflict(
        _ error: SkillServiceError,
        skillID: String,
        targetID: String,
        targetName: String
    ) -> Bool {
        let reason: String
        switch error {
        case .targetOccupied(let path):
            reason = "目标位置已被其他目录或文件占用：\(path)"
        case .duplicateNativeNameOnTarget(let nativeName, let existingFolderName, _):
            reason = "同一目标已存在同名 Skill「\(existingFolderName)」（\(nativeName)）"
        case .directoryDrifted(let path):
            reason = "目标目录与中心库不一致：\(path)"
        case .unsafeUnmountTarget(_, let detail):
            reason = detail
        default:
            return false
        }
        pendingConflictAlert = MountConflictAlert(
            id: UUID(),
            skillID: skillID,
            targetID: targetID,
            targetName: targetName,
            reason: reason
        )
        return true
    }

    private func persistManifestIfLive() {
        guard let vaultService else { return }
        suppressWatcherEvents()
        do {
            try vaultService.saveManifest(manifest)
        } catch {
            pendingErrorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func reloadManifestMetadataFromDisk(showFeedback: Bool = true) -> Int {
        guard let vaultService else {
            if showFeedback {
                showToast("内存态无需从磁盘刷新")
            }
            return 0
        }
        guard FileManager.default.fileExists(atPath: vaultService.manifestURL.path) else {
            if showFeedback {
                showToast("中心库尚无清单文件")
            }
            return 0
        }
        let diskManifest: VaultManifest
        do {
            diskManifest = try vaultService.loadManifest()
        } catch {
            if showFeedback {
                pendingErrorMessage = error.localizedDescription
            }
            return 0
        }

        var updatedSkillsCount = 0
        for (id, diskSkill) in diskManifest.skills {
            guard var liveSkill = manifest.skills[id] else { continue }
            let changed = liveSkill.userSummary != diskSkill.userSummary
                || liveSkill.aiSummary != diskSkill.aiSummary
                || liveSkill.summaryBasedOnHash != diskSkill.summaryBasedOnHash
                || liveSkill.userNotes != diskSkill.userNotes
                || liveSkill.tags != diskSkill.tags
                || liveSkill.sourceURL != diskSkill.sourceURL
            guard changed else { continue }
            liveSkill.userSummary = diskSkill.userSummary
            liveSkill.aiSummary = diskSkill.aiSummary
            liveSkill.summaryBasedOnHash = diskSkill.summaryBasedOnHash
            liveSkill.userNotes = diskSkill.userNotes
            liveSkill.tags = diskSkill.tags
            liveSkill.sourceURL = diskSkill.sourceURL
            if diskSkill.updatedAt > liveSkill.updatedAt {
                liveSkill.updatedAt = diskSkill.updatedAt
            }
            manifest.skills[id] = liveSkill
            updatedSkillsCount += 1
        }

        let profilesChanged = manifest.profiles != diskManifest.profiles
        if profilesChanged {
            manifest.profiles = diskManifest.profiles
            if case .profile(let selectedID) = selectedFilter,
               !manifest.profiles.contains(where: { $0.id == selectedID }) {
                selectedFilter = .all
            }
        }

        let changeCount = updatedSkillsCount + (profilesChanged ? 1 : 0)
        if showFeedback {
            if updatedSkillsCount > 0 && profilesChanged {
                showToast("已同步 \(updatedSkillsCount) 个 Skill 元数据与场景预设")
            } else if updatedSkillsCount > 0 {
                showToast("已同步 \(updatedSkillsCount) 个 Skill 简介与元数据")
            } else if profilesChanged {
                showToast("已同步 \(manifest.profiles.count) 个场景预设")
            } else {
                showToast("清单已是最新")
            }
        } else if changeCount > 0 {
            if updatedSkillsCount > 0 && profilesChanged {
                showToast("已自动同步外部更新的简介与场景预设")
            } else if profilesChanged {
                showToast("已自动同步外部更新的场景预设")
            } else {
                showToast("已自动同步 \(updatedSkillsCount) 个外部更新的简介")
            }
        }
        return updatedSkillsCount + (profilesChanged ? manifest.profiles.count : 0)
    }

    private func mergeDiskScanManifest(_ scanned: VaultManifest, snapshot: VaultManifest) -> VaultManifest {
        var merged = manifest

        let snapshotTargetIDs = Set(snapshot.scanTargets.map(\.id))
        let existingTargetIDs = Set(merged.scanTargets.map(\.id))
        let existingTargetPaths = Set(merged.scanTargets.map { $0.expandedURL.standardizedFileURL.path })
        for target in scanned.scanTargets where !snapshotTargetIDs.contains(target.id) {
            let path = target.expandedURL.standardizedFileURL.path
            if !existingTargetIDs.contains(target.id) && !existingTargetPaths.contains(path) {
                merged.scanTargets.append(target)
            }
        }

        let validTargetIDs = Set(merged.scanTargets.map(\.id))
        var mergedSkills: [String: SkillItem] = [:]
        mergedSkills.reserveCapacity(scanned.skills.count)
        for (id, var diskSkill) in scanned.skills {
            if let liveSkill = manifest.skills[id] {
                diskSkill.userSummary = liveSkill.userSummary
                diskSkill.aiSummary = liveSkill.aiSummary
                diskSkill.summaryBasedOnHash = liveSkill.summaryBasedOnHash
                diskSkill.userNotes = liveSkill.userNotes
                diskSkill.tags = liveSkill.tags
                diskSkill.sourceURL = liveSkill.sourceURL
                if liveSkill.updatedAt > diskSkill.updatedAt {
                    diskSkill.updatedAt = liveSkill.updatedAt
                }
            }
            diskSkill.mountedTargets = diskSkill.mountedTargets.filter { validTargetIDs.contains($0) }
            diskSkill.mountHealthByTargetID = diskSkill.mountHealthByTargetID.filter { validTargetIDs.contains($0.key) }
            mergedSkills[id] = diskSkill
        }
        merged.skills = mergedSkills
        let removedFromDisk = Set(snapshot.skills.keys).subtracting(scanned.skills.keys)
        if !removedFromDisk.isEmpty {
            _ = VaultService.pruneMissingSkillsFromProfiles(removedSkillIDs: removedFromDisk, in: &merged)
        }
        return merged
    }

    private var isWatcherBusy: Bool {
        isScanning || isAdopting || isApplyingProfile || isConvertingLegacySymlinks || isDeletingSkill
    }

    private func suppressWatcherEvents() {
        watcherSuppressedUntil = Date().addingTimeInterval(selfWriteSuppressionDuration)
    }

    private func installWatcher() {
        let paths = desiredWatchedPaths()
        let root = canonicalWatchPath(vaultDirectoryURL.path)
        if paths.isEmpty {
            watchDebounceTask?.cancel()
            watchDebounceTask = nil
            fileWatcher.stop()
            syncWatcherStatus()
            return
        }
        if fileWatcher.isWatching, fileWatcher.watchedPaths == paths {
            syncWatcherStatus()
            return
        }
        let box = WatchOwnerBox(self)
        fileWatcher.start(paths: paths, vaultRootPath: root) { event in
            box.deliver(event)
        }
        syncWatcherStatus()
    }

    private func syncWatcherStatus() {
        isFileWatcherActive = fileWatcher.isWatching
        watchedDirectoryCount = fileWatcher.watchedPaths.count
    }

    private func refreshWatcherPathsIfNeeded() {
        guard watcherSessionStarted, isFileWatcherEnabled else { return }
        installWatcher()
    }

    fileprivate func handleFileWatchEvent(_ event: FileWatchEvent) {
        if event.isManifestOnly {
            if Date() < watcherSuppressedUntil {
                return
            }
            scheduleDebouncedManifestReload()
            return
        }
        if event.isTrashOnly {
            refreshTrashItems()
            return
        }
        if Date() < watcherSuppressedUntil {
            return
        }
        scheduleDebouncedWatchScan()
    }

    private func scheduleDebouncedManifestReload() {
        manifestReloadDebounceTask?.cancel()
        let delay = watchDebounceNanoseconds
        let vaultSession = vaultSessionGeneration
        manifestReloadDebounceTask = Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled, vaultSession == self.vaultSessionGeneration else { return }
            self.manifestReloadDebounceTask = nil
            guard Date() >= self.watcherSuppressedUntil else { return }
            if self.isWatcherBusy {
                self.hasPendingManifestReload = true
                return
            }
            self.reloadManifestMetadataFromDisk(showFeedback: false)
        }
    }

    private func scheduleDebouncedWatchScan() {
        watchDebounceTask?.cancel()
        let delay = watchDebounceNanoseconds
        watchDebounceTask = Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            self.watchDebounceTask = nil
            guard Date() >= self.watcherSuppressedUntil else { return }
            if self.isWatcherBusy {
                self.hasPendingWatchRescan = true
                return
            }
            self.scanFromDisk(presentSheetIfDiscoveriesFound: false)
        }
    }

    private func flushPendingWatchRescan() {
        guard !isWatcherBusy, !isFlushingWatchRescan else { return }
        if hasPendingWatchRescan {
            hasPendingWatchRescan = false
            hasPendingManifestReload = false
            isFlushingWatchRescan = true
            defer { isFlushingWatchRescan = false }
            scanFromDisk(presentSheetIfDiscoveriesFound: false)
            return
        }
        if hasPendingManifestReload {
            hasPendingManifestReload = false
            isFlushingWatchRescan = true
            defer { isFlushingWatchRescan = false }
            reloadManifestMetadataFromDisk(showFeedback: false)
        }
    }

    private func conflictVaultURL(for discovery: DiscoveredSkill, vaultRoot: URL) -> URL {
        let existingID = existingSkillID(for: discovery.conflict)
        let folder = existingID.flatMap { manifest.skills[$0]?.folderName } ?? existingID ?? discovery.folderName
        return vaultRoot.appendingPathComponent(folder, isDirectory: true)
    }

    private func conflictIncomingURL(for discovery: DiscoveredSkill) -> URL {
        let expanded = (discovery.discoveredPath as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    private func canonicalWatchPath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        let standardized = (expanded as NSString).standardizingPath
        let absolute: String
        if (standardized as NSString).isAbsolutePath {
            absolute = standardized
        } else {
            absolute = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(standardized)
        }
        return resolveWatchPath(absolute)
    }

    private func resolveWatchPath(_ path: String) -> String {
        if path == "/" || watchEntryExists(path) {
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        if parent == path || name.isEmpty {
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }
        return (resolveWatchPath(parent) as NSString).appendingPathComponent(name)
    }

    private func watchEntryExists(_ path: String) -> Bool {
        var info = Darwin.stat()
        return path.withCString { Darwin.lstat($0, &info) == 0 }
    }

    private func reconcileSelection() {
        if case .profile(let id) = selectedFilter,
           !manifest.profiles.contains(where: { $0.id == id }) {
            selectedFilter = .all
        }
        if !recentlyAddedSkillIDs.isEmpty {
            recentlyAddedSkillIDs = recentlyAddedSkillIDs.filter { manifest.skills[$0] != nil }
        }
        if let selectedSkillID {
            if manifest.skills[selectedSkillID] == nil {
                self.selectedSkillID = allSkillsSorted.first?.id
            }
        } else {
            selectedSkillID = allSkillsSorted.first?.id
        }
        if let selectedDiscoveryID, !discoveries.contains(where: { $0.id == selectedDiscoveryID }) {
            self.selectedDiscoveryID = filteredDiscoveries.first?.id
        }
    }

    private func sorted(_ skills: [SkillItem]) -> [SkillItem] {
        skills.sorted { lhs, rhs in
            switch sortOrder {
            case .nameAscending:
                break
            case .tokensDescending:
                if lhs.estimatedTokens != rhs.estimatedTokens {
                    return lhs.estimatedTokens > rhs.estimatedTokens
                }
            case .updatedDescending:
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
            case .mountsDescending:
                if lhs.mountedTargets.count != rhs.mountedTargets.count {
                    return lhs.mountedTargets.count > rhs.mountedTargets.count
                }
            case .staleFirst:
                if lhs.isSummaryStale != rhs.isSummaryStale {
                    return lhs.isSummaryStale
                }
            }
            return lhs.folderName.localizedStandardCompare(rhs.folderName) == .orderedAscending
        }
    }

    private func applyProfileInMemory(_ plan: ProfileApplyPlan) {
        guard plan.hasChanges else {
            showToast("预设无需变更")
            return
        }
        var failures: [String] = []
        var unmounted = 0
        var mounted = 0

        for skillID in plan.toUnmountSkillIDs {
            guard var skill = manifest.skills[skillID] else { continue }
            if skill.mountHealthByTargetID[plan.targetID] == .drifted {
                failures.append("[\(skillID)] 目标目录与中心库内容不一致，已跳过保护")
                continue
            }
            skill.mountedTargets.removeAll { $0 == plan.targetID }
            skill.mountHealthByTargetID[plan.targetID] = .unmounted
            skill.updatedAt = Date()
            manifest.skills[skillID] = skill
            unmounted += 1
        }

        for skillID in plan.toMountSkillIDs {
            guard var skill = manifest.skills[skillID] else { continue }
            if case .conflict(let reason) = skill.mountHealthByTargetID[plan.targetID] {
                failures.append("[\(skillID)] \(reason)")
                continue
            }
            if let other = manifest.skills.values.first(where: { other in
                other.id != skillID
                    && other.nativeName == skill.nativeName
                    && other.mountedTargets.contains(plan.targetID)
            }) {
                failures.append("[\(skillID)] 同一目标已存在同名 Skill「\(other.folderName)」")
                continue
            }
            if !skill.mountedTargets.contains(plan.targetID) {
                skill.mountedTargets.append(plan.targetID)
                skill.mountedTargets.sort()
            }
            skill.mountHealthByTargetID[plan.targetID] = .synced
            skill.updatedAt = Date()
            manifest.skills[skillID] = skill
            mounted += 1
        }

        if failures.isEmpty {
            showToast("已部署 \(mounted) 个，已卸载 \(unmounted) 个")
        } else {
            pendingErrorMessage = failures.joined(separator: "\n")
            showToast("部分预设项未能应用")
        }
    }

    private func matches(_ skill: SkillItem, filter: SidebarFilter) -> Bool {
        switch filter {
        case .all:
            return true
        case .active:
            return skill.assetStatus == .active
        case .stored:
            return skill.assetStatus == .stored
        case .unmanaged:
            return false
        case .target(let id):
            return skill.mountedTargets.contains(id)
        case .profile(let id):
            guard let profile = manifest.profiles.first(where: { $0.id == id }) else {
                return false
            }
            return profile.skillIDs.contains(skill.id)
        case .tag(let tag):
            return skill.tags.contains(tag)
        }
    }

    private func isValidFolderName(_ name: String) -> Bool {
        if name.isEmpty || name.hasPrefix(".") || name.contains("/") || name.contains("..") {
            return false
        }
        return true
    }

    @discardableResult
    private func ingest(_ discovery: DiscoveredSkill, folderName: String, attachSourceTarget: Bool) -> Bool {
        let name = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidFolderName(name), manifest.skills[name] == nil else {
            return false
        }
        var skill = SkillItem(
            id: name,
            folderName: name,
            nativeName: discovery.nativeName,
            nativeDescription: discovery.nativeDescription,
            estimatedTokens: discovery.estimatedTokens,
            updatedAt: Date()
        )
        if attachSourceTarget, let sourceTargetID = discovery.sourceTargetID {
            skill.mountedTargets = [sourceTargetID]
            skill.mountHealthByTargetID[sourceTargetID] = .synced
        }
        manifest.skills[name] = skill
        return true
    }

    private func mergeMount(existingSkillID: String, sourceTargetID: String?) {
        guard var skill = manifest.skills[existingSkillID] else { return }
        if let sourceTargetID {
            if !skill.mountedTargets.contains(sourceTargetID) {
                skill.mountedTargets.append(sourceTargetID)
                skill.mountedTargets.sort()
            }
            skill.mountHealthByTargetID[sourceTargetID] = .synced
            skill.updatedAt = Date()
            manifest.skills[existingSkillID] = skill
        }
    }

    private func overwriteSkill(existingSkillID: String, with discovery: DiscoveredSkill) {
        guard var skill = manifest.skills[existingSkillID] else { return }
        skill.nativeName = discovery.nativeName
        skill.nativeDescription = discovery.nativeDescription
        skill.estimatedTokens = discovery.estimatedTokens
        if let sourceTargetID = discovery.sourceTargetID {
            if !skill.mountedTargets.contains(sourceTargetID) {
                skill.mountedTargets.append(sourceTargetID)
                skill.mountedTargets.sort()
            }
            skill.mountHealthByTargetID[sourceTargetID] = .synced
        }
        skill.updatedAt = Date()
        manifest.skills[existingSkillID] = skill
    }

    private func existingSkillID(for conflict: ConflictKind) -> String? {
        switch conflict {
        case .identicalDuplicate(let id), .contentDiffers(let id):
            return id
        case .none:
            return nil
        }
    }

    private static func tildeDisplayPath(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

private final class WatchOwnerBox: @unchecked Sendable {
    weak var state: AppState?

    init(_ state: AppState) {
        self.state = state
    }

    func deliver(_ event: FileWatchEvent) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                state?.handleFileWatchEvent(event)
            }
            return
        }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.state?.handleFileWatchEvent(event)
            }
        }
    }
}
