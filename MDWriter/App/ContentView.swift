//
//  ContentView.swift
//  MDWriter
//
//  Created by 石屿 on 2025/12/31.
//

import AppKit
import MDEditorKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ExportItem: Identifiable {
    let id = UUID()
    let content: String
    let contentType: UTType
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    var note: Note?
    @State private var headers: [DocumentHeader] = []
    @State private var stats: DocumentStatistics = DocumentStatistics(
        characters: 0, words: 0, readingTime: 0)

    // Search Bindings
    @Binding var searchText: String
    @Binding var isSearching: Bool

    // View states (synced with menu commands)
    @Binding var showOutline: Bool
    @Binding var textZoom: CGFloat

    // UI 状态 (local only)
    @State private var showShortcutsSheet: Bool = false
    @State private var showFontSettings: Bool = false
    @State private var showChatPanel: Bool = false

    // 导出状态
    @State private var exportItem: ExportItem? = nil
    @State private var showExporter: Bool = false
    @State private var showExportPreview: Bool = false
    @State private var autosaveTask: Task<Void, Never>? = nil
    @State private var updateInfoTask: Task<Void, Never>? = nil

    @StateObject private var editorController = EditorController()
    @StateObject private var inlineAIController = InlineAIController()
    @ObservedObject private var ghostTextController = GhostTextController.shared
    @ObservedObject private var editorSettings = EditorSettings.shared

    @AppStorage("appTheme") private var currentTheme: AppTheme = .system
    @AppStorage("markdownTheme") private var markdownThemeRaw: String = MarkdownTheme.pure.rawValue
    @AppStorage("dashboardSidebarWidth") private var dashboardSidebarWidth: Double = 280
    @AppStorage("chatPanelSidebarWidth") private var chatPanelSidebarWidth: Double = 360
    @Environment(\.colorScheme) var systemScheme

    // Animation namespace
    @Namespace private var animation

    private var activeMarkdownTheme: MarkdownTheme {
        MarkdownTheme.fromStorage(markdownThemeRaw)
    }

    private var effectiveIsDark: Bool {
        currentTheme.isDark(in: systemScheme)
    }

    /// 纸面背景：所有内置主题均原生适配亮色与暗色双色板。
    private var canvasPaperColor: Color {
        activeMarkdownTheme.paperColor(isDark: effectiveIsDark)
    }

    var body: some View {
        HStack(spacing: 0) {
            // MARK: - Pane 1: Editor Area
            ZStack(alignment: .topTrailing) {
                canvasPaperColor
                    .ignoresSafeArea()

                if let note = note {
                    @Bindable var bindableNote = note
                    MDEditorView(
                        text: $bindableNote.content,
                        configuration: editorSettings.configuration,
                        proxy: editorController.proxy
                    )
                    // 仅在切换文档时重建视图；配置/专注模式/打字机模式变化通过 updateNSView 原地应用，保留撤销栈与光标
                    .id(note.persistentModelID)
                    .ignoresSafeArea()
                    .padding(.top, 8)
                    .onChange(of: note.content) { oldValue, newValue in
                        // 使用防抖机制，避免每次输入都触发解析
                        updateInfoTask?.cancel()
                        updateInfoTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 500_000_000) // 500ms 防抖
                            guard !Task.isCancelled else { return }
                            updateInfo()
                        }

                        // Auto-update title from first line
                        let lines = newValue.components(separatedBy: .newlines)
                        if let firstLine = lines.first,
                           !firstLine.trimmingCharacters(in: .whitespaces).isEmpty {
                            // Strip markdown headers (# )
                            let titleText = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).trimmingCharacters(in: .whitespaces)
                            if !titleText.isEmpty && note.title != titleText {
                                note.title = titleText
                            }
                        } else if note.content.isEmpty {
                            note.title = String(localized: "New Note")
                        }

                        // 更新修改时间并触发自动保存
                        note.modifiedAt = Date()
                        scheduleAutoSave()
                    }
                    .onChange(of: editorController.selectedRange) { _, _ in
                        ghostTextController.handleEditorChange(controller: editorController)
                    }
                } else {
                    // 无选择时的占位符
                    ContentUnavailableView {
                        Label(LocalizedStringKey("No Selection"), systemImage: "doc.text")
                    } description: {
                        Text(LocalizedStringKey("Select a document to start writing."))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.ultraThinMaterial)
                }

                // Top Gradient Fade（仅轻度覆盖标题栏区域，避免裁切文档第一行标题）
                if note != nil {
                    VStack {
                        canvasPaperColor
                            .frame(height: 24)
                            .mask(
                                LinearGradient(
                                    gradient: Gradient(colors: [.black, .black.opacity(0)]),
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .ignoresSafeArea(.all, edges: .top)

                        Spacer()
                    }
                    .allowsHitTesting(false)
                }

                // Context-Sensitive Docked Markup Bar & Floating Assist Popovers
                if note != nil {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)

                        LiquidGlassContainer(spacing: 8) {
                            VStack(spacing: 8) {
                                if let wikiQuery = editorController.cursorContext.wikiLinkQuery,
                                   inlineAIController.state == .hidden,
                                   editorController.activeEntityForPopover == nil
                                {
                                    WikiLinkCompletionPopover(
                                        query: wikiQuery,
                                        currentNoteID: note?.persistentModelID,
                                        controller: editorController
                                    )
                                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                                }

                                GhostTextSuggestionBar(
                                    ghostController: ghostTextController,
                                    editorController: editorController
                                )
                            }
                        }
                        .padding(.bottom, 8)

                        EditorMarkupBar(
                            controller: editorController,
                            backgroundColor: canvasPaperColor,
                            contentWidth: CGFloat(editorSettings.contentWidth),
                            isHiddenByOverlay: inlineAIController.state != .hidden
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }

                // MARK: - Inline Entity Editor Popover (Link / Image / LaTeX Math)
                if let activeEntity = editorController.activeEntityForPopover {
                    ZStack {
                        Color.black.opacity(0.001)
                            .ignoresSafeArea()
                            .onTapGesture {
                                editorController.activeEntityForPopover = nil
                                editorController.focusEditor()
                            }

                        VStack {
                            InlineEntityPopover(
                                entity: activeEntity,
                                controller: editorController,
                                onDismiss: {
                                    editorController.activeEntityForPopover = nil
                                    editorController.focusEditor()
                                }
                            )
                            .padding(.top, 76)

                            Spacer()
                        }
                    }
                    .zIndex(140)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                // MARK: - Find & Replace Overlay
                if editorController.isSearchVisible {
                    VStack {
                        EditorSearchBar(controller: editorController)
                            .padding(.top, 50) // Pin to top but below title bar
                            .padding(.horizontal)
                            .transition(.move(edge: .top).combined(with: .opacity))
                        Spacer()
                    }
                    .zIndex(100)
                }

                // MARK: - Inline AI Overlay (Command Bar, Diff Review & Selection Pill)
                InlineAIOverlayView(
                    editorController: editorController,
                    inlineController: inlineAIController,
                    note: note
                )
            }
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)

            // MARK: - Pane 2: Right Sidebar (Dashboard or AI Chat with Smooth Spring Transitions)
            if showOutline, let currentNote = note {
                ResizableSidebarDivider(
                    width: $dashboardSidebarWidth,
                    minWidth: 240,
                    maxWidth: 380
                )

                DashboardView(
                    note: currentNote,
                    text: Binding(
                        get: { currentNote.content },
                        set: { currentNote.content = $0 }
                    )
                )
                .frame(width: CGFloat(dashboardSidebarWidth))
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity)
                ))
            } else if showChatPanel {
                ResizableSidebarDivider(
                    width: $chatPanelSidebarWidth,
                    minWidth: 300,
                    maxWidth: 480
                )

                ChatPanelView(
                    controller: editorController,
                    note: note,
                    isPresented: $showChatPanel
                )
                .frame(width: CGFloat(chatPanelSidebarWidth))
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity)
                ))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: showOutline)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: showChatPanel)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .toolbarRole(.editor)  // 关键：确保编辑器工具栏在窗口最右侧
        .onAppear {
            currentTheme.applyToApplication()
            editorSettings.syncSystemColorScheme(systemScheme)
            if let content = note?.content {
                editorController.syncInitialText(content)
            }
            updateInfo()
        }
        .onChange(of: systemScheme) { _, newScheme in
            editorSettings.syncSystemColorScheme(newScheme)
        }
        .onChange(of: currentTheme) { _, newTheme in
            newTheme.applyToApplication()
        }
        .onDisappear {
            flushAutoSave()
        }
        .onChange(of: note?.persistentModelID) { _, _ in
            flushAutoSave()
            if let content = note?.content {
                editorController.syncInitialText(content)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                flushAutoSave()
            }
        }
        .toolbar {
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.flexible, placement: .primaryAction)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                // 1. 字体选择 (Aa) - 文字风格
                Button(action: { showFontSettings = true }) {
                    Text("Aa")
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                }
                .popover(isPresented: $showFontSettings) {
                    fontSettingsView
                }
                .disabled(note == nil)
                .help(LocalizedStringKey("Font Settings"))

                // 2. 插入图片 (别针)
                Button(action: insertImage) {
                    Image(systemName: "paperclip")
                }
                .disabled(note == nil)
                .help(LocalizedStringKey("Insert Image"))

                // 3. 外观与双模式写作主题选择
                Menu {
                    Section(LocalizedStringKey("Appearance")) {
                        ForEach(AppTheme.allCases) { appearance in
                            Button {
                                currentTheme = appearance
                            } label: {
                                if currentTheme == appearance {
                                    Label(appearance.localizedName, systemImage: "checkmark")
                                } else {
                                    Label(appearance.localizedName, systemImage: appearance.icon)
                                }
                            }
                        }
                    }

                    Divider()

                    Section(LocalizedStringKey("Color Scheme")) {
                        ForEach(MarkdownTheme.allCases) { theme in
                            Button {
                                markdownThemeRaw = theme.rawValue
                            } label: {
                                if activeMarkdownTheme == theme {
                                    Label(theme.displayName, systemImage: "checkmark")
                                } else {
                                    Text(theme.displayName)
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: currentTheme.icon)
                }
                .help(LocalizedStringKey("Theme Selection"))

                // 4. 导出
                Menu {
                    Button(action: { showExportPreview = true }) {
                        Label(LocalizedStringKey("Export Preview (PDF / HTML / Image)..."), systemImage: "doc.viewfinder")
                    }
                    Divider()
                    Button(action: { export(as: .markdownDocument) }) {
                        Label(LocalizedStringKey("Markdown"), systemImage: "text.alignleft")
                    }
                    Button(action: { exportCurrentNoteWithImages() }) {
                        Label(LocalizedStringKey("Markdown with Images..."), systemImage: "photo.on.rectangle.angled")
                    }
                    Button(action: { export(as: .rtf) }) {
                        Label(LocalizedStringKey("Rich Text (Word)"), systemImage: "doc.richtext")
                    }
                    Divider()
                    Button(action: { printCurrentNote() }) {
                        Label(LocalizedStringKey("Print..."), systemImage: "printer")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(note == nil)
                .help(LocalizedStringKey("Export Document"))

                // 5. 快速打开 / 文库搜索 (Quick Open)
                Button(action: {
                    withAnimation(.easeOut(duration: 0.16)) {
                        isSearching.toggle()
                    }
                }) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(isSearching ? .accentColor : .primary)
                }
                .help(LocalizedStringKey("Open Quickly"))

                // 6. 内联 AI 助手 (Inline AI Assistant ⌘K)
                Button(action: {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        inlineAIController.toggle(from: editorController)
                    }
                }) {
                    Image(systemName: "sparkles")
                        .foregroundColor(inlineAIController.state != .hidden ? .accentColor : .primary)
                }
                .disabled(note == nil)
                .help(LocalizedStringKey("Inline AI Assistant (⌘K)"))

                // 7. AI 对话窗口 (Chat Panel Toggle)
                Button(action: {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                        if showChatPanel {
                            showChatPanel = false
                        } else {
                            showOutline = false
                            showChatPanel = true
                        }
                    }
                }) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .foregroundColor(showChatPanel ? .accentColor : .secondary)
                }
                .disabled(note == nil)
                .help(LocalizedStringKey("AI Chat"))

                // 8. 大纲 (Dashboard toggle)
                Button(action: {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                        if showOutline {
                            showOutline = false
                        } else {
                            showChatPanel = false
                            showOutline = true
                        }
                    }
                }) {
                    Image(systemName: "sidebar.right")
                        .foregroundColor(showOutline ? .accentColor : .secondary)
                }
                .disabled(note == nil)
                .help(LocalizedStringKey("Dashboard"))
            }
        }
        .sheet(isPresented: $showShortcutsSheet) {
            KeyboardShortcutsView()
        }
        .sheet(isPresented: $showExportPreview) {
            if let note = note {
                ExportPreviewView(
                    text: note.content, fileName: note.title.isEmpty ? String(localized: "Untitled") : note.title)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showKeyboardShortcuts)) { _ in
            showShortcutsSheet = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .showFind)) { _ in
            withAnimation(.spring()) {
                editorController.isSearchVisible = true
                editorController.isReplaceVisible = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showFindReplace)) { _ in
            withAnimation(.spring()) {
                editorController.isSearchVisible = true
                editorController.isReplaceVisible = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .findNext)) { _ in
            editorController.findNext()
        }
        .onReceive(NotificationCenter.default.publisher(for: .findPrevious)) { _ in
            editorController.findPrevious()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleAIChat)) { _ in
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                if showChatPanel {
                    showChatPanel = false
                } else {
                    showOutline = false
                    showChatPanel = true
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleInlineAI)) { _ in
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                inlineAIController.toggle(from: editorController)
            }
        }
        .modifier(
            EditorExportCommandModifier(
                hasNote: note != nil,
                onExportPreview: { showExportPreview = true },
                onExportMarkdown: { export(as: .markdownDocument) },
                onExportMarkdownWithImages: exportCurrentNoteWithImages,
                onExportRTF: { export(as: .rtf) },
                onPrint: printCurrentNote
            )
        )
        .modifier(
            EditorFormatCommandModifier(
                hasNote: note != nil,
                editorController: editorController,
                onInsertImage: insertImage
            )
        )
    }

    private func scheduleAutoSave() {
        autosaveTask?.cancel()
        autosaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if let currentNote = note {
                if currentNote.externalFilePath != nil {
                    ExternalFolderManager.shared.saveExternalNote(currentNote)
                }
                SpotlightIndexer.shared.indexNote(currentNote)
            }
            do {
                try modelContext.save()
            } catch {
                print("AutoSave failed: \(error)")
            }
        }
    }

    private func flushAutoSave() {
        autosaveTask?.cancel()
        if let currentNote = note, currentNote.externalFilePath != nil {
            ExternalFolderManager.shared.saveExternalNote(currentNote)
        }
        do {
            try modelContext.save()
        } catch {
            print("AutoSave flush failed: \(error)")
        }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var fontSettingsView: some View {
        VStack(spacing: 12) {
            Picker(LocalizedStringKey("Font:"), selection: $editorSettings.fontName) {
                Text(LocalizedStringKey("System Font")).tag("System")
                Divider()
                ForEach(NSFontManager.shared.availableFontFamilies, id: \.self) { font in
                    Text(font).tag(font)
                }
            }
            .pickerStyle(.menu)

            HStack {
                Text(LocalizedStringKey("Line Height:"))
                Slider(value: $editorSettings.lineHeightMultiple, in: 1.0...3.0, step: 0.1)
                Text(String(format: "%.1f", editorSettings.lineHeightMultiple))
                    .frame(width: 30)
            }

            HStack {
                Text(LocalizedStringKey("Line Width:"))
                Slider(value: $editorSettings.contentWidth, in: 400...1200, step: 50)
                Text("\(Int(editorSettings.contentWidth))")
                    .frame(width: 40)
            }

            Toggle(LocalizedStringKey("Typewriter Mode"), isOn: $editorSettings.typewriterMode)

            if editorSettings.typewriterMode {
                Picker(LocalizedStringKey("Typewriter Position"), selection: $editorSettings.typewriterAnchor) {
                    Text(LocalizedStringKey("Top")).tag(TypewriterAnchor.top)
                    Text(LocalizedStringKey("Center")).tag(TypewriterAnchor.center)
                    Text(LocalizedStringKey("Bottom")).tag(TypewriterAnchor.bottom)
                }
                .pickerStyle(.segmented)
            }

            Picker(LocalizedStringKey("Focus Mode"), selection: $editorSettings.focusMode) {
                Text(LocalizedStringKey("Off")).tag(EditorFocusMode.off)
                Text(LocalizedStringKey("Sentence")).tag(EditorFocusMode.sentence)
                Text(LocalizedStringKey("Paragraph")).tag(EditorFocusMode.paragraph)
            }
            .pickerStyle(.segmented)

            Toggle(LocalizedStringKey("Highlight Current Line"), isOn: $editorSettings.highlightCurrentLine)
            Toggle(LocalizedStringKey("Outdent Syntax Markers"), isOn: $editorSettings.outdentSyntaxMarkers)
            Toggle(LocalizedStringKey("Render LaTeX Math Inline"), isOn: $editorSettings.renderMathInline)
        }
        .padding()
        .frame(width: 300)
    }

    // MARK: - Actions

    private func insertImage() {
        guard note != nil else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canCreateDirectories = false
        panel.allowedContentTypes = [.image]

        panel.begin { response in
            if response == .OK, let url = panel.url {
                // 优先走 NSImage → imageSaver 路径，让 MDEditor 1.8.0 统一处理 markdown 注入；
                // 若文件无法读为 NSImage，回退到原 URL 直接落盘的旧路径。
                if let image = NSImage(contentsOf: url) {
                    editorController.insertImage(image)
                } else if let filename = ImageManager.shared.saveImage(from: url) {
                    editorController.insert("![](\(filename))")
                }
            }
        }
    }

    private func export(as type: UTType) {
        guard let note = note else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = note.title

        panel.begin { response in
            if response == .OK, let url = panel.url {
                do {
                    try ExportService.shared.export(text: note.content, to: url, format: type)
                } catch {
                    print("Export Error: \(error.localizedDescription)")
                }
            }
        }
    }

    /// 打印当前笔记（复用 ExportService 的 WKWebView 渲染 + 原生打印面板）。
    private func printCurrentNote() {
        guard let note = note else { return }
        ExportService.shared.printDocument(text: note.content, title: note.title)
    }

    /// 导出当前笔记为 Markdown 包：用户选择目标目录，
    /// 在其下新建以笔记标题命名的子目录并写入 `<title>.md` + `images/`。
    private func exportCurrentNoteWithImages() {
        guard let note = note else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false

        panel.begin { response in
            guard response == .OK, let directory = panel.url else { return }
            let folderName = ExportService.shared.sanitizeFilename(
                note.title, fallback: String(localized: "Untitled"))
            let destFolder = directory.appendingPathComponent(folderName, isDirectory: true)
            do {
                try ExportService.shared.exportNoteWithImages(note: note, to: destFolder)
                NSWorkspace.shared.activateFileViewerSelecting([destFolder])
            } catch {
                print("Export with images failed: \(error.localizedDescription)")
            }
        }
    }

    private func updateInfo() {
        guard let content = note?.content else {
            self.headers = []
            self.stats = DocumentStatistics(characters: 0, words: 0, readingTime: 0)
            return
        }

        Task.detached {
            let newHeaders = MDHeaderParser.parseHeaders(from: content)
            let newStats = DocumentStatistics.calculate(from: content)
            await MainActor.run {
                self.headers = newHeaders
                self.stats = newStats
            }
        }
    }
}

