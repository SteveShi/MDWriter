//
//  MLXInferenceWorker.swift
//  MDWriterInferenceService
//
//  Out-of-process Apple Silicon MLX inference runtime for zero-config offline Ghost Text.
//  Runs exclusively inside MDWriterInferenceService.xpc so GPU OOM or crashes never affect MDWriter.app.
//

import Darwin
import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers

// MARK: - Local Offline Tokenizer Loader (mlx-swift-lm 3.x)

private struct LocalTokenizerBridge: MLXLMCommon.Tokenizer {
    private let upstream: any Tokenizers.Tokenizer

    init(_ upstream: any Tokenizers.Tokenizer) {
        self.upstream = upstream
    }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? {
        upstream.convertTokenToId(token)
    }

    func convertIdToToken(_ id: Int) -> String? {
        upstream.convertIdToToken(id)
    }

    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(
                messages: messages,
                tools: tools,
                additionalContext: additionalContext
            )
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}

private struct LocalTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        let upstream = try await Tokenizers.AutoTokenizer.from(modelFolder: directory)
        return LocalTokenizerBridge(upstream)
    }
}

// MARK: - XPC Handler

final class MLXInferenceServiceHandler: NSObject, MDWriterInferenceXPCProtocol, @unchecked Sendable {
    private let worker = MLXInferenceWorker()

    func loadModel(
        atPath path: String,
        idleTimeoutSeconds: Double,
        reply: @escaping (Bool, String?) -> Void
    ) {
        let box = SendableReplyBool(reply)
        Task {
            do {
                try await worker.loadModel(atPath: path, idleTimeoutSeconds: idleTimeoutSeconds)
                box.call(true, nil)
            } catch {
                box.call(false, error.localizedDescription)
            }
        }
    }

    func predictCompletion(
        prefix: String,
        suffix: String,
        maxTokens: Int,
        temperature: Double,
        requestID: String,
        reply: @escaping (String?, String?) -> Void
    ) {
        let box = SendableReplyText(reply)
        Task {
            do {
                let text = try await worker.predictCompletion(
                    prefix: prefix,
                    suffix: suffix,
                    maxTokens: maxTokens,
                    temperature: temperature,
                    requestID: requestID
                )
                box.call(text, nil)
            } catch is CancellationError {
                box.call(nil, nil)
            } catch {
                box.call(nil, error.localizedDescription)
            }
        }
    }

    func cancelPrediction(requestID: String) {
        Task {
            await worker.cancelPrediction(requestID: requestID)
        }
    }

    func unloadModel(reply: @escaping () -> Void) {
        let box = SendableReplyVoid(reply)
        Task {
            await worker.unloadModel()
            box.call()
        }
    }

    func healthStatus(reply: @escaping (Bool, Int64, String?) -> Void) {
        let box = SendableReplyHealth(reply)
        Task {
            let status = await worker.healthStatus()
            box.call(status.isLoaded, status.residentBytes, status.loadedPath)
        }
    }
}

private struct SendableReplyBool: @unchecked Sendable {
    let call: (Bool, String?) -> Void
    init(_ call: @escaping (Bool, String?) -> Void) { self.call = call }
}

private struct SendableReplyText: @unchecked Sendable {
    let call: (String?, String?) -> Void
    init(_ call: @escaping (String?, String?) -> Void) { self.call = call }
}

private struct SendableReplyVoid: @unchecked Sendable {
    let call: () -> Void
    init(_ call: @escaping () -> Void) { self.call = call }
}

private struct SendableReplyHealth: @unchecked Sendable {
    let call: (Bool, Int64, String?) -> Void
    init(_ call: @escaping (Bool, Int64, String?) -> Void) { self.call = call }
}

// MARK: - MLX Actor Worker

