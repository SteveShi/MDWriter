//
//  DashboardView.swift
//  MDWriter
//
//  Document Inspector Dashboard Panel
//  Replaces the simple outline view with a comprehensive toolset.
//

import SwiftData
import SwiftUI

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview = "square.grid.2x2"
    case statistics = "chart.xyaxis.line"
    case outline = "list.bullet"
    case links = "link"
    case media = "photo.on.rectangle"
    case notes = "text.bubble"
    #if canImport(FoundationModels)
        case ai = "apple.intelligence"
    #endif

    var id: String { rawValue }

    /// Tabs that should be exposed in the main UI. The Apple Intelligence tab is
    /// completely hidden whenever the on-device model is not available.
    static var visibleTabs: [DashboardTab] {
        #if canImport(FoundationModels)
            let isAIAvailable = AppleIntelligenceAvailability.current.isAvailable
            return allCases.filter { tab in
                if tab == .ai { return isAIAvailable }
                return true
            }
        #else
            return allCases
        #endif
    }

    var title: LocalizedStringKey {
        switch self {
        case .overview: return LocalizedStringKey("Overview")
        case .statistics: return LocalizedStringKey("Statistics")
        case .outline: return LocalizedStringKey("Outline")
        case .links: return LocalizedStringKey("Links")
        case .media: return LocalizedStringKey("Media")
        case .notes: return LocalizedStringKey("Notes")
        #if canImport(FoundationModels)
            case .ai: return LocalizedStringKey("AI Assistant")
        #endif
        }
    }
}

struct DashboardView: View {
    @Bindable var note: Note
    @Binding var text: String
    @State private var selectedTab: DashboardTab = .overview
    @Environment(\.colorScheme) var colorScheme
    @AppStorage("appTheme") private var currentTheme: AppTheme = .system

    @AppStorage("dashboard.overview.showProgress") private var showProgressInOverview = true
    @AppStorage("dashboard.overview.showKeywords") private var showKeywordsInOverview = true
    @AppStorage("dashboard.overview.showOutline") private var showOutlineInOverview = true
    @AppStorage("dashboard.outline.maxDepth") private var outlineMaxDepth = 6

    var body: some View {
        VStack(spacing: 0) {
            // MARK: - Top Tab Bar (Below window toolbar safe area)
            HStack(spacing: 3) {
                ForEach(DashboardTab.visibleTabs) { tab in
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                            selectedTab = tab
                        }
                    } label: {
                        ZStack {
                            if selectedTab == tab {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.14))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 0.5)
                                    )
                            }
                            Image(systemName: tab.rawValue)
                                .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .regular))
                                .foregroundColor(selectedTab == tab ? .accentColor : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(tab.title)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background(.ultraThinMaterial)

            Divider()

            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(currentTheme.paperColor(isDark: currentTheme.isDark(in: colorScheme)).opacity(0.22))
                    .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        switch selectedTab {
                        case .overview:
                            OverviewTab(note: note, text: text)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        case .statistics:
                            StatisticsTab(text: text)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        case .outline:
                            StructureTab(text: text)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        case .links:
                            DashboardLinksTab(note: note, text: text)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        case .media:
                            MediaTab(text: text)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        case .notes:
                            NotesTab(note: note)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        #if canImport(FoundationModels)
                            case .ai:
                                if #available(macOS 26.0, *) {
                                    AITab(note: note, text: text)
                                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                                }
                        #endif
                        }
                    }
                    .padding(16)
                }
            }

            Divider()
            HStack {
                Spacer()
                Menu {
                    switch selectedTab {
                    case .overview:
                        Toggle(LocalizedStringKey("Progress"), isOn: $showProgressInOverview)
                        Toggle(LocalizedStringKey("Keywords"), isOn: $showKeywordsInOverview)
                        Toggle(LocalizedStringKey("Outline"), isOn: $showOutlineInOverview)
                    case .statistics:
                        Text(LocalizedStringKey("Statistics Configuration (None)"))
                    case .outline:
                        Text(LocalizedStringKey("Display Levels"))
                        Picker(LocalizedStringKey("Levels"), selection: $outlineMaxDepth) {
                            ForEach(1...6, id: \.self) { level in
                                Text("Heading \(level)").tag(level)
                            }
                        }
                    default:
                        Text(LocalizedStringKey("No Configuration Options"))
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 30, height: 30)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial)
        }
        .frame(minWidth: 260)
        .background(.ultraThinMaterial)
        .onAppear {
            if !DashboardTab.visibleTabs.contains(selectedTab) {
                selectedTab = .overview
            }
        }
    }
}
