//
//  MDWriterInvariantTests.swift
//  Executable Swift 6 unit test harness for core pure-Swift MDWriter types.
//

import Foundation
import SwiftUI

@MainActor
private var failures: [String] = []

@MainActor
private func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if !condition() {
        failures.append("\(file):\(line) — \(message)")
    }
}

@MainActor
private func runAppThemeTests() {
    expect(AppTheme.allCases.count == 3, "AppTheme should expose system, light, dark")
    expect(AppTheme.system.colorScheme == nil, "AppTheme.system must return nil ColorScheme")
    expect(AppTheme.light.colorScheme == .light, "AppTheme.light must return .light")
    expect(AppTheme.dark.colorScheme == .dark, "AppTheme.dark must return .dark")
    expect(AppTheme.system.nsAppearance == nil, "AppTheme.system must return nil NSAppearance")
    expect(AppTheme.light.nsAppearance?.name == .aqua, "AppTheme.light must map to .aqua")
    expect(AppTheme.dark.nsAppearance?.name == .darkAqua, "AppTheme.dark must map to .darkAqua")
    expect(!AppTheme.light.isDark(in: .dark), "AppTheme.light must stay light regardless of environment")
    expect(AppTheme.dark.isDark(in: .light), "AppTheme.dark must stay dark regardless of environment")
    expect(AppTheme.system.isDark(in: .dark), "AppTheme.system must follow dark environment")
    expect(!AppTheme.system.isDark(in: .light), "AppTheme.system must follow light environment")
}

@MainActor
private func runExportStyleTests() {
    let expectedRawValues = Set(["Swiss", "Academic", "Manuscript", "Editorial", "Business", "Editor Theme"])
    let actualRawValues = Set(ExportStyle.allCases.map(\.rawValue))
    expect(expectedRawValues.isSubset(of: actualRawValues), "Missing core ExportStyle cases: \(expectedRawValues.subtracting(actualRawValues))")

    expect(abs(ExportPaperSize.a4.sizeInPoints.width - 595.28) < 0.01, "A4 width must be 595.28 pt")
    expect(abs(ExportPaperSize.a4.sizeInPoints.height - 841.89) < 0.01, "A4 height must be 841.89 pt")
    expect(ExportPaperSize.a4.cssPageSize == "A4", "A4 CSS @page size must be A4")

    expect(abs(ExportPaperSize.usLetter.sizeInPoints.width - 612.0) < 0.01, "US Letter width must be 612 pt")
    expect(abs(ExportPaperSize.usLetter.sizeInPoints.height - 792.0) < 0.01, "US Letter height must be 792 pt")
    expect(ExportPaperSize.usLetter.cssPageSize == "letter", "US Letter CSS @page size must be letter")
}

@MainActor
private func runLLMProviderTests() {
    expect(LLMProvider.allCases.count >= 7, "LLMProvider should keep all built-in local HTTP providers")
    for provider in LLMProvider.allCases {
        expect(provider.defaultBaseURL.hasPrefix("http://"), "\(provider.rawValue) must use out-of-process HTTP endpoint")
        expect(provider.defaultPort > 0 && provider.defaultPort < 65536, "\(provider.rawValue) port out of range")
        expect(provider.modelsPath == "/v1/models", "\(provider.rawValue) modelsPath should be /v1/models")
        expect(provider.responsesPath == "/v1/responses", "\(provider.rawValue) responsesPath should be /v1/responses")
    }
    expect(LLMProvider.ollama.healthCheckPath == "/", "Ollama healthCheckPath must be /")
    expect(LLMProvider.llamaCpp.healthCheckPath == "/health", "llama.cpp healthCheckPath must be /health")
    expect(LLMAPIProtocol.allCases.count == 3, "LLMAPIProtocol must expose auto, responses, chatCompletions")
}

@MainActor
private func runImageManagerSecurityTests() {
    let manager = ImageManager.shared
    let hostilePaths = [
        "../etc/passwd",
        "../../Library/Preferences/com.apple.finder.plist",
        "%2e%2e/secret.png",
        "file:///etc/hosts",
        "/etc/hosts",
    ]
    for path in hostilePaths {
        expect(manager.fileURL(for: path) == nil, "ImageManager must reject unsafe path: \(path)")
    }
}

