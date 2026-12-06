//
//  GhostTextController.swift
//  MDWriter
//
//  Inline ghost text autocomplete prediction and Tab-to-accept manager for distraction-free writing.
//  Supports both zero-config offline 0.5B MLX XPC micro-model and external OpenAI-compatible servers.
//

import AppKit
import Foundation
import SwiftUI

enum GhostTextEngineMode: String, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case builtInOffline = "builtInOffline"
    case externalServer = "externalServer"

    var id: String { rawValue }

    var localizedName: LocalizedStringKey {
        switch self {
        case .auto: return LocalizedStringKey("Auto (Built-in MLX Offline → Local LLM)")
        case .builtInOffline: return LocalizedStringKey("Built-in Offline Micro-Model (MLX XPC)")
        case .externalServer: return LocalizedStringKey("External Local LLM Server")
        }
    }
}

/// Controller providing real-time ghost text predictions when the user pauses typing.
@MainActor
final class GhostTextController: ObservableObject {
    static let shared = GhostTextController()

    @Published var ghostSuggestion: String = ""
    @Published var isPredicting: Bool = false
    @AppStorage("ghostTextEnabled") var isEnabled: Bool = true
    @AppStorage("ghostTextEngineMode") var engineModeRaw: String = GhostTextEngineMode.auto.rawValue

    var engineMode: GhostTextEngineMode {
        get { GhostTextEngineMode(rawValue: engineModeRaw) ?? .auto }
        set { engineModeRaw = newValue.rawValue }
    }

    private var debounceTask: Task<Void, Never>? = nil
    private let client = OpenAIClient()

    // MARK: - Typing Notification Hook

    /// Called whenever text or selection changes in the editor.
    func handleEditorChange(controller: EditorController) {
        guard isEnabled else {
            clear()
            return
        }

        debounceTask?.cancel()

        let selection = controller.proxy.getSelectedRange()
        // Only predict at caret (length == 0) and not at the very start of document
        guard selection.length == 0, selection.location > 5 else {
            clear()
            return
        }

        let fullText = controller.fullText
        let nsLength = (fullText as NSString).length
        guard nsLength > 0, selection.location <= nsLength else {
            clear()
            return
        }

        // Schedule prediction after 1.2s pause
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            await self?.requestPrediction(around: selection.location, in: fullText)
        }
    }

    /// Accepts the current ghost suggestion and inserts it at the caret.
    func accept(into controller: EditorController) {
        guard !ghostSuggestion.isEmpty else { return }
        let suggestionToInsert = ghostSuggestion
        clear()
        controller.proxy.insert(suggestionToInsert)
    }

    /// Dismisses the active suggestion.
    func dismiss() {
        clear()
    }

    private func clear() {
        debounceTask?.cancel()
        BuiltInInferenceClient.shared.cancelActivePrediction()
        ghostSuggestion = ""
        isPredicting = false
    }

    // MARK: - Prediction Routing

    private func requestPrediction(around caretPos: Int, in fullText: String) async {
        let ns = fullText as NSString
        let prefixStart = max(0, caretPos - 300)
        let prefixRange = NSRange(location: prefixStart, length: caretPos - prefixStart)
        let contextPrefix = ns.substring(with: prefixRange).trimmingCharacters(in: .whitespacesAndNewlines)

        let suffixLength = min(80, max(0, ns.length - caretPos))
        let contextSuffix = suffixLength > 0
            ? ns.substring(with: NSRange(location: caretPos, length: suffixLength))
            : ""

        guard contextPrefix.count >= 10 else { return }

        self.isPredicting = true
        defer { self.isPredicting = false }

        let modelManager = LocalModelManager.shared
        let xpcClient = BuiltInInferenceClient.shared
        let canUseBuiltIn = modelManager.isModelReady && !xpcClient.isCircuitBroken

        switch engineMode {
        case .builtInOffline:
            guard canUseBuiltIn else { return }
            if let suggestion = await predictViaBuiltInXPC(
                modelPath: modelManager.modelDirectoryURL.path,
                prefix: contextPrefix,
                suffix: contextSuffix
            ), !Task.isCancelled, !suggestion.isEmpty {
                self.ghostSuggestion = suggestion
            }

        case .auto:
            if canUseBuiltIn,
               let suggestion = await predictViaBuiltInXPC(
                modelPath: modelManager.modelDirectoryURL.path,
                prefix: contextPrefix,
                suffix: contextSuffix
               ), !Task.isCancelled, !suggestion.isEmpty
            {
                self.ghostSuggestion = suggestion
                return
            }
            await predictViaExternalLLM(prefix: contextPrefix)

        case .externalServer:
            await predictViaExternalLLM(prefix: contextPrefix)
        }
    }

    private func predictViaBuiltInXPC(
        modelPath: String,
        prefix: String,
        suffix: String
    ) async -> String? {
        do {
            return try await BuiltInInferenceClient.shared.predictCompletion(
                modelPath: modelPath,
                prefix: prefix,
                suffix: suffix
            )
        } catch {
            return nil
        }
    }

    private func predictViaExternalLLM(prefix: String) async {
        let config = LLMConfiguration.shared
        guard config.isLLMEnabled else { return }

        let systemPrompt = """
        You are an instant ghost-text writing completion engine.
        Predict and continue the text with ONLY the immediate next 10 to 25 characters or 1 short sentence fragment.
        Do NOT repeat the prefix. Do NOT output conversational filler or quotes.
        """

        let messages = [
            OpenAIMessage(role: "system", content: systemPrompt),
            OpenAIMessage(role: "user", content: prefix)
        ]

        do {
            let stream = try await client.chatCompletionStream(
                baseURL: config.baseURL,
                model: config.selectedModel.isEmpty ? "default" : config.selectedModel,
                messages: messages,
                apiProtocol: config.apiProtocol,
                apiKey: config.apiKey,
                maxOutputTokens: 48
            )

            var accumulated = ""
            for try await delta in stream {
                guard !Task.isCancelled else { break }
                if let content = delta.content {
                    accumulated += content
                    if accumulated.count > 60 || accumulated.contains("\n") {
                        break
                    }
                }
            }

            let cleaned = accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
            if !Task.isCancelled && !cleaned.isEmpty {
                self.ghostSuggestion = cleaned
            }
        } catch {
            // Silently ignore prediction errors to never interrupt writing flow
        }
    }
}
