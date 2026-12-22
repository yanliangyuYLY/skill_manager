// Created by a

import XCTest
@testable import SkillManager

final class ProfileTests: XCTestCase {
    private var sandbox: URL!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SkillManager-Profile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sandbox = root
    }

    override func tearDownWithError() throws {
        if sandbox != nil {
            try? FileManager.default.removeItem(at: sandbox)
        }
        sandbox = nil
    }

    func testBuildPlanClassifiesExactAdditiveTokensAndDuplicates() throws {
        let manifest = sampleManifest()
        let exact = try VaultService.buildProfileApplyPlan(profileID: "scene", mode: .exact, in: manifest)
        XCTAssertEqual(exact.profileName, "PDF 场景")
        XCTAssertEqual(exact.targetID, "tools")
        XCTAssertEqual(exact.targetName, "Tools")
        XCTAssertEqual(exact.mode, .exact)
        XCTAssertEqual(exact.toMountSkillIDs, ["pdf-reader-v2"])
        XCTAssertEqual(exact.toUnmountSkillIDs, ["extra"])
        XCTAssertEqual(exact.unchangedSkillIDs, ["pdf-reader"])
        XCTAssertEqual(exact.missingSkillIDs, ["missing-skill"])
        XCTAssertEqual(exact.duplicateNativeNameConflicts, ["PDF Reader"])
        XCTAssertEqual(exact.currentTokens, 1_100)
        XCTAssertEqual(exact.projectedTokens, 1_300)
        XCTAssertEqual(exact.tokenDelta, 200)
        XCTAssertTrue(exact.hasChanges)
        XCTAssertEqual(ProfileApplyMode.exact.id, "exact")
        XCTAssertEqual(ProfileApplyMode.additive.id, "additive")

        let additive = try VaultService.buildProfileApplyPlan(profileID: "scene", mode: .additive, in: manifest)
        XCTAssertEqual(additive.toMountSkillIDs, ["pdf-reader-v2"])
        XCTAssertEqual(additive.toUnmountSkillIDs, [])
        XCTAssertEqual(additive.unchangedSkillIDs, ["pdf-reader"])
        XCTAssertEqual(additive.missingSkillIDs, ["missing-skill"])
        XCTAssertEqual(additive.duplicateNativeNameConflicts, ["PDF Reader"])
        XCTAssertEqual(additive.currentTokens, 1_100)
        XCTAssertEqual(additive.projectedTokens, 2_300)
        XCTAssertEqual(additive.tokenDelta, 1_200)
        XCTAssertTrue(additive.hasChanges)

        let service = VaultService(vaultRootURL: sandbox.appendingPathComponent("vault", isDirectory: true))
        let delegated = try service.planProfileApply(profileID: "scene", mode: .exact, in: manifest)
        XCTAssertEqual(delegated, exact)

        XCTAssertThrowsError(try VaultService.buildProfileApplyPlan(profileID: "missing", in: manifest)) { error in
            XCTAssertEqual(error as? ProfileServiceError, .profileNotFound("missing"))
        }
        var orphan = manifest
        orphan.profiles = [
            SkillProfile(id: "orphan", name: "孤儿", targetID: "gone", skillIDs: ["pdf-reader"]),
        ]
        XCTAssertThrowsError(try VaultService.buildProfileApplyPlan(profileID: "orphan", in: orphan)) { error in
            XCTAssertEqual(error as? ProfileServiceError, .targetNotFound("gone"))
        }
        XCTAssertEqual(ProfileServiceError.invalidProfileName.localizedDescription, "预设名称不能为空")
    }

    func testNoChangePlanDoesNotTouchDisk() throws {
        let vault = try makeDirectory("vault")
        var manifest = sampleManifest()
        manifest.profiles = [
            SkillProfile(id: "keep", name: "保持", targetID: "tools", skillIDs: ["pdf-reader", "extra"]),
        ]
        let service = VaultService(vaultRootURL: vault)
        let outcome = try service.applyProfile(profileID: "keep", in: &manifest)
        XCTAssertFalse(outcome.plan.hasChanges)
        XCTAssertTrue(outcome.mountedSkillIDs.isEmpty)
        XCTAssertTrue(outcome.unmountedSkillIDs.isEmpty)
        XCTAssertTrue(outcome.failures.isEmpty)
        XCTAssertTrue(outcome.isFullySucceeded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.manifestURL.path))
    }

    func testApplyUnmountsBeforeMountWhenNativeNameMatches() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        _ = try makeDirectory("vault/pdf-reader")
        _ = try makeDirectory("vault/pdf-reader-v2")
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let service = VaultService(vaultRootURL: vault)
        var manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [toolsTarget(tools)],
            skills: [
                "pdf-reader": skill("pdf-reader", native: "PDF Reader", tokens: 100, mounted: ["tools"], at: now),
                "pdf-reader-v2": skill("pdf-reader-v2", native: "PDF Reader", tokens: 120, mounted: [], at: now),
            ],
            profiles: [
                SkillProfile(id: "swap", name: "替换", targetID: "tools", skillIDs: ["pdf-reader-v2"]),
            ]
        )
        try service.mount(skillID: "pdf-reader", to: "tools", in: &manifest)

        let outcome = try service.applyProfile(profileID: "swap", in: &manifest)
        XCTAssertEqual(outcome.unmountedSkillIDs, ["pdf-reader"])
        XCTAssertEqual(outcome.mountedSkillIDs, ["pdf-reader-v2"])
        XCTAssertTrue(outcome.failures.isEmpty)
        XCTAssertTrue(outcome.isFullySucceeded)
        XCTAssertEqual(outcome.plan.duplicateNativeNameConflicts, [])
        XCTAssertEqual(manifest.skills["pdf-reader"]?.mountedTargets, [])
        XCTAssertEqual(manifest.skills["pdf-reader-v2"]?.mountedTargets, ["tools"])
        XCTAssertNil(LStatEntry.at(tools.appendingPathComponent("pdf-reader")))
        XCTAssertTrue(LStatEntry.isSymbolicLink(tools.appendingPathComponent("pdf-reader-v2")))
        XCTAssertTrue(isDirectory(vault.appendingPathComponent("pdf-reader")))
        XCTAssertTrue(isDirectory(vault.appendingPathComponent("pdf-reader-v2")))
    }

    func testApplyIsolatesUnmountAndMountFailures() throws {
        let vault = try makeDirectory("vault")
        let tools = try makeDirectory("tools")
        for name in ["alpha", "beta", "gamma", "occupied"] {
            _ = try makeDirectory("vault/\(name)")
        }
        let service = VaultService(vaultRootURL: vault)
        let target = toolsTarget(tools)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [target],
            skills: [
                "alpha": skill("alpha", native: "Alpha", tokens: 10, mounted: ["tools"], at: now),
                "beta": skill("beta", native: "Beta", tokens: 10, mounted: ["tools"], at: now),
                "gamma": skill("gamma", native: "Gamma", tokens: 10, mounted: [], at: now),
                "occupied": skill("occupied", native: "Occupied", tokens: 10, mounted: [], at: now),
            ],
            profiles: [
                SkillProfile(
                    id: "scene",
                    name: "隔离",
                    targetID: "tools",
                    skillIDs: ["gamma", "occupied", "gamma"]
                ),
            ]
        )
        try service.mount(skillID: "alpha", to: "tools", in: &manifest)
        try FileManager.default.createDirectory(
            at: tools.appendingPathComponent("beta", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: tools.appendingPathComponent("occupied", isDirectory: true),
            withIntermediateDirectories: true
        )

        let outcome = try service.applyProfile(profileID: "scene", in: &manifest)
        XCTAssertEqual(outcome.plan.toUnmountSkillIDs, ["alpha", "beta"])
        XCTAssertEqual(outcome.plan.toMountSkillIDs, ["gamma", "occupied"])
        XCTAssertEqual(outcome.unmountedSkillIDs, ["alpha"])
        XCTAssertEqual(outcome.mountedSkillIDs, ["gamma"])
        XCTAssertEqual(outcome.failures.map(\.id), ["unmount-beta", "mount-occupied"])
        XCTAssertEqual(outcome.failures.map(\.action), ["unmount", "mount"])
        XCTAssertTrue(outcome.failures.allSatisfy { !$0.reason.isEmpty })
        XCTAssertFalse(outcome.isFullySucceeded)
        XCTAssertEqual(manifest.skills["alpha"]?.mountedTargets, [])
        XCTAssertEqual(manifest.skills["beta"]?.mountedTargets, ["tools"])
        XCTAssertEqual(manifest.skills["gamma"]?.mountedTargets, ["tools"])
        XCTAssertEqual(manifest.skills["occupied"]?.mountedTargets ?? [], [])
        XCTAssertNil(LStatEntry.at(tools.appendingPathComponent("alpha")))
        XCTAssertTrue(isDirectory(tools.appendingPathComponent("beta")))
        XCTAssertFalse(LStatEntry.isSymbolicLink(tools.appendingPathComponent("beta")))
        XCTAssertTrue(LStatEntry.isSymbolicLink(tools.appendingPathComponent("gamma")))
        XCTAssertTrue(isDirectory(tools.appendingPathComponent("occupied")))
        XCTAssertFalse(LStatEntry.isSymbolicLink(tools.appendingPathComponent("occupied")))
        for name in ["alpha", "beta", "gamma", "occupied"] {
            XCTAssertTrue(isDirectory(vault.appendingPathComponent(name)), name)
        }
    }

    @MainActor
    func testAppStateProfileCRUDRoundTrip() throws {
        let vault = try makeDirectory("crud-vault")
        let service = VaultService(vaultRootURL: vault)
        let state = AppState(vaultService: service)
        XCTAssertTrue(state.isLiveMode)

        state.beginCreatingProfile(fromTargetID: "claude-global")
        let creating = try XCTUnwrap(state.profileEditorContext)
        XCTAssertNil(creating.editingProfileID)
        XCTAssertEqual(creating.initialName, "Claude Code (Global) 预设")
        XCTAssertEqual(creating.initialTargetID, "claude-global")
        XCTAssertEqual(creating.initialSkillIDs, [])

        let created = try XCTUnwrap(
            state.saveProfile(
                editingProfileID: nil,
                name: "  办公  ",
                targetID: "claude-global",
                skillIDs: ["b", "a", "a"]
            )
        )
        XCTAssertEqual(created.name, "办公")
        XCTAssertEqual(created.skillIDs, ["a", "b"])
        XCTAssertTrue(created.id.hasPrefix("profile-"))
        XCTAssertEqual(created.id.count, 16)
        XCTAssertNil(state.profileEditorContext)
        XCTAssertEqual(state.toastMessage, "已创建预设「办公」")
        var stored = try service.loadManifest()
        XCTAssertEqual(stored.profiles.map(\.id), [created.id])
        XCTAssertEqual(stored.profiles.first?.skillIDs, ["a", "b"])

        state.beginEditingProfile(id: created.id)
        XCTAssertEqual(state.profileEditorContext?.editingProfileID, created.id)
        XCTAssertEqual(state.profileEditorContext?.initialName, "办公")
        let updated = try XCTUnwrap(
            state.saveProfile(
                editingProfileID: created.id,
                name: "办公改",
                targetID: "cursor-global",
                skillIDs: ["b"]
            )
        )
        XCTAssertEqual(updated.id, created.id)
        XCTAssertEqual(updated.targetID, "cursor-global")
        XCTAssertEqual(state.toastMessage, "已更新预设「办公改」")
        stored = try service.loadManifest()
        XCTAssertEqual(stored.profiles.count, 1)
        XCTAssertEqual(stored.profiles.first?.name, "办公改")
        XCTAssertEqual(stored.profiles.first?.targetID, "cursor-global")

        state.beginEditingProfile(id: created.id)
        XCTAssertNil(
            state.saveProfile(
                editingProfileID: created.id,
                name: "   ",
                targetID: "cursor-global",
                skillIDs: []
            )
        )
        XCTAssertNotNil(state.profileEditorContext)
        XCTAssertEqual(try service.loadManifest().profiles.first?.name, "办公改")

        let copy = try XCTUnwrap(state.duplicateProfile(id: created.id))
        XCTAssertEqual(copy.name, "办公改 副本")
        XCTAssertEqual(copy.targetID, "cursor-global")
        XCTAssertEqual(copy.skillIDs, ["b"])
        XCTAssertNotEqual(copy.id, created.id)
        XCTAssertEqual(state.toastMessage, "已复制预设「办公改 副本」")
        stored = try service.loadManifest()
        XCTAssertEqual(stored.profiles.map(\.id), [created.id, copy.id])

        state.selectedFilter = .profile(created.id)
        state.deleteProfile(id: created.id)
        XCTAssertEqual(state.selectedFilter, .all)
        XCTAssertEqual(state.toastMessage, "已删除预设「办公改」")
        stored = try service.loadManifest()
        XCTAssertEqual(stored.profiles.map(\.id), [copy.id])

        XCTAssertNil(state.saveProfile(editingProfileID: nil, name: " ", targetID: "claude-global", skillIDs: []))
        XCTAssertNil(state.saveProfile(editingProfileID: nil, name: "无效目标", targetID: "missing", skillIDs: []))
        XCTAssertNil(state.duplicateProfile(id: "missing"))
        state.deleteProfile(id: "missing")
        XCTAssertEqual(try service.loadManifest().profiles.map(\.id), [copy.id])
        XCTAssertNil(state.previewProfileApply(profileID: "missing"))

        let bare = AppState(
            manifest: VaultManifest(version: VaultManifest.currentVersion, scanTargets: []),
            discoveries: []
        )
        bare.beginCreatingProfile()
        XCTAssertNil(bare.profileEditorContext)
        XCTAssertNil(bare.vaultService)
        XCTAssertEqual(bare.toastMessage, "请先配置至少一个挂载目标")

        let mock = AppState.mock()
        mock.beginCreatingProfile()
        XCTAssertNotNil(mock.profileEditorContext)
        XCTAssertNil(mock.vaultService)
        XCTAssertFalse(mock.isLiveMode)
    }

    @MainActor
    func testMemoryApplyUnmountsBeforeMountAndSkipsConflicts() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var blocked = skill("notes", native: "Notes", tokens: 40, mounted: [], at: now)
        blocked.mountHealthByTargetID["tools"] = .conflict(reason: "目标路径已存在同名非软链实体")
        let manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [MountTarget(id: "tools", name: "Tools", path: "/tmp/tools", type: .global, mountMode: .symlink)],
            skills: [
                "pdf-reader": skill("pdf-reader", native: "PDF Reader", tokens: 100, mounted: ["tools"], at: now),
                "pdf-reader-v2": skill("pdf-reader-v2", native: "PDF Reader", tokens: 120, mounted: [], at: now),
                "notes": blocked,
                "extra": skill("extra", native: "Extra", tokens: 10, mounted: ["tools"], at: now),
            ],
            profiles: [
                SkillProfile(id: "scene", name: "替换", targetID: "tools", skillIDs: ["pdf-reader-v2", "notes"]),
            ]
        )
        let state = AppState(manifest: manifest, discoveries: [])
        state.pendingProfileApplyID = "scene"
        let plan = state.previewProfileApply(profileID: "scene")
        XCTAssertEqual(plan?.toUnmountSkillIDs, ["extra", "pdf-reader"])
        XCTAssertEqual(plan?.toMountSkillIDs, ["notes", "pdf-reader-v2"])

        state.applyProfile(profileID: "scene")
        XCTAssertNil(state.vaultService)
        XCTAssertNil(state.pendingProfileApplyID)
        XCTAssertFalse(state.isApplyingProfile)
        XCTAssertEqual(state.manifest.skills["pdf-reader"]?.mountedTargets, [])
        XCTAssertEqual(state.manifest.skills["pdf-reader"]?.mountHealthByTargetID["tools"], .unmounted)
        XCTAssertEqual(state.manifest.skills["extra"]?.mountedTargets, [])
        XCTAssertEqual(state.manifest.skills["pdf-reader-v2"]?.mountedTargets, ["tools"])
        XCTAssertEqual(state.manifest.skills["pdf-reader-v2"]?.mountHealthByTargetID["tools"], .healthy)
        XCTAssertEqual(state.manifest.skills["notes"]?.mountedTargets ?? [], [])
        XCTAssertEqual(state.toastMessage, "部分预设项未能应用")
        XCTAssertTrue(state.pendingErrorMessage?.contains("notes") == true)
    }

    @MainActor
    func testLiveApplyProfileRefreshesMountedSet() async throws {
        let vault = try makeDirectory("live-vault")
        let tools = try makeDirectory("live-tools")
        try writeSkill(at: vault.appendingPathComponent("pdf-reader"), name: "PDF Reader", body: "v1")
        try writeSkill(at: vault.appendingPathComponent("pdf-reader-v2"), name: "PDF Reader", body: "v2")
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [toolsTarget(tools)],
            skills: [
                "pdf-reader": skill("pdf-reader", native: "PDF Reader", tokens: 80, mounted: ["tools"], at: now),
                "pdf-reader-v2": skill("pdf-reader-v2", native: "PDF Reader", tokens: 90, mounted: [], at: now),
            ],
            profiles: [
                SkillProfile(id: "swap", name: "替换", targetID: "tools", skillIDs: ["pdf-reader-v2"]),
            ]
        )
        let service = VaultService(vaultRootURL: vault)
        try service.mount(skillID: "pdf-reader", to: "tools", in: &manifest)
        let state = AppState(vaultService: service)
        XCTAssertEqual(state.manifest.skills["pdf-reader"]?.mountedTargets, ["tools"])
        state.pendingProfileApplyID = "swap"
        let revision = state.listRevision
        state.applyProfile(profileID: "swap")
        XCTAssertTrue(state.isApplyingProfile)

        let start = Date()
        while state.isApplyingProfile {
            if Date().timeIntervalSince(start) > 8 {
                XCTFail(state.pendingErrorMessage ?? "应用预设超时")
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertNil(state.pendingProfileApplyID)
        XCTAssertNil(state.pendingErrorMessage)
        XCTAssertGreaterThan(state.listRevision, revision)
        XCTAssertEqual(state.manifest.skills["pdf-reader"]?.mountedTargets ?? [], [])
        XCTAssertEqual(state.manifest.skills["pdf-reader-v2"]?.mountedTargets, ["tools"])
        XCTAssertNil(LStatEntry.at(tools.appendingPathComponent("pdf-reader")))
        XCTAssertTrue(LStatEntry.isSymbolicLink(tools.appendingPathComponent("pdf-reader-v2")))
        XCTAssertEqual(state.toastMessage, "已挂载 1 个，已卸载 1 个")
        XCTAssertTrue(isDirectory(vault.appendingPathComponent("pdf-reader")))
        XCTAssertTrue(isDirectory(vault.appendingPathComponent("pdf-reader-v2")))
    }

    @MainActor
    func testSortOrdersAndTokenBudgetBoundaries() {
        XCTAssertEqual(SkillSortOrder.allCases.count, 5)
        XCTAssertEqual(Set(SkillSortOrder.allCases.map(\.id)).count, 5)
        XCTAssertTrue(SkillSortOrder.allCases.allSatisfy { !$0.title.isEmpty })

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let alpha = skill("alpha", native: "Alpha", tokens: 100, mounted: [], at: base.addingTimeInterval(100))
        var beta = skill("beta", native: "Beta", tokens: 500, mounted: ["t1", "t2"], at: base.addingTimeInterval(300))
        beta.userSummary = "手写摘要"
        beta.summaryBasedOnHash = "hash-old"
        beta.currentSkillMarkdownHash = "hash-new"
        let delta = skill("delta", native: "Delta", tokens: 50, mounted: [], at: base.addingTimeInterval(200))
        let gamma = skill("gamma", native: "Gamma", tokens: 500, mounted: ["t1"], at: base.addingTimeInterval(400))
        let manifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [
                MountTarget(id: "t1", name: "T1", path: "/tmp/t1", type: .global, mountMode: .symlink),
            ],
            skills: ["alpha": alpha, "beta": beta, "delta": delta, "gamma": gamma],
            profiles: [
                SkillProfile(id: "pack", name: "包", targetID: "t1", skillIDs: ["beta", "missing", "gamma"]),
            ]
        )
        let state = AppState(manifest: manifest, discoveries: [])
        XCTAssertEqual(state.sortOrder, .nameAscending)
        XCTAssertEqual(state.filteredSkills.map(\.id), ["alpha", "beta", "delta", "gamma"])

        state.sortOrder = .tokensDescending
        XCTAssertEqual(state.filteredSkills.map(\.id), ["beta", "gamma", "alpha", "delta"])
        state.sortOrder = .updatedDescending
        XCTAssertEqual(state.filteredSkills.map(\.id), ["gamma", "beta", "delta", "alpha"])
        state.sortOrder = .mountsDescending
        XCTAssertEqual(state.filteredSkills.map(\.id), ["beta", "gamma", "alpha", "delta"])
        state.sortOrder = .staleFirst
        XCTAssertTrue(beta.isSummaryStale)
        XCTAssertEqual(state.filteredSkills.map(\.id), ["beta", "alpha", "delta", "gamma"])

        state.sortOrder = .nameAscending
        state.selectedFilter = .target("t1")
        state.searchText = ""
        XCTAssertEqual(state.selectedTarget?.id, "t1")
        XCTAssertEqual(state.mountedSkillCount(forTargetID: "t1"), 2)
        XCTAssertEqual(state.tokenBudget(forTargetID: "t1").skillCount, 2)
        XCTAssertEqual(state.tokenBudget(forTargetID: "t1").totalTokens, 1_000)
        XCTAssertEqual(state.currentTokenBudget.totalTokens, 1_000)
        state.searchText = "   "
        XCTAssertEqual(state.currentTokenBudget.totalTokens, 1_000)
        state.searchText = "gamma"
        XCTAssertEqual(state.currentTokenBudget.skillCount, 1)
        XCTAssertEqual(state.currentTokenBudget.totalTokens, 500)
        XCTAssertEqual(state.tokenBudget(forTargetID: "t1").totalTokens, 1_000)

        state.searchText = ""
        state.selectedFilter = .profile("pack")
        XCTAssertEqual(state.selectedProfile?.id, "pack")
        XCTAssertEqual(state.tokenBudget(forProfileID: "pack").skillCount, 2)
        XCTAssertEqual(state.tokenBudget(forProfileID: "pack").totalTokens, 1_000)
        XCTAssertEqual(state.currentTokenBudget.totalTokens, 1_000)
        XCTAssertEqual(state.tokenBudget(forProfileID: "missing").totalTokens, 0)

        let heavyA = skill("heavy-a", native: "A", tokens: 15_000, mounted: ["t1"], at: base)
        let heavyB = skill("heavy-b", native: "B", tokens: 5_000, mounted: ["t1"], at: base)
        let heavy = AppState(
            manifest: VaultManifest(
                version: VaultManifest.currentVersion,
                scanTargets: [MountTarget(id: "t1", name: "T1", path: "/tmp/t1", type: .global, mountMode: .symlink)],
                skills: ["heavy-a": heavyA, "heavy-b": heavyB]
            ),
            discoveries: [
                DiscoveredSkill(
                    id: UUID(),
                    folderName: "wild",
                    discoveredPath: "/tmp/wild",
                    sourceTargetID: nil,
                    nativeName: "Wild",
                    nativeDescription: "",
                    directoryContentHash: "abc",
                    estimatedTokens: 2_500,
                    conflict: .none,
                    resolution: .adopt,
                    isSelected: true
                ),
            ]
        )
        heavy.selectedFilter = .target("t1")
        XCTAssertEqual(heavy.currentTokenBudget.totalTokens, 20_000)
        XCTAssertTrue(heavy.currentTokenBudget.isHighLoad)
        XCTAssertEqual(heavy.currentTokenBudget.formattedTotalTokens, "~20.0k tokens")
        heavy.selectedFilter = .unmanaged
        XCTAssertEqual(heavy.currentTokenBudget.skillCount, 1)
        XCTAssertEqual(heavy.currentTokenBudget.totalTokens, 2_500)
        heavy.searchText = "nope"
        XCTAssertEqual(heavy.currentTokenBudget.totalTokens, 0)

        XCTAssertFalse(TokenBudgetSummary(skillCount: 1, totalTokens: 19_999).isHighLoad)
        XCTAssertTrue(TokenBudgetSummary(skillCount: 1, totalTokens: 20_000).isHighLoad)
        XCTAssertEqual(TokenBudgetSummary.highLoadThreshold, 20_000)
        XCTAssertEqual(TokenBudgetSummary(skillCount: 1, totalTokens: 999).formattedTotalTokens, "~999 tokens")
        XCTAssertEqual(TokenBudgetSummary(skillCount: 1, totalTokens: 1_000).formattedTotalTokens, "~1.0k tokens")
        XCTAssertEqual(TokenBudgetSummary(skillCount: 1, totalTokens: 1_450).formattedTotalTokens, "~1.5k tokens")
        XCTAssertEqual(TokenBudgetSummary(skillCount: 2, totalTokens: 20_000).formattedTotalTokens, "~20.0k tokens")
    }

    @MainActor
    func testUnboundProfileCanSavePreviewAndApplyWithExplicitTarget() throws {
        let vault = try makeDirectory("unbound-vault")
        let service = VaultService(vaultRootURL: vault)
        let state = AppState(vaultService: service)

        let created = try XCTUnwrap(
            state.saveProfile(
                editingProfileID: nil,
                name: "通用开发组",
                targetID: "",
                skillIDs: ["alpha", "beta"]
            )
        )
        XCTAssertEqual(created.targetID, "")
        XCTAssertEqual(try service.loadManifest().profiles.first?.targetID, "")

        // 未指定 targetID 时报错，显式指定 targetID 时可预览并应用
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let memoryManifest = VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [
                MountTarget(id: "t1", name: "Claude", path: "/tmp/t1", type: .global, mountMode: .symlink),
                MountTarget(id: "t2", name: "Cursor", path: "/tmp/t2", type: .global, mountMode: .symlink),
            ],
            skills: [
                "alpha": skill("alpha", native: "Alpha", tokens: 100, mounted: ["t1"], at: now),
                "beta": skill("beta", native: "Beta", tokens: 200, mounted: [], at: now),
            ],
            profiles: [
                SkillProfile(id: "unbound", name: "通用开发组", targetID: "", skillIDs: ["beta"]),
            ]
        )
        XCTAssertThrowsError(try VaultService.buildProfileApplyPlan(profileID: "unbound", in: memoryManifest)) { error in
            XCTAssertEqual(error as? ProfileServiceError, .targetNotFound(""))
        }

        let memoryState = AppState(manifest: memoryManifest, discoveries: [])
        let planOnT1 = try XCTUnwrap(memoryState.previewProfileApply(profileID: "unbound", mode: .exact, targetID: "t1"))
        XCTAssertEqual(planOnT1.targetID, "t1")
        XCTAssertEqual(planOnT1.toUnmountSkillIDs, ["alpha"])
        XCTAssertEqual(planOnT1.toMountSkillIDs, ["beta"])

        memoryState.applyProfile(profileID: "unbound", mode: .exact, targetID: "t2")
        XCTAssertEqual(memoryState.manifest.skills["alpha"]?.mountedTargets, ["t1"])
        XCTAssertEqual(memoryState.manifest.skills["beta"]?.mountedTargets, ["t2"])
    }

    private func sampleManifest() -> VaultManifest {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        return VaultManifest(
            version: VaultManifest.currentVersion,
            scanTargets: [MountTarget(id: "tools", name: "Tools", path: "/tmp/tools", type: .global, mountMode: .symlink)],
            skills: [
                "pdf-reader": skill("pdf-reader", native: "PDF Reader", tokens: 100, mounted: ["tools"], at: now),
                "pdf-reader-v2": skill("pdf-reader-v2", native: "PDF Reader", tokens: 1_200, mounted: [], at: now),
                "extra": skill("extra", native: "Extra", tokens: 1_000, mounted: ["tools"], at: now),
            ],
            profiles: [
                SkillProfile(
                    id: "scene",
                    name: "PDF 场景",
                    targetID: "tools",
                    skillIDs: ["pdf-reader", "pdf-reader-v2", "pdf-reader", "missing-skill"]
                ),
                SkillProfile(
                    id: "swap",
                    name: "替换",
                    targetID: "tools",
                    skillIDs: ["pdf-reader-v2"]
                ),
            ]
        )
    }

    private func toolsTarget(_ url: URL) -> MountTarget {
        MountTarget(id: "tools", name: "Tools", path: url.path, type: .global, mountMode: .symlink)
    }

    private func skill(
        _ id: String,
        native: String,
        tokens: Int,
        mounted: [String],
        at date: Date
    ) -> SkillItem {
        SkillItem(
            id: id,
            folderName: id,
            nativeName: native,
            mountedTargets: mounted,
            estimatedTokens: tokens,
            updatedAt: date
        )
    }

    private func makeDirectory(_ relativePath: String) throws -> URL {
        let url = sandbox.appendingPathComponent(relativePath, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeSkill(at directory: URL, name: String, body: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let markdown = "---\nname: \(name)\ndescription: hello\n---\n\(body)\n"
        try markdown.write(to: directory.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    }

    private func isDirectory(_ url: URL) -> Bool {
        if case .directory = LStatEntry.at(url) {
            return true
        }
        return false
    }
}
