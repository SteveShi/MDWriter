//
//  SSEParser.swift
//  MDWriter
//

import Foundation

/// Structured stream and HTTP error surfaced by OpenAI-compatible SSE endpoints.
enum LLMStreamError: LocalizedError, Sendable, Equatable {
    case serverError(String)
    case httpStatus(Int, String?)

    var errorDescription: String? {
        switch self {
        case .serverError(let message):
            return message
        case .httpStatus(let code, let detail):
            if let detail, !detail.isEmpty {
                return "HTTP \(code): \(detail)"
            }
            return "HTTP \(code)"
        }
    }
}

/// Data structure representing incremental content, reasoning, or tool call updates from OpenAI-compatible SSE streams.
struct ChatStreamDelta: Sendable {
    let content: String?
    let reasoningContent: String?
    let toolCalls: [ToolCallDelta]?
    let finishReason: String?
}

struct ToolCallDelta: Sendable, Codable, Equatable {
    let index: Int
    let id: String?
    let type: String?
    let function: FunctionDelta?
}

struct FunctionDelta: Sendable, Codable, Equatable {
    let name: String?
    let arguments: String?
}

/// Per-stream accumulator for OpenAI `/v1/responses` stateful tool call metadata.
struct ResponsesStreamState: Sendable {
    var toolCallIDs: [Int: String] = [:]
    var toolCallNames: [Int: String] = [:]
    var hasToolCalls: Bool = false
    var didFinish: Bool = false

    init() {}
}

// MARK: - Internal Chat Completions SSE Models

private struct SSEServerResponse: Codable {
    let choices: [SSEServerChoice]?
    let error: SSEErrorPayload?
}

private struct SSEServerChoice: Codable {
    let delta: SSEServerDelta?
    let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case delta
        case finishReason = "finish_reason"
    }
}

private struct SSEServerDelta: Codable {
    let content: String?
    let reasoningContent: String?
    let reasoning: String?
    let toolCalls: [ToolCallDelta]?

    enum CodingKeys: String, CodingKey {
        case content
        case reasoningContent = "reasoning_content"
        case reasoning
        case toolCalls = "tool_calls"
    }
}

private struct SSEErrorPayload: Codable {
    let message: String?
}

// MARK: - Internal Responses API SSE Models

private struct ResponsesSSEEvent: Codable {
    let type: String?
    let delta: String?
    let outputIndex: Int?
    let itemId: String?
    let callId: String?
    let name: String?
    let item: ResponsesSSEItem?
    let response: ResponsesSSEResponseObject?
    let error: SSEErrorPayload?

    enum CodingKeys: String, CodingKey {
        case type
        case delta
        case outputIndex = "output_index"
        case itemId = "item_id"
        case callId = "call_id"
        case name
        case item
        case response
        case error
    }
}

private struct ResponsesSSEItem: Codable {
    let id: String?
    let type: String?
    let callId: String?
    let name: String?
    let arguments: String?

    enum CodingKeys: String, CodingKey {
        case id
        case type
        case callId = "call_id"
        case name
        case arguments
    }
}

private struct ResponsesSSEResponseObject: Codable {
    let status: String?
    let error: SSEErrorPayload?
}

// MARK: - SSE Parser

/// Unified parser for Server-Sent Events (SSE) from both OpenAI `/v1/chat/completions` and `/v1/responses`.
final class SSEParser: Sendable {
    private let decoder = JSONDecoder()

