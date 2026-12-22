// Created by a

import Foundation

private func normalizedHost(_ host: String) -> String {
    var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if value.hasPrefix("["), value.hasSuffix("]"), value.count >= 2 {
        value.removeFirst()
        value.removeLast()
    }
    return value
}

enum AISummaryProvider: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case openaiCompatible = "openai_compatible"
    case anthropic = "anthropic"
    case gemini = "gemini"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openaiCompatible:
            return "OpenAI 兼容（含 Ollama / DeepSeek）"
        case .anthropic:
            return "Anthropic (Claude)"
        case .gemini:
            return "Google Gemini"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openaiCompatible:
            return "https://api.openai.com/v1"
        case .anthropic:
            return "https://api.anthropic.com"
        case .gemini:
            return "https://generativelanguage.googleapis.com"
        }
    }

    var defaultModel: String {
        switch self {
        case .openaiCompatible:
            return "gpt-4o-mini"
        case .anthropic:
            return "claude-3-5-haiku-latest"
        case .gemini:
            return "gemini-2.5-flash"
        }
    }

    var keychainAccount: String { "api-key-\(rawValue)" }
}

struct AISummarySettings: Equatable, Codable, Sendable {
    static let userDefaultsKey = "aiSummarySettings"

    var isEnabled: Bool = false
    var provider: AISummaryProvider = .openaiCompatible
    var baseURL: String = AISummaryProvider.openaiCompatible.defaultBaseURL
    var model: String = AISummaryProvider.openaiCompatible.defaultModel
    var customPrompt: String = ""

    var allowsEmptyAPIKey: Bool {
        guard provider == .openaiCompatible else { return false }
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host = URLComponents(string: trimmed)?.host else {
            return false
        }

        let normalized = normalizedHost(host)
        return normalized == "localhost" || normalized == "127.0.0.1" || normalized == "::1"
    }

    static func load(from userDefaults: UserDefaults = .standard) -> AISummarySettings {
        guard let data = userDefaults.data(forKey: userDefaultsKey) else {
            return AISummarySettings()
        }
        return (try? JSONDecoder().decode(AISummarySettings.self, from: data)) ?? AISummarySettings()
    }

    func save(to userDefaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        userDefaults.set(data, forKey: Self.userDefaultsKey)
    }
}

struct AISummaryInput: Equatable, Sendable {
    let folderName: String
    let nativeName: String
    let nativeDescription: String
    let rawSkillMarkdown: String
}

enum AISummaryError: Error, Equatable, LocalizedError, Sendable {
    case disabled
    case invalidBaseURL(String)
    case emptyModel
    case missingAPIKey(providerName: String)
    case httpError(statusCode: Int, message: String)
    case invalidResponse(String)
    case emptySummary
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .disabled:
            return "AI 简介未启用"
        case .invalidBaseURL(let value):
            return "Base URL 无效：\(value)"
        case .emptyModel:
            return "模型名为空"
        case .missingAPIKey(let providerName):
            return "缺少 \(providerName) 的 API Key"
        case .httpError(let statusCode, let message):
            return "请求失败（HTTP \(statusCode)）：\(message)"
        case .invalidResponse(let detail):
            return "响应无法解析：\(detail)"
        case .emptySummary:
            return "模型返回了空简介"
        case .networkError(let detail):
            return "网络错误：\(detail)"
        }
    }
}

protocol AISummaryTransportProtocol: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionSummaryTransport: AISummaryTransportProtocol {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AISummaryError.networkError("响应不是 HTTP")
        }
        return (data, http)
    }
}

struct AISummaryService: Sendable {
    static let maxMarkdownCharacters = 4_000
    static let maxSummaryCharacters = 120

    let transport: any AISummaryTransportProtocol

    init(transport: any AISummaryTransportProtocol = URLSessionSummaryTransport()) {
        self.transport = transport
    }