actor MLXInferenceWorker {
    private var modelContainer: ModelContainer?
    private var loadedModelPath: String?
    private var idleTimeoutSeconds: Double = 300.0
    private var idleUnloadTask: Task<Void, Never>?
    private var activeTasks: [String: Task<String, Error>] = [:]

    private static let stopCharacters: Set<Character> = ["\n", "\r", "。", "！", "？", "!", "?"]

    func loadModel(atPath path: String, idleTimeoutSeconds: Double) async throws {
        self.idleTimeoutSeconds = max(60.0, idleTimeoutSeconds)

        if loadedModelPath == path, modelContainer != nil {
            resetIdleTimer()
            return
        }

        let directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        guard FileManager.default.fileExists(atPath: directoryURL.path) else {
            throw NSError(
                domain: "MDWriterInferenceService",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Model directory not found at \(path)"]
            )
        }

        // Constrain MLX GPU buffer cache so the micro-model stays compact in unified memory.
        MLX.Memory.cacheLimit = 128 * 1024 * 1024

        let container = try await LLMModelFactory.shared.loadContainer(
            from: directoryURL,
            using: LocalTokenizerLoader()
        )

        self.modelContainer = container
        self.loadedModelPath = path
        resetIdleTimer()
    }

    func predictCompletion(
        prefix: String,
        suffix: String,
        maxTokens: Int,
        temperature: Double,
        requestID: String
    ) async throws -> String {
        guard let container = modelContainer else {
            throw NSError(
                domain: "MDWriterInferenceService",
                code: 412,
                userInfo: [NSLocalizedDescriptionKey: "Offline micro-model is not loaded."]
            )
        }

        resetIdleTimer()

        // Cancel previous stale predictions to keep single-stream GPU utilization responsive.
        for (existingID, existingTask) in activeTasks where existingID != requestID {
            existingTask.cancel()
        }
        activeTasks.removeAll()

        let clampedTokens = max(8, min(maxTokens, 48))
        let clampedTemp = Float(max(0.0, min(temperature, 1.0)))
        let prompt = buildCompletionPrompt(prefix: prefix, suffix: suffix)

        let generationTask = Task<String, Error> {
            try await container.perform { context in
                let userInput = UserInput(
                    chat: [
                        .system("Continue the user's writing with ONLY the immediate next 8 to 24 characters or a single short clause. Do not repeat any text from the prefix. Do not wrap in quotes, think tags, or add explanations. /no_think"),
                        .user(prompt)
                    ],
                    additionalContext: ["enable_thinking": false]
                )
                let lmInput = try await context.processor.prepare(input: userInput)
                let parameters = GenerateParameters(
                    maxTokens: clampedTokens,
                    temperature: clampedTemp,
                    topP: 0.9,
                    repetitionPenalty: 1.08
                )

                var generated = ""
                let stream = try MLXLMCommon.generate(
                    input: lmInput,
                    parameters: parameters,
                    context: context
                )

                for await generation in stream {
                    try Task.checkCancellation()
                    if let chunk = generation.chunk {
                        generated += chunk
                        if generated.count >= 48 || Self.containsSentenceBoundary(generated) {
                            break
                        }
                    }
                }

                return Self.sanitizeCompletion(generated, prefix: prefix)
            }
        }

        activeTasks[requestID] = generationTask
        defer { activeTasks.removeValue(forKey: requestID) }
        return try await generationTask.value
    }

    func cancelPrediction(requestID: String) {
        activeTasks[requestID]?.cancel()
        activeTasks.removeValue(forKey: requestID)
    }

    func unloadModel() {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        for (_, task) in activeTasks {
            task.cancel()
        }
        activeTasks.removeAll()
        modelContainer = nil
        loadedModelPath = nil
        MLX.Memory.clearCache()
    }

    func healthStatus() -> (isLoaded: Bool, residentBytes: Int64, loadedPath: String?) {
        (modelContainer != nil, Self.currentResidentMemoryBytes(), loadedModelPath)
    }

    // MARK: - Helpers

    private func resetIdleTimer() {
        idleUnloadTask?.cancel()
        let timeout = idleTimeoutSeconds
        idleUnloadTask = Task { [weak self] in
            let nanos = UInt64(timeout * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            await self?.unloadModel()
        }
    }

    private func buildCompletionPrompt(prefix: String, suffix: String) -> String {
        let trimmedSuffix = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSuffix.isEmpty {
            return prefix
        }
        return "\(prefix)\n[Following context: \(trimmedSuffix.prefix(80))]"
    }

    private static func containsSentenceBoundary(_ text: String) -> Bool {
        guard text.count >= 6 else { return false }
        return text.contains { stopCharacters.contains($0) }
    }

    private static func sanitizeCompletion(_ raw: String, prefix: String) -> String {
        var text = raw.replacingOccurrences(of: "\r", with: "")
        // Strip Qwen3 <think>...</think> blocks if emitted despite /no_think
        if let thinkRange = text.range(of: #"<think>[\s\S]*?</think>"#, options: .regularExpression) {
            text.removeSubrange(thinkRange)
        }
        if let unclosedThink = text.range(of: "<think>") {
            text = String(text[..<unclosedThink.lowerBound])
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let newlineIdx = text.firstIndex(of: "\n") {
            text = String(text[..<newlineIdx])
        }
        text = text.trimmingCharacters(in: .whitespaces)

        // Strip accidental prefix echo if the small model repeats the tail of the prefix.
        let tail = String(prefix.suffix(16))
        if !tail.isEmpty, text.hasPrefix(tail) {
            text = String(text.dropFirst(tail.count))
        }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'`"))
    }

    private static func currentResidentMemoryBytes() -> Int64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result: kern_return_t = withUnsafeMutablePointer(to: &info) { infoPtr in
            infoPtr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.resident_size) : 0
    }
}
