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

    let title: String = String(localized: "What's New in MDWriter 4.6")

    let features: [WhatsNewItem] = [
        WhatsNewItem(
            icon: "arrow.triangle.2.circlepath.circle",
            title: String(localized: "Multi-Provider Cloud Sync"),
            subtitle: String(
                localized:
                    "Bidirectional sync across Cloud Folders (iCloud Drive, Dropbox, OneDrive, Google Drive), WebDAV, S3-compatible storage, Git repositories, and Dropbox API."
            )
        ),
        WhatsNewItem(
            icon: "externaldrive.badge.checkmark",
            title: String(localized: "Unified Backup v4 & Export Hub"),
            subtitle: String(
                localized:
                    "Conflict-safe library backups with embedded images, automatic safety snapshots, native printing (⌘P), and full-library Markdown folder or book exports."
            )
        ),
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
