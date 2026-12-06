//
//  OpenAIClient.swift
//  MDWriter
//

import Foundation

// MARK: - OpenAIMessage Models

struct LLMModelResponse: Codable, Sendable {
    let data: [LLMModel]
}

struct LLMModel: Identifiable, Sendable, Codable, Hashable {
    let id: String
    let object: String?
    let ownedBy: String?

    enum CodingKeys: String, CodingKey {
        case id
        case object
        case ownedBy = "owned_by"
    }
}

struct OpenAIMessage: Codable, Sendable {
    let role: String
    let content: String?
    let name: String?
    let toolCallId: String?
    let toolCalls: [OpenAIToolCall]?

    init(
        role: String,
        content: String?,
        name: String? = nil,
        toolCallId: String? = nil,
        toolCalls: [OpenAIToolCall]? = nil
    ) {
        self.role = role
        self.content = content
        self.name = name
        self.toolCallId = toolCallId
        self.toolCalls = toolCalls
    }

    enum CodingKeys: String, CodingKey {
        case role, content, name
        case toolCallId = "tool_call_id"
        case toolCalls = "tool_calls"
    }
}

struct OpenAIToolCall: Codable, Sendable, Identifiable {
    let id: String
    let type: String
    let function: OpenAIFunctionCall
}

struct OpenAIFunctionCall: Codable, Sendable {
    let name: String
    let arguments: String
}

struct OpenAIToolDefinition: Codable, Sendable {
    let type: String
    let function: OpenAIFunctionDefinition

    init(name: String, description: String, parametersData: Data) {
        self.type = "function"
        let params = (try? JSONSerialization.jsonObject(with: parametersData) as? [String: Any]) ?? [:]
        self.function = OpenAIFunctionDefinition(name: name, description: description, parameters: AnyCodable(params))
    }

    init(name: String, description: String, parameters: AnyCodable) {
        self.type = "function"
        self.function = OpenAIFunctionDefinition(name: name, description: description, parameters: parameters)
    }
}

struct OpenAIFunctionDefinition: Codable, Sendable {
    let name: String
    let description: String
    let parameters: AnyCodable
}

// MARK: - AnyCodable Helper

struct AnyCodable: Codable, Sendable {
    let value: AnySendable

    init(_ value: Any) {
        self.value = AnySendable(value)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int.self) {
            value = AnySendable(intVal)
        } else if let doubleVal = try? container.decode(Double.self) {
            value = AnySendable(doubleVal)
        } else if let boolVal = try? container.decode(Bool.self) {
            value = AnySendable(boolVal)
        } else if let stringVal = try? container.decode(String.self) {
            value = AnySendable(stringVal)
        } else if let arrayVal = try? container.decode([AnyCodable].self) {
            value = AnySendable(arrayVal.map { $0.value.raw })
        } else if let dictVal = try? container.decode([String: AnyCodable].self) {
            var d: [String: Any] = [:]
            for (k, v) in dictVal {
                d[k] = v.value.raw
            }
            value = AnySendable(d)
        } else {
            value = AnySendable(NSNull())
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try encodeValue(value.raw, into: &container)
    }

    private func encodeValue(_ val: Any, into container: inout SingleValueEncodingContainer) throws {
        switch val {
        case let intVal as Int:
            try container.encode(intVal)
        case let doubleVal as Double:
            try container.encode(doubleVal)
        case let boolVal as Bool:
            try container.encode(boolVal)
        case let stringVal as String:
            try container.encode(stringVal)
        case let arrayVal as [Any]:
            let codableArray = arrayVal.map { AnyCodable($0) }
            try container.encode(codableArray)
        case let dictVal as [String: Any]:
            let codableDict = dictVal.mapValues { AnyCodable($0) }
            try container.encode(codableDict)
        default:
            try container.encodeNil()
        }
    }
}

struct AnySendable: @unchecked Sendable {
    let raw: Any
    init(_ raw: Any) { self.raw = raw }
}

// MARK: - Protocol Capability Cache

/// Caches whether a given base URL supports `/v1/responses` so `.auto` mode never pays repeated fallback probes.
actor EndpointProtocolCache {
    static let shared = EndpointProtocolCache()

    private var cache: [String: LLMAPIProtocol] = [:]

    func resolvedProtocol(for baseURL: String) -> LLMAPIProtocol? {
        cache[normalize(baseURL)]
    }

    func record(_ resolved: LLMAPIProtocol, for baseURL: String) {
        guard resolved != .auto else { return }
        cache[normalize(baseURL)] = resolved
    }

    func reset(baseURL: String) {
        cache.removeValue(forKey: normalize(baseURL))
    }

    func resetAll() {
        cache.removeAll()
    }

    private func normalize(_ url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }
}

// MARK: - OpenAI Client

/// HTTP client for OpenAI-compatible LLM server endpoints supporting both `/v1/responses` and `/v1/chat/completions`.
final class OpenAIClient: Sendable {
    private let session: URLSession
    private let sseParser = SSEParser()
    private let protocolCache: EndpointProtocolCache