// MARK: - Editor Export & Print Command Notifications Modifier

private struct EditorExportCommandModifier: ViewModifier {
    let hasNote: Bool
    let onExportPreview: () -> Void
    let onExportMarkdown: () -> Void
    let onExportMarkdownWithImages: () -> Void
    let onExportRTF: () -> Void
    let onPrint: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .exportPreview)) { _ in
                guard hasNote else { return }
                onExportPreview()
            }
            .onReceive(NotificationCenter.default.publisher(for: .exportMarkdown)) { _ in
                guard hasNote else { return }
                onExportMarkdown()
            }
            .onReceive(NotificationCenter.default.publisher(for: .exportMarkdownWithImages)) { _ in
                guard hasNote else { return }
                onExportMarkdownWithImages()
            }
            .onReceive(NotificationCenter.default.publisher(for: .exportRTF)) { _ in
                guard hasNote else { return }
                onExportRTF()
            }
            .onReceive(NotificationCenter.default.publisher(for: .printDocument)) { _ in
                guard hasNote else { return }
                onPrint()
            }
    }
}

// MARK: - Editor Format Command Notifications Modifier

private struct EditorFormatCommandModifier: ViewModifier {
    let hasNote: Bool
    @ObservedObject var editorController: EditorController
    let onInsertImage: () -> Void

