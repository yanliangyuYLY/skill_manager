// Created by a

import XCTest
@testable import SkillManager

final class AISummaryTests: XCTestCase {
    private let input = AISummaryInput(
        folderName: "demo-skill",
        nativeName: "演示技能",
        nativeDescription: "用来核对请求",
        rawSkillMarkdown: "正文"
    )

    func testProviderDefaultsAndKeychainAccount() {
        XCTAssertEqual(AISummaryProvider.openaiCompatible.displayName, "OpenAI 兼容（含 Ollama / DeepSeek）")
        XCTAssertEqual(AISummaryProvider.anthropic.displayName, "Anthropic (Claude)")
        XCTAssertEqual(AISummaryProvider.gemini.displayName, "Google Gemini")
        XCTAssertEqual(AISummaryProvider.openaiCompatible.defaultBaseURL, "https://api.openai.com/v1")
        XCTAssertEqual(AISummaryProvider.anthropic.defaultBaseURL, "https://api.anthropic.com")
        XCTAssertEqual(AISummaryProvider.gemini.defaultBaseURL, "https://generativelanguage.googleapis.com")
        XCTAssertEqual(AISummaryProvider.openaiCompatible.defaultModel, "gpt-4o-mini")
        XCTAssertEqual(AISummaryProvider.anthropic.defaultModel, "claude-3-5-haiku-latest")
        XCTAssertEqual(AISummaryProvider.gemini.defaultModel, "gemini-2.5-flash")
        XCTAssertEqual(AISummaryProvider.openaiCompatible.keychainAccount, "api-key-openai_compatible")
        XCTAssertEqual(AISummaryProvider.anthropic.keychainAccount, "api-key-anthropic")
        XCTAssertEqual(AISummaryProvider.gemini.keychainAccount, "api-key-gemini")
        XCTAssertEqual(AISummaryProvider.gemini.id, "gemini")
        XCTAssertEqual(KeychainSecretStore().service, "com.a.SkillManager.ai-summary")
        XCTAssertEqual(BatchSummaryScope.missingAndStale.title, "缺失与过期 AI 简介")
        XCTAssertEqual(BatchSummaryScope.missingOnly.title, "仅缺失简介")
        XCTAssertEqual(BatchSummaryScope.allNonManual.title, "全部非手写简介")
    }

    func testSettingsRoundTripAndLocalEmptyKeyRule() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        var settings = AISummarySettings()
        settings.isEnabled = true
        settings.provider = .gemini
        settings.baseURL = AISummaryProvider.gemini.defaultBaseURL
        settings.model = "gemini-2.5-flash"
        settings.customPrompt = "更短一点"
        settings.save(to: defaults)
        XCTAssertEqual(AISummarySettings.load(from: defaults), settings)

        defaults.set(Data("nope".utf8), forKey: AISummarySettings.userDefaultsKey)
        XCTAssertEqual(AISummarySettings.load(from: defaults), AISummarySettings())