    init(
        session: URLSession = .shared,
        protocolCache: EndpointProtocolCache = .shared
    ) {
        self.session = session
        self.protocolCache = protocolCache
    }

    /// Perform health check against target engine.
    func healthCheck(baseURL: String, provider: LLMProvider, apiKey: String? = nil) async -> Bool {
        let endpoint = normalizeBaseURL(baseURL) + provider.healthCheckPath
        guard let url = URL(string: endpoint) else { return false }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 3.0
        applyAuthHeader(apiKey, to: &request)

        do {
            let (_, response) = try await session.data(for: request)
            if let httpRes = response as? HTTPURLResponse {
                return (200...299).contains(httpRes.statusCode)
            }
            return false
        } catch {
            return false
        }
    }

    /// List available models from LLM server.
    func listModels(baseURL: String, apiKey: String? = nil) async throws -> [LLMModel] {
        let endpoint = normalizeBaseURL(baseURL) + "/v1/models"
        guard let url = URL(string: endpoint) else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 5.0
        applyAuthHeader(apiKey, to: &request)

        let (data, response) = try await session.data(for: request)
        guard let httpRes = response as? HTTPURLResponse, (200...299).contains(httpRes.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let modelRes = try JSONDecoder().decode(LLMModelResponse.self, from: data)
        return modelRes.data
    }

    /// Send streaming completion request, transparently supporting `/v1/responses` and `/v1/chat/completions`.
    func chatCompletionStream(
        baseURL: String,
        model: String,
        messages: [OpenAIMessage],
        tools: [OpenAIToolDefinition]? = nil,
        apiProtocol: LLMAPIProtocol = .auto,
        apiKey: String? = nil,
        maxOutputTokens: Int? = nil
    ) async throws -> AsyncThrowingStream<ChatStreamDelta, Error> {
        let normalizedBase = normalizeBaseURL(baseURL)

        switch apiProtocol {
        case .chatCompletions:
            return try await performChatCompletionsStream(
                baseURL: normalizedBase,
                model: model,
                messages: messages,
                tools: tools,
                apiKey: apiKey,
                maxOutputTokens: maxOutputTokens
            )

        case .responses:
            return try await performResponsesStream(
                baseURL: normalizedBase,
                model: model,
                messages: messages,
                tools: tools,
                apiKey: apiKey,
                maxOutputTokens: maxOutputTokens
            )

        case .auto:
            if let cached = await protocolCache.resolvedProtocol(for: normalizedBase) {
                if cached == .responses {
                    return try await performResponsesStream(
                        baseURL: normalizedBase,
                        model: model,
                        messages: messages,
                        tools: tools,
                        apiKey: apiKey,
                        maxOutputTokens: maxOutputTokens
                    )
                }
                return try await performChatCompletionsStream(
                    baseURL: normalizedBase,
                    model: model,
                    messages: messages,
                    tools: tools,
                    apiKey: apiKey,
                    maxOutputTokens: maxOutputTokens
                )
            }

            do {
                let stream = try await performResponsesStream(
                    baseURL: normalizedBase,
                    model: model,
                    messages: messages,
                    tools: tools,
                    apiKey: apiKey,
                    maxOutputTokens: maxOutputTokens
                )
                await protocolCache.record(.responses, for: normalizedBase)
                return stream
            } catch let error as LLMStreamError {
                if case .httpStatus(let code, _) = error,
                   Self.shouldFallbackToChatCompletions(statusCode: code)
                {
                    await protocolCache.record(.chatCompletions, for: normalizedBase)
                    return try await performChatCompletionsStream(
                        baseURL: normalizedBase,
                        model: model,
                        messages: messages,
                        tools: tools,
                        apiKey: apiKey,
                        maxOutputTokens: maxOutputTokens
                    )
                }
                throw error
            }
        }
    }

    // MARK: - Protocol Request Builders (Internal for Unit Testing)

    static func shouldFallbackToChatCompletions(statusCode: Int) -> Bool {
        statusCode == 400 || statusCode == 404 || statusCode == 405 || statusCode == 501
    }

    func buildChatCompletionsRequestBody(
        model: String,
        messages: [OpenAIMessage],
        tools: [OpenAIToolDefinition]? = nil,
        maxOutputTokens: Int? = nil
    ) throws -> [String: Any] {
        var body: [String: Any] = [
            "model": model,
            "messages": try messagesToDictionaries(messages),
            "stream": true
        ]

        if let tools, !tools.isEmpty {
            body["tools"] = try toolsToDictionaries(tools)
        }
        if let maxOutputTokens, maxOutputTokens > 0 {
            body["max_tokens"] = maxOutputTokens
        }
        return body
    }

    func buildResponsesRequestBody(
        model: String,
        messages: [OpenAIMessage],
        tools: [OpenAIToolDefinition]? = nil,
        maxOutputTokens: Int? = nil
    ) throws -> [String: Any] {
        var instructionsParts: [String] = []
        var inputItems: [[String: Any]] = []

        for message in messages {
            switch message.role {
            case "system", "developer":
                if let text = message.content, !text.isEmpty {
                    instructionsParts.append(text)
                }

            case "tool":
                let callID = message.toolCallId ?? ""
                inputItems.append([
                    "type": "function_call_output",
                    "call_id": callID,
                    "output": message.content ?? ""
                ])

            case "assistant":
                if let text = message.content, !text.isEmpty {
                    inputItems.append([
                        "type": "message",
                        "role": "assistant",
                        "content": text
                    ])
                }
                if let toolCalls = message.toolCalls {
                    for call in toolCalls {
                        inputItems.append([
                            "type": "function_call",
                            "call_id": call.id,
                            "name": call.function.name,
                            "arguments": call.function.arguments
                        ])
                    }
                }

            default:
                inputItems.append([
                    "type": "message",
                    "role": message.role,
                    "content": message.content ?? ""
                ])
            }
        }

        var body: [String: Any] = [
            "model": model,
            "input": inputItems,
            "stream": true
        ]

        if !instructionsParts.isEmpty {
            body["instructions"] = instructionsParts.joined(separator: "\n\n")
        }

        if let tools, !tools.isEmpty {
            body["tools"] = try responsesToolsToDictionaries(tools)
        }

        if let maxOutputTokens, maxOutputTokens > 0 {
            body["max_output_tokens"] = maxOutputTokens
        }

        return body
    }

    // MARK: - Transport Implementations

    private func performChatCompletionsStream(
        baseURL: String,
        model: String,
        messages: [OpenAIMessage],
        tools: [OpenAIToolDefinition]?,
        apiKey: String?,
        maxOutputTokens: Int?
    ) async throws -> AsyncThrowingStream<ChatStreamDelta, Error> {
        let endpoint = baseURL + "/v1/chat/completions"
        guard let url = URL(string: endpoint) else {
            throw URLError(.badURL)
        }

        let requestBody = try buildChatCompletionsRequestBody(
            model: model,
            messages: messages,
            tools: tools,
            maxOutputTokens: maxOutputTokens
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        applyAuthHeader(apiKey, to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)
        request.timeoutInterval = 60.0

        let (bytes, response) = try await session.bytes(for: request)
        guard let httpRes = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200...299).contains(httpRes.statusCode) else {
            let detail = await readErrorBodySnippet(from: bytes)
            throw LLMStreamError.httpStatus(httpRes.statusCode, detail)
        }

        return sseParser.parseStream(bytes: bytes, apiProtocol: .chatCompletions)
    }

    private func performResponsesStream(
        baseURL: String,
        model: String,
        messages: [OpenAIMessage],
        tools: [OpenAIToolDefinition]?,
        apiKey: String?,
        maxOutputTokens: Int?
    ) async throws -> AsyncThrowingStream<ChatStreamDelta, Error> {
        let endpoint = baseURL + "/v1/responses"
        guard let url = URL(string: endpoint) else {
            throw URLError(.badURL)
        }

        let requestBody = try buildResponsesRequestBody(
            model: model,
            messages: messages,
            tools: tools,
            maxOutputTokens: maxOutputTokens
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        applyAuthHeader(apiKey, to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)
        request.timeoutInterval = 60.0

        let (bytes, response) = try await session.bytes(for: request)
        guard let httpRes = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200...299).contains(httpRes.statusCode) else {
            let detail = await readErrorBodySnippet(from: bytes)
            throw LLMStreamError.httpStatus(httpRes.statusCode, detail)
        }

        return sseParser.parseStream(bytes: bytes, apiProtocol: .responses)
    }

    // MARK: - Helpers

    private func normalizeBaseURL(_ baseURL: String) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    private func applyAuthHeader(_ apiKey: String?, to request: inout URLRequest) {
        guard let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return
        }
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    }