@MainActor
private func runSSEParserDualProtocolTests() {
    let parser = SSEParser()
    let delta = ChatStreamDelta(content: "hello", reasoningContent: "think", toolCalls: nil, finishReason: "stop")
    expect(delta.content == "hello", "ChatStreamDelta.content mismatch")
    expect(delta.reasoningContent == "think", "ChatStreamDelta.reasoningContent mismatch")
    expect(delta.finishReason == "stop", "ChatStreamDelta.finishReason mismatch")

    // 1. Chat Completions delta parsing
    var chatState = ResponsesStreamState()
    let chatJSON = Data(#"{"choices":[{"delta":{"content":"Hi","reasoning_content":"Plan"},"finish_reason":null}]}"#.utf8)
    let parsedChat = try? parser.parseEvent(eventType: nil, payload: chatJSON, apiProtocol: .chatCompletions, state: &chatState)
    expect(parsedChat?.content == "Hi", "Chat Completions content delta mismatch")
    expect(parsedChat?.reasoningContent == "Plan", "Chat Completions reasoning_content delta mismatch")

    // 2. Responses API text, reasoning, tool_calls, and completion sequence
    var respState = ResponsesStreamState()
    let textJSON = Data(#"{"type":"response.output_text.delta","delta":"World"}"#.utf8)
    let textDelta = try? parser.parseEvent(eventType: "response.output_text.delta", payload: textJSON, apiProtocol: .responses, state: &respState)
    expect(textDelta?.content == "World", "Responses output_text.delta mismatch")

    let reasoningJSON = Data(#"{"type":"response.reasoning_summary_text.delta","delta":"Step 1"}"#.utf8)
    let reasoningDelta = try? parser.parseEvent(eventType: "response.reasoning_summary_text.delta", payload: reasoningJSON, apiProtocol: .responses, state: &respState)
    expect(reasoningDelta?.reasoningContent == "Step 1", "Responses reasoning_summary_text.delta mismatch")

    let itemAddedJSON = Data(#"{"type":"response.output_item.added","output_index":0,"item":{"id":"fc_1","type":"function_call","call_id":"call_abc","name":"search_notes","arguments":""}}"#.utf8)
    let addedDelta = try? parser.parseEvent(eventType: "response.output_item.added", payload: itemAddedJSON, apiProtocol: .responses, state: &respState)
    expect(addedDelta?.toolCalls?.first?.id == "call_abc", "Responses function_call call_id mismatch")
    expect(addedDelta?.toolCalls?.first?.function?.name == "search_notes", "Responses function_call name mismatch")

    let argsDeltaJSON = Data(#"{"type":"response.function_call_arguments.delta","output_index":0,"delta":"{\"query\":\"mlx\"}"}"#.utf8)
    let argsDelta = try? parser.parseEvent(eventType: "response.function_call_arguments.delta", payload: argsDeltaJSON, apiProtocol: .responses, state: &respState)
    expect(argsDelta?.toolCalls?.first?.function?.arguments == #"{"query":"mlx"}"#, "Responses function_call_arguments.delta mismatch")

    let completedJSON = Data(#"{"type":"response.completed","response":{"status":"completed"}}"#.utf8)
    let completedDelta = try? parser.parseEvent(eventType: "response.completed", payload: completedJSON, apiProtocol: .responses, state: &respState)
    expect(completedDelta?.finishReason == "tool_calls", "Responses completed after tool_calls must report tool_calls")
    expect(respState.didFinish, "Responses state.didFinish must become true on response.completed")

    // 3. Responses API error propagation
    let failedJSON = Data(#"{"type":"response.failed","response":{"error":{"message":"Quota exceeded"}}}"#.utf8)
    var caughtError = false
    do {
        _ = try parser.parseEvent(eventType: "response.failed", payload: failedJSON, apiProtocol: .responses, state: &respState)
    } catch let error as LLMStreamError {
        caughtError = (error == .serverError("Quota exceeded"))
    } catch {
        caughtError = false
    }
    expect(caughtError, "Responses response.failed must throw LLMStreamError.serverError")
}

@MainActor
private func runOpenAIResponsesRequestTests() async {
    let client = OpenAIClient()
    let messages = [
        OpenAIMessage(role: "system", content: "You are a concise writing assistant."),
        OpenAIMessage(role: "user", content: "Find notes about Swift"),
        OpenAIMessage(
            role: "assistant",
            content: nil,
            toolCalls: [
                OpenAIToolCall(
                    id: "call_42",
                    type: "function",
                    function: OpenAIFunctionCall(name: "search_notes", arguments: #"{"query":"Swift"}"#)
                )
            ]
        ),
        OpenAIMessage(role: "tool", content: "Found 2 notes", name: "search_notes", toolCallId: "call_42"),
    ]
    let tool = OpenAIToolDefinition(
        name: "search_notes",
        description: "Search notes",
        parametersData: Data(#"{"type":"object","properties":{"query":{"type":"string"}}}"#.utf8)
    )

    let body = try? client.buildResponsesRequestBody(
        model: "qwen2.5",
        messages: messages,
        tools: [tool],
        maxOutputTokens: 128
    )
    expect(body?["model"] as? String == "qwen2.5", "Responses request model mismatch")
    expect(body?["instructions"] as? String == "You are a concise writing assistant.", "Responses instructions extraction mismatch")
    expect(body?["max_output_tokens"] as? Int == 128, "Responses max_output_tokens mismatch")

    let inputItems = body?["input"] as? [[String: Any]] ?? []
    expect(inputItems.count == 3, "Responses input should contain user message, function_call, and function_call_output")
    expect(inputItems.count == 3 && (inputItems[1]["type"] as? String) == "function_call", "Second input item must be function_call")
    expect(inputItems.count == 3 && (inputItems[2]["type"] as? String) == "function_call_output", "Third input item must be function_call_output")

    let toolsArray = body?["tools"] as? [[String: Any]] ?? []
    expect(toolsArray.first?["name"] as? String == "search_notes", "Responses tool schema must be flattened with top-level name")

    expect(OpenAIClient.shouldFallbackToChatCompletions(statusCode: 404), "HTTP 404 must trigger chat/completions fallback")
    expect(OpenAIClient.shouldFallbackToChatCompletions(statusCode: 405), "HTTP 405 must trigger chat/completions fallback")
    expect(!OpenAIClient.shouldFallbackToChatCompletions(statusCode: 401), "HTTP 401 auth error must NOT silently fallback")

    let cache = EndpointProtocolCache()
    await cache.record(.chatCompletions, for: "http://localhost:11434/")
    let cached = await cache.resolvedProtocol(for: "http://localhost:11434")
    expect(cached == .chatCompletions, "EndpointProtocolCache must normalize trailing slash and return cached protocol")
}

@MainActor
private func runLocalModelManagerSecurityTests() {
    expect(LocalModelManager.safeRelativeModelFilename("model.safetensors") == "model.safetensors", "Valid safetensors filename must pass")
    expect(LocalModelManager.safeRelativeModelFilename("../evil.safetensors") == nil, "Parent traversal filename must be rejected")
    expect(LocalModelManager.safeRelativeModelFilename("/etc/passwd") == nil, "Absolute path must be rejected")
    expect(LocalModelManager.safeRelativeModelFilename("%2e%2e/config.json") == nil, "URL-encoded traversal must be rejected")

    expect(LocalModelManager.isRequiredModelFile("config.json"), "config.json must be downloaded")
    expect(LocalModelManager.isRequiredModelFile("model.safetensors"), "model.safetensors must be downloaded")
    expect(!LocalModelManager.isRequiredModelFile("README.md"), "README.md should be skipped")
    expect(!LocalModelManager.isRequiredModelFile(".gitattributes"), "Hidden dotfiles should be skipped")

    let digest = LocalModelManager.sha256Hex(of: Data("mdwriter".utf8))
    expect(digest.count == 64, "SHA-256 hex digest must be 64 characters")
    expect(MDWriterInferenceServiceConstants.serviceName == "listentotherain.MDWriter.InferenceService", "XPC service name constant mismatch")
    expect(BuiltInOfflineModel.allCases.count == 2, "BuiltInOfflineModel must expose Qwen3-0.6B and Qwen3.5-0.8B")
    expect(BuiltInOfflineModel.qwen3Point6B.repoID == "mlx-community/Qwen3-0.6B-4bit", "Qwen3-0.6B repoID mismatch")
    expect(BuiltInOfflineModel.qwen35Point8B.repoID == "mlx-community/Qwen3.5-0.8B-MLX-4bit", "Qwen3.5-0.8B repoID mismatch")
}

@MainActor
private func runAppleIntelligenceAvailabilityTests() {
    expect(
        AppleIntelligenceAvailability.standardIconName == "apple.intelligence",
        "Apple Intelligence must use the standard apple.intelligence SF Symbol"
    )

    // Available state
    expect(AppleIntelligenceAvailability.available.isAvailable, ".available must report isAvailable == true")
    expect(
        AppleIntelligenceAvailability.available.unavailableDetail.isEmpty,
        ".available must not expose an unavailable detail string"
    )
    expect(
        !AppleIntelligenceAvailability.available.statusTitle.isEmpty,
        ".available must expose a non-empty statusTitle"
    )

    // Unavailable states
    let unavailableStates: [AppleIntelligenceAvailability] = [
        .deviceNotEligible,
        .notEnabledInSettings,
        .modelNotReady,
        .unsupportedOS,
    ]
    for state in unavailableStates {
        expect(!state.isAvailable, "\(state) must report isAvailable == false")
        expect(!state.statusTitle.isEmpty, "\(state) must expose a non-empty statusTitle")
        expect(!state.unavailableDetail.isEmpty, "\(state) must expose a non-empty unavailableDetail")
    }

    // Distinct states must not be equal
    expect(
        AppleIntelligenceAvailability.available != .unsupportedOS,
        ".available and .unsupportedOS must be distinct"
    )
}

@MainActor
private func runNoteSummaryFormatterTests() {
    let markdown = """
    # Heading One

    ## Subheading
      First summary line with **bold** text.

    Second summary line.
    Third line must not be included.
    """
    let summary = NoteSummaryFormatter.extractPlainSummary(from: markdown)
    expect(
        summary == "First summary line with **bold** text. Second summary line.",
        "extractPlainSummary should skip headings/blank lines and stop after 2 lines, got: \(summary)"
    )

    let longLine = "# Title\n" + String(repeating: "a", count: 500) + "\nSecond line"
    let truncated = NoteSummaryFormatter.extractPlainSummary(from: longLine, maxLines: 2, maxCharacters: 120)
    expect(
        truncated.count == 120,
        "extractPlainSummary should cap character length at 120, got \(truncated.count)"
    )

    let emptyHeadings = "# Only Heading\n\n## Another Heading\n   "
    expect(
        NoteSummaryFormatter.extractPlainSummary(from: emptyHeadings).isEmpty,
        "extractPlainSummary should return empty string when only headings/whitespace exist"
    )

    let cache = NoteSummaryCache()
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
    var computeCount = 0
    let first = cache.entry(noteKey: "note-1", modifiedAt: t0, contentLength: markdown.utf8.count) {
        computeCount += 1
        return markdown
    }
    let second = cache.entry(noteKey: "note-1", modifiedAt: t0, contentLength: markdown.utf8.count) {
        computeCount += 1
        return markdown
    }
    expect(computeCount == 1, "NoteSummaryCache must hit cache for identical note metadata")
    expect(first.plain == second.plain, "Cached summary must match original")

    let updated = cache.entry(
        noteKey: "note-1",
        modifiedAt: t0.addingTimeInterval(1),
        contentLength: markdown.utf8.count
    ) {
        computeCount += 1
        return "Updated paragraph"
    }
    expect(computeCount == 2, "NoteSummaryCache must invalidate when modifiedAt changes")
    expect(updated.plain == "Updated paragraph", "Updated summary should reflect new content")
}

@main
@MainActor
struct MDWriterInvariantTestRunner {
    static func main() async {
        runAppThemeTests()
        runExportStyleTests()
        runLLMProviderTests()
        runImageManagerSecurityTests()
        runSSEParserDualProtocolTests()
        await runOpenAIResponsesRequestTests()
        runLocalModelManagerSecurityTests()
        runAppleIntelligenceAvailabilityTests()
        runNoteSummaryFormatterTests()

        if failures.isEmpty {
            print("[PASS] All MDWriter Swift 6 invariant unit tests passed.")
        } else {
            for failure in failures {
                fputs("[FAIL] \(failure)\n", stderr)
            }
            exit(1)
        }
    }
}