        XCTAssertTrue(makeSettings(provider: .openaiCompatible, baseURL: "http://localhost:11434/v1").allowsEmptyAPIKey)
        XCTAssertTrue(makeSettings(provider: .openaiCompatible, baseURL: "http://127.0.0.1:11434/v1").allowsEmptyAPIKey)
        XCTAssertTrue(makeSettings(provider: .openaiCompatible, baseURL: "http://[::1]:11434/v1").allowsEmptyAPIKey)
        XCTAssertFalse(makeSettings(provider: .openaiCompatible, baseURL: "https://api.openai.com/v1").allowsEmptyAPIKey)
        XCTAssertFalse(makeSettings(provider: .anthropic, baseURL: "http://localhost:11434").allowsEmptyAPIKey)
        XCTAssertFalse(makeSettings(provider: .gemini, baseURL: "http://127.0.0.1:11434").allowsEmptyAPIKey)
        XCTAssertFalse(makeSettings(provider: .openaiCompatible, baseURL: "not a url").allowsEmptyAPIKey)
    }

    func testSanitizeFlattensStripsPrefixesQuotesAndTruncates() {
        XCTAssertEqual(
            AISummaryService.sanitizeSummary("  简介：\n「这是一个\n工具」  "),
            "这是一个 工具"
        )
        XCTAssertEqual(AISummaryService.sanitizeSummary("摘要：你好"), "你好")
        XCTAssertEqual(AISummaryService.sanitizeSummary("\"Summary: Hello\""), "Hello")
        XCTAssertEqual(AISummaryService.sanitizeSummary("summary:已经够短"), "已经够短")
        XCTAssertEqual(AISummaryService.sanitizeSummary("  保持原样  "), "保持原样")
        XCTAssertEqual(AISummaryService.sanitizeSummary("简介："), "")

        let long = String(repeating: "测", count: AISummaryService.maxSummaryCharacters + 1)
        let sanitized = AISummaryService.sanitizeSummary(long)
        XCTAssertEqual(sanitized.count, AISummaryService.maxSummaryCharacters)
        XCTAssertEqual(sanitized, String(repeating: "测", count: AISummaryService.maxSummaryCharacters))
    }

    func testInMemorySecretStoreTrimsAndDeletes() throws {
        let store = InMemorySecretStore()
        XCTAssertNil(try store.readSecret(account: "missing"))
        try store.deleteSecret(account: "missing")
        try store.saveSecret("  secret  ", account: "a")
        XCTAssertEqual(try store.readSecret(account: "a"), "secret")
        try store.saveSecret(" \n ", account: "a")
        XCTAssertNil(try store.readSecret(account: "a"))
    }

    @MainActor
    func testMockAndEmptyUseIsolatedMemoryStore() {
        let first = AppState.mock()
        XCTAssertFalse(first.isLiveMode)
        XCTAssertFalse(first.aiSettings.isEnabled)
        first.saveAPIKey("  only-first  ", for: .openaiCompatible)
        first.saveAPIKey("anthropic-key", for: .anthropic)
        XCTAssertEqual(first.loadAPIKey(for: .openaiCompatible), "only-first")
        XCTAssertEqual(first.loadAPIKey(for: .anthropic), "anthropic-key")
        XCTAssertTrue(first.hasAPIKey(for: .openaiCompatible))
        XCTAssertFalse(first.hasAPIKey(for: .gemini))
        first.saveAPIKey("   ", for: .openaiCompatible)
        XCTAssertFalse(first.hasAPIKey(for: .openaiCompatible))

        let second = AppState.mock()
        XCTAssertFalse(second.hasAPIKey(for: .anthropic))
        let empty = AppState.empty()
        XCTAssertFalse(empty.isLiveMode)
        XCTAssertFalse(empty.aiSettings.isEnabled)
        XCTAssertFalse(empty.hasAPIKey(for: .gemini))
        XCTAssertNil(empty.pendingErrorMessage)
    }

    func testOpenAIRequestShapeTruncationAndOptionalAuth() throws {
        let service = AISummaryService(transport: RecordingTransport())
        let kept = String(repeating: "测", count: AISummaryService.maxMarkdownCharacters)
        let marker = "END_MARKER_SHOULD_BE_CUT"
        var settings = enabledSettings()
        settings.baseURL = "https://api.openai.com/v1/"
        settings.customPrompt = "请强调安全"
        let request = try service.makeRequest(
            for: AISummaryInput(
                folderName: "demo-skill",
                nativeName: "演示技能",
                nativeDescription: "用来核对请求",
                rawSkillMarkdown: kept + marker
            ),
            settings: settings,
            apiKey: "sk-openai-secret"
        )
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-openai-secret")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try jsonBody(request)
        XCTAssertEqual(body["model"] as? String, "gpt-4o-mini")
        XCTAssertEqual(body["max_tokens"] as? Int, 160)
        XCTAssertEqual(try XCTUnwrap(body["temperature"] as? Double), 0.2, accuracy: 0.000_001)
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["role"] as? String, "system")
        XCTAssertEqual(messages.last?["role"] as? String, "user")
        let system = try XCTUnwrap(messages.first?["content"] as? String)
        let user = try XCTUnwrap(messages.last?["content"] as? String)
        XCTAssertTrue(system.contains("请强调安全"))
        XCTAssertTrue(user.contains(kept))
        XCTAssertTrue(user.contains("文件夹名：demo-skill"))
        XCTAssertFalse(user.contains(marker))
        XCTAssertFalse(try XCTUnwrap(request.httpBodyText).contains("sk-openai-secret"))

        var local = enabledSettings(baseURL: "http://127.0.0.1:11434/v1", model: "llama3")
        let bare = try service.makeRequest(for: input, settings: local, apiKey: nil)
        XCTAssertEqual(bare.url?.absoluteString, "http://127.0.0.1:11434/v1/chat/completions")
        XCTAssertNil(bare.value(forHTTPHeaderField: "Authorization"))
        local.baseURL = "http://[::1]:11434/v1"
        let ipv6 = try service.makeRequest(for: input, settings: local, apiKey: "   ")
        XCTAssertEqual(ipv6.url?.absoluteString, "http://[::1]:11434/v1/chat/completions")
        XCTAssertNil(ipv6.value(forHTTPHeaderField: "Authorization"))
        let authedLocal = try service.makeRequest(for: input, settings: local, apiKey: "local-key")
        XCTAssertEqual(authedLocal.value(forHTTPHeaderField: "Authorization"), "Bearer local-key")
    }

    func testAnthropicRequestAvoidsDuplicateV1() throws {
        let service = AISummaryService(transport: RecordingTransport())
        var settings = enabledSettings(.anthropic)
        let root = try service.makeRequest(for: input, settings: settings, apiKey: "sk-ant-secret")
        XCTAssertEqual(root.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(root.value(forHTTPHeaderField: "x-api-key"), "sk-ant-secret")
        XCTAssertEqual(root.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        XCTAssertNil(root.url?.query)
        let body = try jsonBody(root)
        XCTAssertEqual(body["model"] as? String, AISummaryProvider.anthropic.defaultModel)
        XCTAssertEqual(body["max_tokens"] as? Int, 160)
        XCTAssertEqual(body["system"] as? String != nil, true)
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?["role"] as? String, "user")
        XCTAssertFalse(try XCTUnwrap(root.httpBodyText).contains("sk-ant-secret"))

        settings.baseURL = "https://api.anthropic.com/v1/"
        let nested = try service.makeRequest(for: input, settings: settings, apiKey: "sk-ant-secret")
        XCTAssertEqual(nested.url?.absoluteString, "https://api.anthropic.com/v1/messages")
    }

    func testGeminiKeyStaysInHeaderAndStripsQuery() throws {
        let service = AISummaryService(transport: RecordingTransport())
        var settings = enabledSettings(.gemini)
        settings.baseURL = "https://generativelanguage.googleapis.com/v1beta?key=should-strip&other=1"
        let key = "gemini-secret-zz"
        let request = try service.makeRequest(for: input, settings: settings, apiKey: key)
        let absolute = try XCTUnwrap(request.url?.absoluteString)
        XCTAssertEqual(
            absolute,
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent"
        )
        XCTAssertNil(request.url?.query)
        XCTAssertFalse(absolute.contains(key))
        XCTAssertFalse(absolute.contains("should-strip"))
        XCTAssertFalse(absolute.contains("key="))
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), key)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertFalse(try XCTUnwrap(request.httpBodyText).contains(key))
        let body = try jsonBody(request)
        let config = try XCTUnwrap(body["generationConfig"] as? [String: Any])
        XCTAssertEqual(config["maxOutputTokens"] as? Int, 160)

        settings.baseURL = "https://generativelanguage.googleapis.com"
        let prefixed = try service.makeRequest(for: input, settings: settings, apiKey: key)
        XCTAssertEqual(prefixed.url?.absoluteString, absolute)
    }

    func testParseResponsesAndRejectsInvalid() throws {
        let service = AISummaryService(transport: RecordingTransport())
        let openAI = try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": "简介：云端结果"]]],
        ])
        XCTAssertEqual(try service.parseResponse(data: openAI, provider: .openaiCompatible), "简介：云端结果")

        let parts = try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": [["text": "甲"], ["text": "乙"]]]]],
        ])
        XCTAssertEqual(try service.parseResponse(data: parts, provider: .openaiCompatible), "甲乙")

        let anthropic = try JSONSerialization.data(withJSONObject: [
            "content": [
                ["type": "text", "text": "简介："],
                ["type": "tool_use", "text": "忽略"],
                ["type": "text", "text": "修好了"],
            ],
        ])
        XCTAssertEqual(try service.parseResponse(data: anthropic, provider: .anthropic), "简介：修好了")

        let gemini = try JSONSerialization.data(withJSONObject: [
            "candidates": [["content": ["parts": [["text": "第一"], ["text": "第二"]]]]],
        ])
        XCTAssertEqual(try service.parseResponse(data: gemini, provider: .gemini), "第一第二")

        XCTAssertThrowsError(try service.parseResponse(data: Data("[]".utf8), provider: .gemini)) { error in
            XCTAssertEqual(error as? AISummaryError, .invalidResponse("根节点不是对象"))
        }
        XCTAssertThrowsError(try service.parseResponse(data: Data("not-json".utf8), provider: .openaiCompatible)) { error in
            XCTAssertEqual(error as? AISummaryError, .invalidResponse("不是 JSON"))
        }
    }

    func testGenerateSanitizesAndMapsHTTPAndNetworkErrors() async throws {
        let transport = RecordingTransport(steps: [
            .init(body: try openAIJSON("简介：「你好世界」")),
            .init(body: try openAIJSON("简介：")),
            .init(status: 500, body: try JSONSerialization.data(withJSONObject: [
                "error": ["message": "boom"],
            ])),
            .init(networkFailure: true),
        ])
        let service = AISummaryService(transport: transport)
        let summary = try await service.generateSummary(for: input, settings: enabledSettings(), apiKey: "sk-test")
        XCTAssertEqual(summary, "你好世界")

        do {
            _ = try await service.generateSummary(for: input, settings: enabledSettings(), apiKey: "sk-test")
            XCTFail("空简介应该失败")
        } catch let error as AISummaryError {
            XCTAssertEqual(error, .emptySummary)
        }

        do {
            _ = try await service.generateSummary(for: input, settings: enabledSettings(), apiKey: "sk-test")
            XCTFail("HTTP 500 应该失败")
        } catch let error as AISummaryError {
            XCTAssertEqual(error, .httpError(statusCode: 500, message: "boom"))
        }

        do {
            _ = try await service.generateSummary(for: input, settings: enabledSettings(), apiKey: "sk-test")
            XCTFail("断网应该失败")
        } catch let error as AISummaryError {
            guard case .networkError = error else {
                return XCTFail("期望网络错误，实际 \(error)")
            }
        }
    }

    func testDisabledMissingKeyAndEmptyModel() throws {
        let service = AISummaryService(transport: RecordingTransport())
        XCTAssertThrowsError(try service.makeRequest(for: input, settings: AISummarySettings(), apiKey: "k")) { error in
            XCTAssertEqual(error as? AISummaryError, .disabled)
        }
        var enabled = enabledSettings()
        enabled.model = "  "
        XCTAssertThrowsError(try service.makeRequest(for: input, settings: enabled, apiKey: "k")) { error in
            XCTAssertEqual(error as? AISummaryError, .emptyModel)
        }
        enabled.model = "gpt-4o-mini"
        enabled.baseURL = "ftp://files.example.com/v1"
        XCTAssertThrowsError(try service.makeRequest(for: input, settings: enabled, apiKey: "k")) { error in
            XCTAssertEqual(error as? AISummaryError, .invalidBaseURL("ftp://files.example.com/v1"))
        }
        enabled.baseURL = AISummaryProvider.gemini.defaultBaseURL
        enabled.provider = .gemini
        XCTAssertThrowsError(try service.makeRequest(for: input, settings: enabled, apiKey: "  ")) { error in
            XCTAssertEqual(error as? AISummaryError, .missingAPIKey(providerName: "Google Gemini"))
        }
        var disabled = AISummarySettings()
        disabled.provider = .anthropic
        disabled.baseURL = AISummaryProvider.anthropic.defaultBaseURL
        disabled.model = AISummaryProvider.anthropic.defaultModel
        let request = try service.makeRequest(
            for: input,
            settings: disabled,
            apiKey: "sk-ant",
            ignoreEnabledCheck: true
        )
        XCTAssertEqual(request.url?.path, "/v1/messages")
    }

    @MainActor
    func testRequestGenerateProtectsManualSummary() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let manual = makeSkill(folder: "manual", userSummary: "手写简介", basedOn: "old", current: "new")
        let blank = makeSkill(folder: "blank", userSummary: "   ")
        let transport = RecordingTransport(steps: [
            .init(body: try openAIJSON("空白也生成")),
        ])
        let state = makeState(
            skills: [manual, blank],
            transport: transport,
            defaults: defaults,
            settings: AISummarySettings()
        )

        state.requestGenerateAISummary(for: manual.id)
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(state.toastMessage, "请先在设置中启用 AI 简介")
        XCTAssertEqual(transport.count, 0)
        XCTAssertNil(state.pendingOverwriteManualSkillID)

        state.updateAISettings(enabledSettings())
        state.saveAPIKey("sk-test", for: .openaiCompatible)
        state.requestGenerateAISummary(for: manual.id)
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(state.pendingOverwriteManualSkillID, manual.id)
        XCTAssertEqual(state.manifest.skills[manual.id]?.userSummary, "手写简介")
        XCTAssertEqual(state.manifest.skills[manual.id]?.summaryBasedOnHash, "old")
        XCTAssertEqual(transport.count, 0)

        state.requestGenerateAISummary(for: blank.id)
        await waitUntil("空白手写简介会继续生成") {
            state.manifest.skills[blank.id]?.aiSummary == "空白也生成"
        }
        XCTAssertEqual(transport.count, 1)
        XCTAssertNil(state.manifest.skills[blank.id]?.userSummary)
        XCTAssertNil(state.pendingOverwriteManualSkillID)
    }

    @MainActor
    func testReplaceManualClearsStaleHash() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let skill = makeSkill(folder: "stale", aiSummary: "旧简介", basedOn: "old", current: "new")
        XCTAssertTrue(skill.isSummaryStale)
        let transport = RecordingTransport(steps: [
            .init(body: try openAIJSON("新的一句")),
        ])
        let state = makeState(
            skills: [skill],
            transport: transport,
            defaults: defaults,
            settings: enabledSettings()
        )
        state.saveAPIKey("sk-test", for: .openaiCompatible)
        state.requestGenerateAISummary(for: skill.id)
        await waitUntil("替换后的简介落盘") {
            state.manifest.skills[skill.id]?.aiSummary == "新的一句"
        }
        let updated = try XCTUnwrap(state.manifest.skills[skill.id])
        XCTAssertNil(updated.userSummary)
        XCTAssertEqual(updated.summaryBasedOnHash, "new")
        XCTAssertFalse(updated.isSummaryStale)
        XCTAssertEqual(state.toastMessage, "已生成 AI 简介")
        XCTAssertEqual(transport.count, 1)
    }

    @MainActor
    func testSaveAsFallbackKeepsManualAndHash() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let skill = makeSkill(folder: "keep", userSummary: "手写简介", basedOn: "old", current: "new")
        let transport = RecordingTransport(steps: [
            .init(body: try openAIJSON("仅作备用")),
        ])
        let state = makeState(
            skills: [skill],
            transport: transport,
            defaults: defaults,
            settings: enabledSettings()
        )
        state.saveAPIKey("sk-test", for: .openaiCompatible)
        state.generateAISummary(for: skill.id, strategy: .saveAsFallback)
        await waitUntil("备用简介写回") {
            state.manifest.skills[skill.id]?.aiSummary == "仅作备用"
        }
        let updated = try XCTUnwrap(state.manifest.skills[skill.id])
        XCTAssertEqual(updated.userSummary, "手写简介")
        XCTAssertEqual(updated.summaryBasedOnHash, "old")
        XCTAssertTrue(updated.isSummaryStale)
        XCTAssertEqual(updated.summarySource, .manual)
        XCTAssertNil(state.pendingOverwriteManualSkillID)
    }

    @MainActor
    func testGenerateIsReentrant() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let skill = makeSkill(folder: "once")
        let transport = RecordingTransport(steps: [
            .init(body: try openAIJSON("只跑一次")),
            .init(body: try openAIJSON("第二次不该出现")),
        ])
        let state = makeState(
            skills: [skill],
            transport: transport,
            defaults: defaults,
            settings: enabledSettings()
        )
        state.saveAPIKey("sk-test", for: .openaiCompatible)
        state.generateAISummary(for: skill.id, strategy: .replaceManual)
        state.generateAISummary(for: skill.id, strategy: .replaceManual)
        XCTAssertEqual(state.generatingSummarySkillIDs, [skill.id])
        await waitUntil("只保留一次生成结果") {
            state.manifest.skills[skill.id]?.aiSummary == "只跑一次"
        }
        XCTAssertEqual(transport.count, 1)
        XCTAssertTrue(state.generatingSummarySkillIDs.isEmpty)
    }

    @MainActor
    func testBatchCandidatesFilterAndSort() {
        let state = AppState(
            manifest: manifest(skills: [
                makeSkill(folder: "z-stale", aiSummary: "旧", basedOn: "old", current: "new"),
                makeSkill(folder: "a-manual", userSummary: "手写", aiSummary: "备用"),
                makeSkill(folder: "m-missing"),
                makeSkill(folder: "f-fresh", aiSummary: "现成", basedOn: "h1", current: "h1"),
            ]),
            discoveries: [],
            secretStore: InMemorySecretStore(),
            aiSettings: AISummarySettings()
        )
        XCTAssertEqual(
            state.batchSummaryCandidates(for: .missingAndStale).map(\.folderName),
            ["m-missing", "z-stale"]
        )
        XCTAssertEqual(
            state.batchSummaryCandidates(for: .missingOnly).map(\.folderName),
            ["m-missing"]
        )
        XCTAssertEqual(
            state.batchSummaryCandidates(for: .allNonManual).map(\.folderName),
            ["f-fresh", "m-missing", "z-stale"]
        )
        XCTAssertTrue(state.manifest.skills["z-stale"]?.isSummaryStale == true)
        XCTAssertFalse(state.manifest.skills["f-fresh"]?.isSummaryStale == true)
    }

    @MainActor
    func testBatchContinuesAfterFailureAndSkipsManual() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let ok = makeSkill(folder: "a-ok", current: "hash-a")
        let manual = makeSkill(folder: "m-manual", userSummary: "不要覆盖", aiSummary: "不要动", basedOn: "keep")
        let failed = makeSkill(folder: "b-fail", current: "hash-b")
        let stale = makeSkill(folder: "c-stale", aiSummary: "旧", basedOn: "old", current: "hash-c")
        XCTAssertTrue(stale.isSummaryStale)
        let transport = RecordingTransport(steps: [
            .init(body: try openAIJSON("简介甲")),
            .init(status: 500, body: try JSONSerialization.data(withJSONObject: [
                "error": ["message": "boom"],
            ])),
            .init(body: try openAIJSON("简介丙")),
        ])
        let state = makeState(
            skills: [ok, manual, failed, stale],
            transport: transport,
            defaults: defaults,
            settings: enabledSettings()
        )
        state.saveAPIKey("sk-test", for: .openaiCompatible)
        state.startBatchSummary(skillIDs: [ok.id, manual.id, failed.id, stale.id, ok.id])
        await waitUntil("批量跑完") { !state.isRunningBatchSummary }
        XCTAssertEqual(state.batchSummaryStates[ok.id], .succeeded(summary: "简介甲"))
        XCTAssertEqual(state.batchSummaryStates[manual.id], .failed(reason: "已有手写简介，已跳过"))
        guard case .failed(let reason) = state.batchSummaryStates[failed.id] else {
            return XCTFail("失败项应记为 failed")
        }
        XCTAssertTrue(reason.contains("500"))
        XCTAssertTrue(reason.contains("boom"))
        XCTAssertEqual(state.batchSummaryStates[stale.id], .succeeded(summary: "简介丙"))
        XCTAssertEqual(state.manifest.skills[ok.id]?.aiSummary, "简介甲")
        XCTAssertEqual(state.manifest.skills[ok.id]?.summaryBasedOnHash, "hash-a")
        XCTAssertEqual(state.manifest.skills[manual.id]?.userSummary, "不要覆盖")
        XCTAssertEqual(state.manifest.skills[manual.id]?.aiSummary, "不要动")
        XCTAssertEqual(state.manifest.skills[manual.id]?.summaryBasedOnHash, "keep")
        XCTAssertNil(state.manifest.skills[failed.id]?.aiSummary)
        XCTAssertEqual(state.manifest.skills[stale.id]?.aiSummary, "简介丙")
        XCTAssertEqual(state.manifest.skills[stale.id]?.summaryBasedOnHash, "hash-c")
        XCTAssertFalse(state.manifest.skills[stale.id]?.isSummaryStale == true)
        XCTAssertEqual(transport.count, 3)
        let bodies = transport.bodiesText.joined(separator: "\n")
        XCTAssertTrue(bodies.contains("文件夹名：a-ok"))
        XCTAssertTrue(bodies.contains("文件夹名：b-fail"))
        XCTAssertTrue(bodies.contains("文件夹名：c-stale"))
        XCTAssertFalse(bodies.contains("文件夹名：m-manual"))
        XCTAssertFalse(state.isRunningBatchSummary)
    }

    @MainActor
    func testBatchCancelMarksRemaining() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = makeSkill(folder: "c-first")
        let second = makeSkill(folder: "c-second")
        let third = makeSkill(folder: "c-third")
        let transport = RecordingTransport(steps: [
            .init(body: try openAIJSON("不该写回"), delayNanoseconds: 300_000_000),
            .init(body: try openAIJSON("第二条")),
            .init(body: try openAIJSON("第三条")),
        ])
        let state = makeState(
            skills: [first, second, third],
            transport: transport,
            defaults: defaults,
            settings: enabledSettings()
        )
        state.saveAPIKey("sk-test", for: .openaiCompatible)
        state.startBatchSummary(skillIDs: [])
        XCTAssertEqual(state.toastMessage, "没有可生成的 Skill")
        XCTAssertFalse(state.isRunningBatchSummary)

        state.startBatchSummary(skillIDs: [first.id, second.id, third.id])
        await waitUntil("第一条进入运行") {
            state.batchSummaryStates[first.id] == .running
        }
        state.cancelBatchSummary()
        XCTAssertFalse(state.isRunningBatchSummary)
        // 比单条延迟更久，取消失败时结果会写回来。
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(state.batchSummaryStates[first.id], .cancelled)
        XCTAssertEqual(state.batchSummaryStates[second.id], .cancelled)
        XCTAssertEqual(state.batchSummaryStates[third.id], .cancelled)
        XCTAssertNil(state.manifest.skills[first.id]?.aiSummary)
        XCTAssertNil(state.manifest.skills[second.id]?.aiSummary)
        XCTAssertNil(state.manifest.skills[third.id]?.aiSummary)
        XCTAssertLessThanOrEqual(transport.count, 1)
        XCTAssertFalse(state.isRunningBatchSummary)
    }

    @MainActor
    func testAPIKeyNeverEntersManifestOrSettings() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let secret = "sk-test-LEAK-9f3a"
        let skill = makeSkill(folder: "leak-check")
        let transport = RecordingTransport(steps: [
            .init(body: try openAIJSON("安全简介")),
        ])
        let state = makeState(
            skills: [skill],
            transport: transport,
            defaults: defaults,
            settings: enabledSettings()
        )
        state.updateAISettings(enabledSettings())
        state.saveAPIKey(secret, for: .openaiCompatible)
        state.generateAISummary(for: skill.id, strategy: .replaceManual)
        await waitUntil("简介写回后检查泄漏") {
            state.manifest.skills[skill.id]?.aiSummary == "安全简介"
        }

        let manifest = String(decoding: try VaultManifestCodec.encode(state.manifest), as: UTF8.self)
        XCTAssertFalse(manifest.contains(secret))
        let settingsData = try XCTUnwrap(defaults.data(forKey: AISummarySettings.userDefaultsKey))
        XCTAssertFalse(String(decoding: settingsData, as: UTF8.self).contains(secret))
        XCTAssertFalse(defaults.dictionaryRepresentation().description.contains(secret))
        XCTAssertEqual(state.loadAPIKey(for: .openaiCompatible), secret)
        let body = transport.bodiesText.joined()
        XCTAssertFalse(body.contains(secret))
        XCTAssertEqual(transport.headerValues("Authorization"), ["Bearer \(secret)"])
    }

    @MainActor
    func testConnectionUsesDraftKeyWithoutSaving() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let transport = RecordingTransport(steps: [
            .init(body: try openAIJSON("OK")),
        ])
        let state = makeState(skills: [], transport: transport, defaults: defaults)
        var draft = enabledSettings()
        draft.isEnabled = false
        state.testAIConnection(draftSettings: draft, draftAPIKey: "draft-key")
        await waitUntil("连接测试结束") { !state.isTestingAIConnection }
        XCTAssertEqual(state.aiConnectionTestMessage, "连接成功：OK")
        XCTAssertFalse(state.hasAPIKey(for: .openaiCompatible))
        XCTAssertEqual(transport.headerValues("Authorization"), ["Bearer draft-key"])
        XCTAssertEqual(transport.count, 1)
    }

    private func makeSettings(provider: AISummaryProvider, baseURL: String) -> AISummarySettings {
        var settings = AISummarySettings()
        settings.provider = provider
        settings.baseURL = baseURL
        return settings
    }

    private func enabledSettings(
        _ provider: AISummaryProvider = .openaiCompatible,
        baseURL: String? = nil,
        model: String? = nil
    ) -> AISummarySettings {
        var settings = AISummarySettings()
        settings.isEnabled = true
        settings.provider = provider
        settings.baseURL = baseURL ?? provider.defaultBaseURL
        settings.model = model ?? provider.defaultModel
        return settings
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let name = "skill-manager-ai-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    private func makeSkill(
        folder: String,
        userSummary: String? = nil,
        aiSummary: String? = nil,
        basedOn: String? = nil,
        current: String? = nil,
        markdown: String = "# skill"
    ) -> SkillItem {
        SkillItem(
            id: folder,
            folderName: folder,
            nativeName: "name-\(folder)",
            nativeDescription: "desc-\(folder)",
            userSummary: userSummary,
            aiSummary: aiSummary,
            summaryBasedOnHash: basedOn,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            currentSkillMarkdownHash: current,
            rawSkillMarkdown: markdown
        )
    }

    private func manifest(skills: [SkillItem]) -> VaultManifest {
        var manifest = VaultManifest.defaultEmpty()
        for skill in skills {
            manifest.skills[skill.id] = skill
        }
        return manifest
    }

    @MainActor
    private func makeState(
        skills: [SkillItem],
        transport: RecordingTransport,
        defaults: UserDefaults,
        settings: AISummarySettings = AISummarySettings()
    ) -> AppState {
        AppState(
            manifest: manifest(skills: skills),
            discoveries: [],
            secretStore: InMemorySecretStore(),
            aiSummaryService: AISummaryService(transport: transport),
            userDefaults: defaults,
            aiSettings: settings
        )
    }

    private func openAIJSON(_ text: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["role": "assistant", "content": text]]],
        ])
    }

    private func jsonBody(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        let object = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap(object as? [String: Any])
    }

    @MainActor
    private func waitUntil(
        _ description: String,
        timeout: TimeInterval = 5,
        _ predicate: () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if predicate() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("超时：\(description)", file: file, line: line)
    }
}

