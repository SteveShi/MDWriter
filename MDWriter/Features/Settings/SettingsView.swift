//
//  SettingsView.swift
//  MDWriter
//
//  Created by Gemini on 2026/01/13.
//

import Combine
import Foundation
import SwiftUI

@MainActor
final class SettingsNavigationState {
    static let shared = SettingsNavigationState()
    var pendingTab: Int?
}

struct SettingsView: View {
    @ObservedObject private var editorSettings = EditorSettings.shared

    @State private var selectedTab: Int = 1

    var body: some View {
        TabView(selection: $selectedTab) {
            GeneralSettingsView()
                .tabItem {
                    Label(LocalizedStringKey("General"), systemImage: "gearshape")
                }
                .tag(1)
            
            EditorSettingsView(settings: editorSettings)
                .tabItem {
                    Label(LocalizedStringKey("Editor"), systemImage: "doc.text")
                }
                .tag(2)
            
            MarkdownSettingsView()
                .tabItem {
                    Label(LocalizedStringKey("Markdown"), systemImage: "text.quote")
                }
                .tag(3)

            AISettingsView()
                .tabItem {
                    Label(LocalizedStringKey("AI"), systemImage: "apple.intelligence")
                }
                .tag(4)

            BackupSyncSettingsView()
                .tabItem {
                    Label(LocalizedStringKey("Data & Sync"), systemImage: "arrow.triangle.2.circlepath.circle")
                }
                .tag(5)
        }
        .frame(width: 650, height: 600)
        .onAppear {
            if let pending = SettingsNavigationState.shared.pendingTab {
                selectedTab = pending
                SettingsNavigationState.shared.pendingTab = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openDataSyncSettings)) { _ in
            selectedTab = 5
            SettingsNavigationState.shared.pendingTab = nil
        }
    }
}
