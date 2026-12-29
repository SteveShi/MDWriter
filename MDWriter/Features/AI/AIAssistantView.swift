//
//  AIAssistantView.swift
//  MDWriter
//
//  AI Assistant popover panel with categorized Apple Intelligence & Local LLM writing features.
//

import SwiftUI

#if canImport(FoundationModels)
import FoundationModels

@available(macOS 26.0, *)
struct AIAssistantView: View {
    @ObservedObject var controller: EditorController
    var note: Note?

    @State private var aiService = AIService()
    @State private var llmService = LLMService()
    @State private var selectedAction: AIAction?
    @State private var inputText: String = ""

    @AppStorage("aiEnabled") private var aiEnabled: Bool = true
    @AppStorage("llmEnabled") private var llmEnabled: Bool = true
    @Environment(\.modelContext) private var modelContext

    /// Apple Intelligence section is shown only when the on-device model is available and enabled.
    private var showAppleIntelligenceSection: Bool { aiService.isAvailable && aiEnabled }

    /// Any usable backend: Apple Intelligence or the Local LLM Engine.
    private var hasAnyEngine: Bool { showAppleIntelligenceSection || llmEnabled }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            header

            Divider()

            if !hasAnyEngine {
                unavailableView
            } else if let action = selectedAction {
                // Result view
                resultView(for: action)
            } else {
                // Categorized Action grid
                actionGrid
            }
        }
        .frame(width: 380, height: 480)
        .background(.ultraThinMaterial)
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            if selectedAction != nil {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        selectedAction = nil
                        aiService.reset()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            HStack(spacing: 8) {
                Image(
                    systemName: showAppleIntelligenceSection
                        ? AppleIntelligenceAvailability.standardIconName : "cpu"
                )
                .font(.system(size: 16))
                .foregroundStyle(Color.accentColor)
                Text(LocalizedStringKey("AI Assistant"))
                    .font(.system(size: 15, weight: .bold, design: .rounded))
            }

            Spacer()

            // Status indicator
            Circle()
                .fill(hasAnyEngine ? Color.green : Color.red)
                .frame(width: 8, height: 8)
                .shadow(color: (hasAnyEngine ? Color.green : Color.red).opacity(0.5), radius: 2)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
    }

    // MARK: - Action Grid

    private var actionGrid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Apple Intelligence Section (only when available & enabled)
                if showAppleIntelligenceSection {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: AppleIntelligenceAvailability.standardIconName)
                                .font(.system(size: 12))
                            Text(LocalizedStringKey("Apple Intelligence (On-Device)"))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.secondary)
                        }

                        LazyVGrid(columns: [
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12),
                        ], spacing: 12) {
                            ForEach(AIAction.allCases.filter { $0.backend == .appleAI }) { action in
                                AIActionCard(action: action) {
                                    triggerAction(action)
                                }
                            }
                        }
                    }
                }

                if showAppleIntelligenceSection && llmEnabled {
                    Divider()
                }

                // Local LLM Section
                if llmEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "cpu")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.accentColor)
                            Text(LocalizedStringKey("Local LLM Engine"))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.secondary)
                        }

                        LazyVGrid(columns: [
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12),
                        ], spacing: 12) {
                            ForEach(AIAction.allCases.filter { $0.backend == .localLLM }) { action in
                                AIActionCard(action: action) {
                                    triggerAction(action)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func triggerAction(_ action: AIAction) {
        let selectedText = controller.proxy.getSelectedText()
        let text: String
        if let sel = selectedText, !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = sel
        } else if let noteContent = note?.content, !noteContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = noteContent
        } else {
            return
        }
        inputText = text
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            selectedAction = action
        }
        executeAction(action)
    }

    // MARK: - Result View

    @ViewBuilder
    private func resultView(for action: AIAction) -> some View {
        VStack(spacing: 0) {
            // Action info bar
            HStack(spacing: 8) {
                Image(systemName: action.icon)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(action.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()

                if aiService.isProcessing || llmService.isProcessing {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.06))

            // Result content
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error = aiService.errorMessage ?? llmService.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.08))
                            .cornerRadius(8)
                    }

                    let currentResult = action.backend == .appleAI ? aiService.result : llmService.currentStreamingText
                    if !currentResult.isEmpty {
                        Text(currentResult)
                            .font(.system(size: 13))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !aiService.suggestedTags.isEmpty {
                        tagResultView
                    }
                }
                .padding(16)
            }

            Divider()

            let currentResult = action.backend == .appleAI ? aiService.result : llmService.currentStreamingText
            if !currentResult.isEmpty {
                resultActions(for: action, text: currentResult)
            }
        }
    }

    private var tagResultView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey("Suggested Tags"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            FlowLayout(items: aiService.suggestedTags) { tag in
                Text(tag)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.12))
                    .foregroundStyle(Color.accentColor)
                    .cornerRadius(12)
            }
        }
    }

    private func resultActions(for action: AIAction, text: String) -> some View {
        HStack(spacing: 12) {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label(LocalizedStringKey("Copy"), systemImage: "doc.on.doc")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            if action == .suggestTags, let note = note {
                Button {
                    for tag in aiService.suggestedTags {
                        if !note.tags.contains(tag) {
                            note.tags.append(tag)
                        }
                    }
                } label: {
                    Label(LocalizedStringKey("Apply Tags"), systemImage: "tag")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            Button {
                controller.proxy.insert(text)
            } label: {
                Label(LocalizedStringKey("Replace Selection"), systemImage: "arrow.turn.down.left")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Unavailable / Disabled

    private var unavailableView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: AppleIntelligenceAvailability.standardIconName)
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(aiService.availabilityDescription)
                .font(.system(size: 15, weight: .semibold))
            Text(
                aiService.isAvailable
                    ? String(localized: "Enable AI features in Settings > AI")
                    : aiService.availabilityDetail
            )
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(24)
    }

    // MARK: - Execute

    private func executeAction(_ action: AIAction) {
        Task {
            if action.backend == .appleAI {
                switch action {
                case .summarize: await aiService.summarize(text: inputText)
                case .translate: await aiService.translate(text: inputText)
                case .generateTitle: await aiService.generateTitle(for: inputText)
                case .suggestTags: await aiService.suggestTags(for: inputText)
                default: break
                }
            } else {
                let prompt = "\(action.description):\n\n\(inputText)"
                await llmService.sendMessage(
                    userText: prompt,
                    note: note,
                    editorController: controller,
                    modelContext: modelContext
                )
            }
        }
    }
}

// MARK: - Action Card

@available(macOS 26.0, *)
struct AIActionCard: View {
    let action: AIAction
    let onTap: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 8) {
                Image(systemName: action.icon)
                    .font(.system(size: 20))
                    .foregroundStyle(Color.accentColor)
                    .frame(height: 24)

                Text(action.displayName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)

                Text(action.description)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 90)
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isHovered ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isHovered ? Color.accentColor.opacity(0.3) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}

#endif
