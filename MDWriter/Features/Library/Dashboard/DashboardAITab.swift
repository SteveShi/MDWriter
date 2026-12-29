//
//  DashboardAITab.swift
//  MDWriter
//

import Foundation
import SwiftUI

#if canImport(FoundationModels)
    import FoundationModels

    @available(macOS 26.0, *)
    struct AITab: View {
        @Bindable var note: Note
        var text: String

        @State private var aiService = AIService()
        @State private var llmService = LLMService()
        @State private var hasSummary = false
        @State private var localSummary: String = ""

        @AppStorage("aiEnabled") private var aiEnabled: Bool = true
        @AppStorage("llmEnabled") private var llmEnabled: Bool = true

        // MARK: - Engine Resolution

        /// Apple Intelligence is only used when the on-device model is actually available
        /// AND the user has enabled on-device AI features.
        private var useAppleIntelligence: Bool { aiService.isAvailable && aiEnabled }

        /// Local LLM (Ollama / LM Studio / built-in MLX, etc.) is the fallback engine.
        private var canUseLocalLLMFallback: Bool { !useAppleIntelligence && llmEnabled }

        private var isAnyEngineAvailable: Bool { useAppleIntelligence || canUseLocalLLMFallback }

        private var isProcessing: Bool { aiService.isProcessing || llmService.isProcessing }

        private var activeResult: String {
            if useAppleIntelligence {
                return aiService.result
            }
            return localSummary.isEmpty ? llmService.currentStreamingText : localSummary
        }

        private var activeError: String? {
            useAppleIntelligence ? aiService.errorMessage : llmService.errorMessage
        }

        private var trimmedText: String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private var unavailableMessage: String {
            aiService.isAvailable && !aiEnabled
                ? String(localized: "Enable AI features in Settings > AI")
                : aiService.availabilityDetail
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    SectionHeader(
                        title: useAppleIntelligence
                            ? LocalizedStringKey("Apple Intelligence")
                            : LocalizedStringKey("Local LLM Engine"),
                        icon: useAppleIntelligence
                            ? AppleIntelligenceAvailability.standardIconName
                            : "cpu"
                    )
                    Spacer()
                    Circle()
                        .fill(isAnyEngineAvailable ? Color.green : Color.red)
                        .frame(width: 7, height: 7)
                }

                if !isAnyEngineAvailable {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(aiService.availabilityDescription)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(unavailableMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    if let error = activeError, !error.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 11))
                            Text(error)
                                .font(.system(size: 11))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(.red)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.08))
                        .cornerRadius(6)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(LocalizedStringKey("AI Summary"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                Task { await generateSummary() }
                            } label: {
                                Image(
                                    systemName: isProcessing
                                        ? "progress.indicator" : "arrow.clockwise"
                                )
                                .font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                            .disabled(isProcessing || trimmedText.isEmpty)
                        }

                        if isProcessing {
                            ProgressView()
                                .controlSize(.small)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 8)
                        } else if hasSummary, !activeResult.isEmpty {
                            Text(activeResult)
                                .font(.system(size: 12))
                                .foregroundStyle(.primary.opacity(0.8))
                                .lineSpacing(3)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.secondary.opacity(0.06))
                                .cornerRadius(6)
                        } else {
                            Text(LocalizedStringKey("Click refresh to generate AI summary"))
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Divider().opacity(0.5)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(LocalizedStringKey("Quick Actions"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)

                        Button {
                            Task { await generateTags() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "tag")
                                    .font(.system(size: 11))
                                Text(LocalizedStringKey("Auto Tags"))
                                    .font(.system(size: 12))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Color.secondary.opacity(0.06))
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                        .disabled(isProcessing || trimmedText.isEmpty)

                        Button {
                            Task { await generateSmartTitle() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "textformat")
                                    .font(.system(size: 11))
                                Text(LocalizedStringKey("Smart Title"))
                                    .font(.system(size: 12))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Color.secondary.opacity(0.06))
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                        .disabled(isProcessing || trimmedText.isEmpty)
                    }
                }
            }
        }

        // MARK: - Actions

        private func generateSummary() async {
            if useAppleIntelligence {
                await aiService.summarize(text: text)
                hasSummary = true
                return
            }

            localSummary = ""
            let result = await llmService.completeOneShot(
                systemPrompt: """
                    You are a summarization assistant. Generate a concise summary of the given text in 2-3 sentences. \
                    Capture the key points and main ideas. Output only the summary, nothing else.
                    """,
                userPrompt: text
            )
            if let result {
                localSummary = result
                hasSummary = true
            }
        }

        private func generateTags() async {
            if useAppleIntelligence {
                await aiService.suggestTags(for: text)
                appendTags(aiService.suggestedTags)
                return
            }

            let result = await llmService.completeOneShot(
                systemPrompt: """
                    You are a content classification assistant. Analyze the document and suggest 3-5 concise \
                    keyword tags. Output only the tags separated by commas, nothing else.
                    """,
                userPrompt: text
            )
            guard let result else { return }
            appendTags(Self.parseTags(result))
        }

        private func generateSmartTitle() async {
            if useAppleIntelligence {
                await aiService.generateTitle(for: text)
                if !aiService.result.isEmpty {
                    note.title = aiService.result
                }
                return
            }

            let result = await llmService.completeOneShot(
                systemPrompt: """
                    You are a title generation assistant. Based on the content provided, generate a single \
                    concise descriptive title of no more than 10 words. Match the language of the content. \
                    Output only the title, nothing else.
                    """,
                userPrompt: text
            )
            guard let result, !result.isEmpty else { return }
            note.title = result
        }

        private func appendTags(_ tags: [String]) {
            for tag in tags where !note.tags.contains(tag) {
                note.tags.append(tag)
            }
        }

        /// Parses comma / newline separated tag lists emitted by a Local LLM.
        static func parseTags(_ raw: String) -> [String] {
            let separators = CharacterSet(charactersIn: ",，、\n")
            let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-#*•\"'"))
            return raw.components(separatedBy: separators)
                .map { $0.trimmingCharacters(in: trimSet) }
                .filter { !$0.isEmpty }
        }
    }
#endif