    func body(content: Content) -> some View {
        content
            .modifier(EditorInlineFormatNotifications(hasNote: hasNote, editorController: editorController))
            .modifier(EditorBlockFormatNotifications(hasNote: hasNote, editorController: editorController, onInsertImage: onInsertImage))
    }
}

private struct EditorInlineFormatNotifications: ViewModifier {
    let hasNote: Bool
    @ObservedObject var editorController: EditorController

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .showAllMarkup)) { _ in
                guard hasNote else { return }
                editorController.showAllMarkupPopover.toggle()
            }
            .onReceive(NotificationCenter.default.publisher(for: .formatBold)) { _ in
                guard hasNote else { return }
                editorController.toggleBold()
            }
            .onReceive(NotificationCenter.default.publisher(for: .formatItalic)) { _ in
                guard hasNote else { return }
                editorController.toggleItalic()
            }
            .onReceive(NotificationCenter.default.publisher(for: .formatStrikethrough)) { _ in
                guard hasNote else { return }
                editorController.toggleStrikethrough()
            }
            .onReceive(NotificationCenter.default.publisher(for: .formatHighlight)) { _ in
                guard hasNote else { return }
                editorController.toggleHighlight()
            }
            .onReceive(NotificationCenter.default.publisher(for: .formatInlineCode)) { _ in
                guard hasNote else { return }
                editorController.toggleInlineCode()
            }
            .onReceive(NotificationCenter.default.publisher(for: .insertInlineMath)) { _ in
                guard hasNote else { return }
                editorController.insertInlineMath()
            }
            .onReceive(NotificationCenter.default.publisher(for: .insertDisplayMath)) { _ in
                guard hasNote else { return }
                editorController.insertDisplayMath()
            }
            .onReceive(NotificationCenter.default.publisher(for: .editEntityAtCaret)) { _ in
                guard hasNote else { return }
                editorController.activateEntityAtCaret()
            }
    }
}