    static func sanitizeSummary(_ raw: String) -> String {
        var text = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var safety = 0
        while safety < 8 {
            safety += 1
            let strippedQuote = stripOneQuotePair(text)
            let strippedPrefix = stripOnePrefix(
                strippedQuote.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            let next = strippedPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
            if next == text {
                break
            }
            text = next
        }
        if text.count > maxSummaryCharacters {
            text = String(text.prefix(maxSummaryCharacters))
        }
        return text
    }

    func makeRequest(
        for input: AISummaryInput,
        settings: AISummarySettings,
        apiKey: String?,
        ignoreEnabledCheck: Bool = false
    ) throws -> URLRequest {
        if !ignoreEnabledCheck, !settings.isEnabled {
            throw AISummaryError.disabled
        }
        let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw AISummaryError.emptyModel
        }
        let url = try Self.endpointURL(baseURL: settings.baseURL, provider: settings.provider, model: model)
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedKey.isEmpty, !settings.allowsEmptyAPIKey {
            throw AISummaryError.missingAPIKey(providerName: settings.provider.displayName)
        }

        let markdown = String(input.rawSkillMarkdown.prefix(Self.maxMarkdownCharacters))
        let systemPrompt = Self.systemPrompt(custom: settings.customPrompt)
        let userPrompt = Self.userPrompt(input, markdown: markdown)
        let body = try Self.requestBody(
            provider: settings.provider,
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        
        switch settings.provider {
        case .openaiCompatible:
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
        case .anthropic:
            request.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini:
            request.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
        }
        return request
    }

    func parseResponse(data: Data, provider: AISummaryProvider) throws -> String {
        let root: [String: Any]
        do {
            let object = try JSONSerialization.jsonObject(with: data)
            guard let dictionary = object as? [String: Any] else {
                throw AISummaryError.invalidResponse("根节点不是对象")
            }
            root = dictionary
        } catch let error as AISummaryError {
            throw error
        } catch {
            throw AISummaryError.invalidResponse("不是 JSON")
        }

        let text: String
        switch provider {
        case .openaiCompatible:
            text = try Self.openAIText(from: root)
        case .anthropic:
            text = try Self.anthropicText(from: root)
        case .gemini:
            text = try Self.geminiText(from: root)
        }
        if text.isEmpty {
            throw AISummaryError.invalidResponse("正文为空")
        }
        return text
    }

    func generateSummary(
        for input: AISummaryInput,
        settings: AISummarySettings,
        apiKey: String?,
        ignoreEnabledCheck: Bool = false
    ) async throws -> String {
        let request = try makeRequest(
            for: input,
            settings: settings,
            apiKey: apiKey,
            ignoreEnabledCheck: ignoreEnabledCheck
        )
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw Self.mapTransportError(error)
        }
        guard (200...299).contains(response.statusCode) else {
            throw AISummaryError.httpError(
                statusCode: response.statusCode,
                message: Self.httpMessage(from: data)
            )
        }
        let parsed = try parseResponse(data: data, provider: settings.provider)
        let summary = Self.sanitizeSummary(parsed)
        guard !summary.isEmpty else {
            throw AISummaryError.emptySummary
        }
        return summary
    }

    func testConnection(settings: AISummarySettings, apiKey: String?) async throws -> String {
        let input = AISummaryInput(
            folderName: "ping",
            nativeName: "连接测试",
            nativeDescription: "确认接口可用",
            rawSkillMarkdown: "ping"
        )
        return try await generateSummary(
            for: input,
            settings: settings,
            apiKey: apiKey,
            ignoreEnabledCheck: true
        )
    }

    private static func systemPrompt(custom: String) -> String {
        let base = "只输出一句简体中文简介，不超过 120 个字。不要标题，不要引号，不要换行。"
        let extra = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !extra.isEmpty else { return base }
        return base + "\n" + extra
    }

    private static func userPrompt(_ input: AISummaryInput, markdown: String) -> String {
        """
        文件夹名：\(input.folderName)
        技能名称：\(input.nativeName)
        原生描述：\(input.nativeDescription)
        SKILL.md：
        \(markdown)
        """
    }

