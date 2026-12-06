//
//  WhatsNewConfiguration.swift
//  MDWriter
//
//  v3.1 Highlights Sheet Configuration (Keeping v3.0 core + appending v3.1 features)
//

import SwiftUI

struct WhatsNewItem: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let subtitle: String
}

struct WhatsNewSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String = String(localized: "What's New in MDWriter 4.5")

    let features: [WhatsNewItem] = [
        WhatsNewItem(
            icon: "bolt.shield",
            title: String(localized: "Offline Qwen3-0.6B Ghost Text (MLX XPC)"),
            subtitle: String(
                localized:
                    "One-click downloadable Qwen3-0.6B MLX micro-model running in an isolated XPC subprocess for zero-config offline sentence completion."
            )
        ),
        WhatsNewItem(
            icon: "arrow.triangle.branch",
            title: String(localized: "OpenAI /v1/responses Dual Protocol"),
            subtitle: String(
                localized:
                    "Automatic negotiation between /v1/responses and /v1/chat/completions with streaming reasoning and multi-turn tool calling."
            )
        ),
        WhatsNewItem(
            icon: "magnifyingglass",
            title: String(localized: "Floating Quick Open Search (⇧⌘O)"),
            subtitle: String(
                localized:
                    "Search across your entire library or current group with instant previews, Return to open, and ⌘Return to reveal."
            )
        ),
        WhatsNewItem(
            icon: "sparkles",
            title: String(localized: "Inline AI & Diff Review (⌘K)"),
            subtitle: String(
                localized:
                    "Invoke AI directly at cursor with floating command bar and selection capsule. Review line-by-line diffs with deduplicated safety snapshots."
            )
        ),
        WhatsNewItem(
            icon: "link",
            title: String(localized: "Local RAG & [[WikiLinks]]"),
            subtitle: String(
                localized:
                    "Offline paragraph-level semantic search powered by Apple NaturalLanguage, plus bidirectional WikiLinks and backlinks inspector."
            )
        ),
    ]

    var body: some View {
        VStack(spacing: 24) {
            Text(title)
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 24)

            VStack(alignment: .leading, spacing: 16) {
                ForEach(features) { item in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: item.icon)
                            .font(.system(size: 22))
                            .foregroundColor(.accentColor)
                            .frame(width: 28, height: 28)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.system(size: 14, weight: .semibold))
                            Text(item.subtitle)
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .padding(.horizontal, 28)

            Spacer()

            Button(action: { dismiss() }) {
                Text(LocalizedStringKey("Continue"))
                    .font(.system(size: 14, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
        .frame(width: 480, height: 530)
    }
}