private struct EditorBlockFormatNotifications: ViewModifier {
    let hasNote: Bool
    @ObservedObject var editorController: EditorController
    let onInsertImage: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .formatHeading)) { notif in
                guard hasNote, let level = notif.object as? Int else { return }
                let hashes = String(repeating: "#", count: max(1, min(6, level))) + " "
                editorController.applyBlockPrefix(hashes)
            }
            .onReceive(NotificationCenter.default.publisher(for: .formatBulletList)) { _ in
                guard hasNote else { return }
                editorController.applyBlockPrefix("- ")
            }
            .onReceive(NotificationCenter.default.publisher(for: .formatNumberedList)) { _ in
                guard hasNote else { return }
                editorController.applyBlockPrefix("1. ")
            }
            .onReceive(NotificationCenter.default.publisher(for: .formatTaskList)) { _ in
                guard hasNote else { return }
                editorController.applyBlockPrefix("- [ ] ")
            }
            .onReceive(NotificationCenter.default.publisher(for: .formatBlockquote)) { _ in
                guard hasNote else { return }
                editorController.applyBlockPrefix("> ")
            }
            .onReceive(NotificationCenter.default.publisher(for: .formatCodeBlock)) { _ in
                guard hasNote else { return }
                editorController.toggleCodeBlock()
            }
            .onReceive(NotificationCenter.default.publisher(for: .insertLink)) { _ in
                guard hasNote else { return }
                editorController.insertLinkMarkup()
            }
            .onReceive(NotificationCenter.default.publisher(for: .insertImage)) { _ in
                onInsertImage()
            }
            .onReceive(NotificationCenter.default.publisher(for: .insertHorizontalRule)) { _ in
                guard hasNote else { return }
                editorController.insertMarkup("\n---\n")
            }
            .onReceive(NotificationCenter.default.publisher(for: .moveParagraphUp)) { _ in
                guard hasNote else { return }
                editorController.moveParagraphUp()
            }
            .onReceive(NotificationCenter.default.publisher(for: .moveParagraphDown)) { _ in
                guard hasNote else { return }
                editorController.moveParagraphDown()
            }
    }
}

// MARK: - Resizable Sidebar Divider

struct ResizableSidebarDivider: View {
    @Binding var width: Double
    let minWidth: Double
    let maxWidth: Double
    @State private var startWidth: Double? = nil

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 1)

            Rectangle()
                .fill(Color.clear)
                .frame(width: 8)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if startWidth == nil {
                                startWidth = width
                            }
                            if let start = startWidth {
                                let newWidth = start - Double(value.translation.width)
                                width = min(max(newWidth, minWidth), maxWidth)
                            }
                        }
                        .onEnded { _ in
                            startWidth = nil
                        }
                )
        }
        .frame(width: 1)
        .ignoresSafeArea(.all, edges: .top)
        .onHover { inside in
            if inside {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
    }
}