    private static func requestBody(
        provider: AISummaryProvider,
        model: String,
        systemPrompt: String,
        userPrompt: String
    ) throws -> Data {
        let payload: [String: Any]
        switch provider {
        case .openaiCompatible:
            payload = [
                "model": model,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": userPrompt],
                ],
                "temperature": 0.2,
                "max_tokens": 160,
            ]
        case .anthropic:
            payload = [
                "model": model,
                "max_tokens": 160,
                "temperature": 0.2,
                "system": systemPrompt,
                "messages": [
                    ["role": "user", "content": userPrompt],
                ],
            ]
        case .gemini:
            payload = [
                "systemInstruction": [
                    "parts": [["text": systemPrompt]],
                ],
                "contents": [
                    [
                        "role": "user",
                        "parts": [["text": userPrompt]],
                    ],
                ],
                "generationConfig": [
                    "temperature": 0.2,
                    "maxOutputTokens": 160,
                ],
            ]
        }
        guard JSONSerialization.isValidJSONObject(payload) else {
            throw AISummaryError.invalidResponse("无法编码请求")
        }
        return try JSONSerialization.data(withJSONObject: payload)
    }

    private static func endpointURL(baseURL: String, provider: AISummaryProvider, model: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed) else {
            throw AISummaryError.invalidBaseURL(trimmed)
        }
        guard let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host else {
            throw AISummaryError.invalidBaseURL(trimmed)
        }

        var path = components.path
        if path == "/" {
            path = ""
        }
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }

        switch provider {
        case .openaiCompatible:
            path += "/chat/completions"
        case .anthropic:
            if path.hasSuffix("/v1") {
                path += "/messages"
            } else {
                path += "/v1/messages"
            }
        case .gemini:
            let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: ":/?#"))
            let encodedModel = model.addingPercentEncoding(withAllowedCharacters: allowed) ?? model
            if path.hasSuffix("/v1beta") {
                path += "/models/\(encodedModel):generateContent"
            } else {
                path += "/v1beta/models/\(encodedModel):generateContent"
            }
        }
        if !path.hasPrefix("/") {
            path = "/" + path
        }

        let bareHost = normalizedHost(host)
        var origin = "\(scheme)://"
        if bareHost.contains(":") {
            origin += "[\(bareHost)]"
        } else {
            origin += bareHost
        }
        if let port = components.port {
            origin += ":\(port)"
        }
        guard let url = URL(string: origin + path), url.query == nil, url.host != nil else {
            throw AISummaryError.invalidBaseURL(trimmed)
        }
        return url
    }

    private static func openAIText(from root: [String: Any]) throws -> String {
        guard let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw AISummaryError.invalidResponse("缺少 choices")
        }
        if let content = message["content"] as? String {
            return content
        }
        if let parts = message["content"] as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined()
        }
        throw AISummaryError.invalidResponse("缺少 message.content")
    }

    private static func anthropicText(from root: [String: Any]) throws -> String {
        guard let blocks = root["content"] as? [[String: Any]] else {
            throw AISummaryError.invalidResponse("缺少 content")
        }
        return blocks.compactMap { block -> String? in
            let type = block["type"] as? String
            guard type == nil || type == "text" else { return nil }
            return block["text"] as? String
        }.joined()
    }

    private static func geminiText(from root: [String: Any]) throws -> String {
        guard let candidates = root["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            throw AISummaryError.invalidResponse("缺少 candidates")
        }
        return parts.compactMap { $0["text"] as? String }.joined()
    }

    private static func httpMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = json["error"] as? [String: Any],
               let message = error["message"] as? String,
               !message.isEmpty {
                return Self.clip(message)
            }
            if let error = json["error"] as? String, !error.isEmpty {
                return Self.clip(error)
            }
            if let message = json["message"] as? String, !message.isEmpty {
                return Self.clip(message)
            }
        }
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty {
            return "请求失败"
        }
        return Self.clip(text)
    }

    private static func clip(_ text: String) -> String {
        if text.count <= 200 {
            return text
        }
        return String(text.prefix(200))
    }

    private static func mapTransportError(_ error: Error) -> Error {
        if error is AISummaryError || error is CancellationError {
            return error
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return CancellationError()
        }
        return AISummaryError.networkError(error.localizedDescription)
    }

    private static func stripOneQuotePair(_ text: String) -> String {
        guard let first = text.first, let last = text.last, text.count >= 2 else {
            return text
        }
        let pairs: [(Character, Character)] = [
            ("\"", "\""),
            ("'", "'"),
            ("「", "」"),
            ("『", "』"),
            ("“", "”"),
            ("‘", "’"),
        ]
        for (open, close) in pairs where first == open && last == close {
            return String(text.dropFirst().dropLast())
        }
        return text
    }

    private static func stripOnePrefix(_ text: String) -> String {
        let prefixes = ["简介：", "摘要："]
        for prefix in prefixes where text.hasPrefix(prefix) {
            return String(text.dropFirst(prefix.count))
        }
        if text.lowercased().hasPrefix("summary:") {
            return String(text.dropFirst("summary:".count))
        }
        return text
    }
}