    /// Parses an incoming URLSession AsyncBytes stream into a stream of `ChatStreamDelta`.
    func parseStream(
        bytes: URLSession.AsyncBytes,
        apiProtocol: LLMAPIProtocol = .chatCompletions
    ) -> AsyncThrowingStream<ChatStreamDelta, Error> {
        AsyncThrowingStream { continuation in
            Task {
                var state = ResponsesStreamState()
                var currentEventType: String? = nil

                do {
                    for try await rawLine in bytes.lines {
                        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.isEmpty {
                            currentEventType = nil
                            continue
                        }

                        if trimmed.hasPrefix("event:") {
                            let eventName = trimmed.dropFirst(6).trimmingCharacters(in: .whitespaces)
                            currentEventType = eventName.isEmpty ? nil : eventName
                            continue
                        }

                        guard trimmed.hasPrefix("data:") else { continue }

                        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" {
                            break
                        }

                        guard let data = payload.data(using: .utf8) else {
                            currentEventType = nil
                            continue
                        }

                        if let delta = try self.parseEvent(
                            eventType: currentEventType,
                            payload: data,
                            apiProtocol: apiProtocol,
                            state: &state
                        ) {
                            continuation.yield(delta)
                        }
                        currentEventType = nil

                        if state.didFinish {
                            break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Pure deterministic single-event parser shared by live streaming and offline Swift 6 unit tests.
    func parseEvent(
        eventType: String?,
        payload: Data,
        apiProtocol: LLMAPIProtocol,
        state: inout ResponsesStreamState
    ) throws -> ChatStreamDelta? {
        if apiProtocol == .responses {
            return try parseResponsesEvent(eventType: eventType, payload: payload, state: &state)
        }

        if let chatDelta = try parseChatCompletionsEvent(payload: payload) {
            return chatDelta
        }

        // Auto mode fallback: inspect Responses event envelope if choices[] was absent
        if apiProtocol == .auto {
            return try parseResponsesEvent(eventType: eventType, payload: payload, state: &state)
        }

        return nil
    }

    // MARK: - Protocol-Specific Decoders

    private func parseChatCompletionsEvent(payload: Data) throws -> ChatStreamDelta? {
        guard let response = try? decoder.decode(SSEServerResponse.self, from: payload) else {
            return nil
        }

        if let errMsg = response.error?.message, !errMsg.isEmpty {
            throw LLMStreamError.serverError(errMsg)
        }

        guard let choice = response.choices?.first else {
            return nil
        }

        let reasoningChunk = choice.delta?.reasoningContent ?? choice.delta?.reasoning
        return ChatStreamDelta(
            content: choice.delta?.content,
            reasoningContent: reasoningChunk,
            toolCalls: choice.delta?.toolCalls,
            finishReason: choice.finishReason
        )
    }

    private func parseResponsesEvent(
        eventType: String?,
        payload: Data,
        state: inout ResponsesStreamState
    ) throws -> ChatStreamDelta? {
        guard let event = try? decoder.decode(ResponsesSSEEvent.self, from: payload) else {
            return nil
        }

        let resolvedType = event.type ?? eventType ?? ""
        switch resolvedType {
        case "response.output_text.delta":
            guard let text = event.delta, !text.isEmpty else { return nil }
            return ChatStreamDelta(content: text, reasoningContent: nil, toolCalls: nil, finishReason: nil)

        case "response.reasoning_summary_text.delta",
             "response.reasoning_text.delta",
             "response.reasoning.delta":
            guard let reasoning = event.delta, !reasoning.isEmpty else { return nil }
            return ChatStreamDelta(content: nil, reasoningContent: reasoning, toolCalls: nil, finishReason: nil)

        case "response.output_item.added":
            guard let item = event.item, item.type == "function_call" else { return nil }
            let idx = event.outputIndex ?? state.toolCallIDs.count
            let callID = item.callId ?? item.id ?? "call_\(idx)"
            let fnName = item.name ?? ""
            state.toolCallIDs[idx] = callID
            state.toolCallNames[idx] = fnName
            state.hasToolCalls = true
            let toolDelta = ToolCallDelta(
                index: idx,
                id: callID,
                type: "function",
                function: FunctionDelta(name: fnName.isEmpty ? nil : fnName, arguments: item.arguments ?? "")
            )
            return ChatStreamDelta(content: nil, reasoningContent: nil, toolCalls: [toolDelta], finishReason: nil)

        case "response.function_call_arguments.delta":
            guard let argsChunk = event.delta, !argsChunk.isEmpty else { return nil }
            let idx = event.outputIndex ?? 0
            state.hasToolCalls = true
            let toolDelta = ToolCallDelta(
                index: idx,
                id: event.callId ?? state.toolCallIDs[idx],
                type: nil,
                function: FunctionDelta(name: nil, arguments: argsChunk)
            )
            return ChatStreamDelta(content: nil, reasoningContent: nil, toolCalls: [toolDelta], finishReason: nil)

        case "response.completed":
            state.didFinish = true
            let reason = state.hasToolCalls ? "tool_calls" : "stop"
            return ChatStreamDelta(content: nil, reasoningContent: nil, toolCalls: nil, finishReason: reason)

        case "response.failed", "error":
            let message = event.error?.message
                ?? event.response?.error?.message
                ?? "Server returned a streaming error."
            throw LLMStreamError.serverError(message)

        default:
            return nil
        }
    }
}