private extension URLRequest {
    var httpBodyText: String? {
        guard let httpBody else { return nil }
        return String(data: httpBody, encoding: .utf8)
    }
}

private final class RecordingTransport: AISummaryTransportProtocol, @unchecked Sendable {
    struct Step: Sendable {
        var status: Int = 200
        var body: Data = Data()
        var delayNanoseconds: UInt64 = 0
        var networkFailure: Bool = false
    }

    private let lock = NSLock()
    private var steps: [Step]
    private(set) var count = 0
    private var bodies: [Data] = []
    private var headers: [[String: String]] = []

    init(steps: [Step] = []) {
        self.steps = steps
    }

    var bodiesText: [String] {
        lock.lock()
        defer { lock.unlock() }
        return bodies.map { String(data: $0, encoding: .utf8) ?? "" }
    }

    func headerValues(_ name: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return headers.compactMap { $0[name] }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let step: Step? = {
            lock.lock()
            defer { lock.unlock() }
            count += 1
            bodies.append(request.httpBody ?? Data())
            var captured: [String: String] = [:]
            for name in ["Authorization", "x-api-key", "anthropic-version", "x-goog-api-key", "Content-Type"] {
                if let value = request.value(forHTTPHeaderField: name) {
                    captured[name] = value
                }
            }
            headers.append(captured)
            guard !steps.isEmpty else { return nil }
            return steps.removeFirst()
        }()
        guard let step else {
            throw AISummaryError.networkError("没有更多脚本响应")
        }
        if step.delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: step.delayNanoseconds)
        }
        if step.networkFailure {
            throw URLError(.cannotConnectToHost)
        }
        let url = request.url ?? URL(string: "https://example.test")!
        guard let response = HTTPURLResponse(
            url: url,
            statusCode: step.status,
            httpVersion: nil,
            headerFields: nil
        ) else {
            throw AISummaryError.networkError("无法构造响应")
        }
        return (step.body, response)
    }
}