    private func readErrorBodySnippet(from bytes: URLSession.AsyncBytes) async -> String? {
        var collected: [UInt8] = []
        collected.reserveCapacity(512)
        do {
            for try await byte in bytes {
                collected.append(byte)
                if collected.count >= 512 { break }
            }
        } catch {
            return nil
        }
        guard !collected.isEmpty else { return nil }
        return String(bytes: collected, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func messagesToDictionaries(_ messages: [OpenAIMessage]) throws -> [[String: Any]] {
        let encoder = JSONEncoder()
        let data = try encoder.encode(messages)
        let json = try JSONSerialization.jsonObject(with: data)
        return (json as? [[String: Any]]) ?? []
    }

    private func toolsToDictionaries(_ tools: [OpenAIToolDefinition]) throws -> [[String: Any]] {
        let encoder = JSONEncoder()
        let data = try encoder.encode(tools)
        let json = try JSONSerialization.jsonObject(with: data)
        return (json as? [[String: Any]]) ?? []
    }

    private func responsesToolsToDictionaries(_ tools: [OpenAIToolDefinition]) throws -> [[String: Any]] {
        let encoder = JSONEncoder()
        return try tools.map { tool in
            let paramData = try encoder.encode(tool.function.parameters)
            let paramObj = (try? JSONSerialization.jsonObject(with: paramData)) ?? [:]
            return [
                "type": tool.type,
                "name": tool.function.name,
                "description": tool.function.description,
                "parameters": paramObj
            ]
        }
    }
}
