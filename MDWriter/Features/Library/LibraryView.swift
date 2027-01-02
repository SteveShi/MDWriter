//
//  LibraryView.swift
//  MDWriter
//
//  Created by Gemini on 2026/01/12.
//

import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openSettings) private var openSettings
    @Query(sort: \Folder.name) private var folders: [Folder]
    @Query(filter: #Predicate<Note> { !$0.isTrashed }) private var nonTrashedNotes: [Note]

    private var allTagsWithCount: [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for note in nonTrashedNotes {
            for tag in note.tags {
                let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    counts[trimmed, default: 0] += 1
                }
            }
        }
        return counts.map { (tag: $0.key, count: $0.value) }
            .sorted { $0.tag.localizedStandardCompare($1.tag) == .orderedAscending }
    }
    // 移除 @Query allNotes 以避免一次性加载所有笔记，提高性能。
    // 笔记列表现在由 NoteListView 管理，它使用带谓词的 @Query 按需加载。

    @ObservedObject private var externalFolderManager = ExternalFolderManager.shared
    @ObservedObject private var syncCoordinator = SyncCoordinator.shared
    @State private var activeBackupSheet: BackupSheetAction?
    @State private var selectedFolder: Folder?
    @State private var selectedNote: Note?
    @State private var selectionMode: SelectionMode = .all

    enum SelectionMode: Hashable {
        case all
        case inbox
        case trash
        case folder(Folder)
        case tag(String)
        case externalFolder(ExternalFolder)
    }

    @SceneStorage("columnVisibility") private var columnVisibilityRaw: String = "all"
    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding {
            switch columnVisibilityRaw {
            case "all": return .all
            case "doubleColumn": return .doubleColumn
            case "detailOnly": return .detailOnly
            default: return .automatic
            }
        } set: { newValue in
            switch newValue {
            case .all: columnVisibilityRaw = "all"
            case .doubleColumn: columnVisibilityRaw = "doubleColumn"
            case .detailOnly: columnVisibilityRaw = "detailOnly"
            default: columnVisibilityRaw = "automatic"
            }
        }
    }
    @State private var searchText: String = ""
    @State private var isSearching: Bool = false

    @AppStorage("showLibrary") private var showLibrary: Bool = true
    @AppStorage("showOutline") private var showOutline: Bool = false
    @AppStorage("textZoom") private var textZoom: Double = 1.0

    @State private var renamingFolder: Folder?
    @State private var renamingNote: Note?
    @State private var newName: String = ""
    @State private var isRenaming: Bool = false
    @State private var showEmptyTrashAlert: Bool = false
    @State private var showSnapshotBrowser: Bool = false

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibility) {
            List(selection: $selectionMode) {
                Section(LocalizedStringKey("Library")) {
                    Label(LocalizedStringKey("All Documents"), systemImage: "tray.full")
                        .tag(SelectionMode.all)
                    
                    Label(LocalizedStringKey("Inbox"), systemImage: "tray")
                        .tag(SelectionMode.inbox)
                        .dropDestination(for: URL.self) { items, _ in
                            handleNoteDrop(urls: items, to: nil)
                            return true
                        }

                    Label(LocalizedStringKey("Trash"), systemImage: "trash")
                        .tag(SelectionMode.trash)
                        .dropDestination(for: URL.self) { items, _ in
                            handleNoteDrop(urls: items, to: nil, trash: true)
                            return true
                        }
                }

                Section(LocalizedStringKey("Folders")) {
                    ForEach(folders.filter { $0.parent == nil }) { folder in
                        FolderRow(
                            folder: folder, 
                            selection: $selectionMode,
                            renamingFolder: $renamingFolder, 
                            isRenaming: $isRenaming,
                            newName: $newName,
                            onMoveNote: { urls, targetFolder in
                                handleNoteDrop(urls: urls, to: targetFolder)
                            },
                            onExportBook: { targetFolder in
                                exportFolderAsBook(targetFolder)
                            },
                            onExportMarkdownFolder: { targetFolder in
                                exportFolderAsMarkdownTree(targetFolder)
                            })
                    }
                }

                Section {
                    ForEach(externalFolderManager.mountedFolders) { folder in
                        Label(folder.name, systemImage: "folder.badge.gearshape")
                            .tag(SelectionMode.externalFolder(folder))
                            .contextMenu {
                                Button {
                                    if let url = folder.resolveURL() {
                                        NSWorkspace.shared.activateFileViewerSelecting([url])
                                    }
                                } label: {
                                    Label(LocalizedStringKey("Reveal in Finder"), systemImage: "arrow.up.forward.app")
                                }
                                Button {
                                    _ = externalFolderManager.syncExternalNotes(for: folder, in: modelContext)
                                } label: {
                                    Label(LocalizedStringKey("Sync Files"), systemImage: "arrow.clockwise")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    externalFolderManager.unmountFolder(folder)
                                } label: {
                                    Label(LocalizedStringKey("Unmount"), systemImage: "eject")
                                }
                            }
                    }
                } header: {
                    HStack {
                        Text(LocalizedStringKey("External Folders"))
                        Spacer()
                        Button {
                            if let mounted = externalFolderManager.pickAndMountFolder() {
                                _ = externalFolderManager.syncExternalNotes(for: mounted, in: modelContext)
                                selectionMode = .externalFolder(mounted)
                            }
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.plain)
                        .help(LocalizedStringKey("Mount Local Folder..."))
                    }
                }

                if !allTagsWithCount.isEmpty {
                    Section(LocalizedStringKey("Tags")) {
                        ForEach(allTagsWithCount, id: \.tag) { item in
                            HStack {
                                Label(item.tag, systemImage: "tag")
                                Spacer()
                                Text("\(item.count)")
                                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .tag(SelectionMode.tag(item.tag))
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                syncStatusCapsule
            }
            .navigationTitle(LocalizedStringKey("Library"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(action: {
                            let folder = Folder(name: String(localized: "New Group"))
                            if case .folder(let parent) = selectionMode { folder.parent = parent }
                            modelContext.insert(folder)
                        }) {
                            Label(LocalizedStringKey("New Group"), systemImage: "folder.badge.plus")
                        }
                        Button(action: {
                            if let mounted = externalFolderManager.pickAndMountFolder() {
                                _ = externalFolderManager.syncExternalNotes(for: mounted, in: modelContext)
                                selectionMode = .externalFolder(mounted)
                            }
                        }) {
                            Label(LocalizedStringKey("Mount Local Folder..."), systemImage: "folder.badge.gearshape")
                        }
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .help(LocalizedStringKey("Add Group or Mount Folder"))
                }
            }
        } content: {
            Group {
                // 使用优化后的 NoteListView 替代原来的 List
                NoteListView(
                    selectionMode: selectionMode,
                    searchText: searchText,
                    selectedNote: $selectedNote,
                    onRestore: restoreNote,
                    onDeletePermanently: deleteNotePermanently,
                    onRename: startRenamingNote,
                    onMoveToTrash: moveNoteToTrash,
                    onEmptyTrash: emptyTrash,
                    onExportPreview: { note in selectThenPost(note, .exportPreview) },
                    onExportMarkdown: { note in selectThenPost(note, .exportMarkdown) },
                    onExportMarkdownWithImages: { note in selectThenPost(note, .exportMarkdownWithImages) },
                    onExportRTF: { note in selectThenPost(note, .exportRTF) },
                    onSaveVersion: { note in saveVersion(for: note) },
                    onBrowseVersions: { note in browseVersions(for: note) }
                )
                .navigationTitle(navigationTitle)
                .toolbar {
                    if #available(macOS 26.0, *) {
                        ToolbarSpacer(.flexible, placement: .primaryAction)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        HStack {
                            if case .trash = selectionMode {
                                Button(action: { showEmptyTrashAlert = true }) {
                                    Image(systemName: "trash.slash")
                                }
                            } else {
                                Menu {
                                    Button(action: createNewNote) {
                                        Label(LocalizedStringKey("Blank Note"), systemImage: "doc")
                                    }
                                    Divider()
                                    ForEach(NoteTemplate.allTemplates.filter { $0.id != "blank" }) { template in
                                        Button {
                                            createNoteFromTemplate(template)
                                        } label: {
                                            Label(template.localizedKey, systemImage: template.icon)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "square.and.pencil")
                                } primaryAction: {
                                    createNewNote()
                                }
                                .help(LocalizedStringKey("New Note (or choose template)"))
                            }
                        }
                    }
                }
            }
        } detail: {
            EditorWrapper(
                note: selectedNote, searchText: $searchText, isSearching: $isSearching,
                showOutline: $showOutline,
                textZoom: Binding(get: { CGFloat(textZoom) }, set: { textZoom = Double($0) })
            )
        }
        .onChange(of: showLibrary) { _, newValue in
            if (newValue && columnVisibility.wrappedValue == .doubleColumn)
                || (!newValue && columnVisibility.wrappedValue == .all)
            {
                withAnimation { columnVisibility.wrappedValue = newValue ? .all : .doubleColumn }
            }
        }
        .onChange(of: columnVisibility.wrappedValue) { _, newValue in
            let isVisible = (newValue == .all)
            if showLibrary != isVisible {
                showLibrary = isVisible
            }
        }
        .onChange(of: selectionMode) { _, newMode in
            if case .externalFolder(let folder) = newMode {
                _ = externalFolderManager.syncExternalNotes(for: folder, in: modelContext)
            }
        }
        .onAppear {
            // Sync initial state
            if showLibrary {
                columnVisibility.wrappedValue = .all
            } else {
                columnVisibility.wrappedValue = .doubleColumn
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .newNote)) { _ in createNewNote() }
        .onReceive(NotificationCenter.default.publisher(for: .newFolder)) { _ in
            let folder = Folder(name: String(localized: "New Group"))
            if case .folder(let parent) = selectionMode { folder.parent = parent }
            modelContext.insert(folder)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("OpenNoteByTitle"))) { notification in
            guard let title = notification.object as? String, !title.isEmpty else { return }
            let descriptor = FetchDescriptor<Note>()
            let notes = (try? modelContext.fetch(descriptor)) ?? []
            if let matched = notes.first(where: { !$0.isTrashed && $0.title.caseInsensitiveCompare(title) == .orderedSame }) {
                withAnimation {
                    selectedNote = matched
                    if let folder = matched.folder {
                        selectionMode = .folder(folder)
                    } else {
                        selectionMode = .all
                    }
                }
            }
        }
        .alert(isPresented: $showEmptyTrashAlert) {
            Alert(
                title: Text(LocalizedStringKey("Empty Trash")),
                message: Text(
                    LocalizedStringKey(
                        "Are you sure you want to permanently delete all items in the Trash? This action cannot be undone."
                    )),
                primaryButton: .destructive(
                    Text(LocalizedStringKey("Empty Trash")), action: emptyTrash),
                secondaryButton: .cancel()
            )
        }
        .modifier(
            LibraryDataCommandModifier(
                selectedNote: selectedNote,
                showSnapshotBrowser: $showSnapshotBrowser,
                activeBackupSheet: $activeBackupSheet,
                onSaveVersion: {
                    if let note = selectedNote {
                        saveVersion(for: note)
                    }
                },
                onImportNotes: importNotes,
                onExportGroupAsBook: exportCompiledBookForCurrentSelection,
                onExportLibraryAsMarkdown: exportLibraryMarkdownTree,
                onSyncNow: handleSyncNow
            )
        )
        .onReceive(NotificationCenter.default.publisher(for: .showQuickOpen)) { _ in
            withAnimation(.easeOut(duration: 0.16)) {
                isSearching.toggle()
            }
        }
        .overlay {
            if isSearching {
                QuickOpenSearchView(
                    notes: nonTrashedNotes,
                    selectionMode: selectionMode,
                    isPresented: $isSearching,
                    onOpen: openFromQuickOpen,
                    onReveal: revealFromQuickOpen
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                .zIndex(200)
            }
        }
        .focusedSceneValue(\.hasSelectedNote, selectedNote != nil)
        .onOpenURL { url in
            if url.scheme == "mdwriter", url.host == "note" {
                let idString = url.lastPathComponent
                if let data = Data(base64Encoded: idString),
                   let id = try? JSONDecoder().decode(PersistentIdentifier.self, from: data),
                   let note = modelContext.model(for: id) as? Note,
                   !note.isTrashed {
                    withAnimation {
                        selectedNote = note
                        if let folder = note.folder {
                            selectionMode = .folder(folder)
                        } else {
                            selectionMode = .all
                        }
                    }
                }
            } else {
                importSingleNote(from: url)
            }
        }
    }

    private func openFromQuickOpen(_ note: Note) {
        withAnimation(.easeInOut(duration: 0.16)) {
            if case .trash = selectionMode {
                selectionMode = .all
            }
            selectedNote = note
        }
    }

    private func revealFromQuickOpen(_ note: Note) {
        withAnimation(.easeInOut(duration: 0.18)) {
            if !showLibrary {
                showLibrary = true
                columnVisibility.wrappedValue = .all
            }
            if let folder = note.folder {
                selectionMode = .folder(folder)
            } else if let path = note.externalFilePath,
                      let external = externalFolderManager.mountedFolders.first(where: { folder in
                          guard let prefix = folder.resolveURL()?.path, !prefix.isEmpty else { return false }
                          return path.hasPrefix(prefix)
                      })
            {
                selectionMode = .externalFolder(external)
            } else {
                selectionMode = .inbox
            }
            selectedNote = note
        }
    }

    private func importSingleNote(from url: URL) {
        // 确保是文件且可读
        guard url.isFileURL else { return }

        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            let note = Note(title: url.deletingPathExtension().lastPathComponent, content: content)

            // 如果当前选中了某个文件夹，则导入到该文件夹
            if case .folder(let folder) = selectionMode {
                note.folder = folder
            }

            modelContext.insert(note)
            try modelContext.save()

            // 自动选中新导入的笔记
            selectedNote = note
        } catch {
            print("Failed to import note from URL: \(url), error: \(error)")
        }
    }

    private func handleNoteDrop(urls: [URL], to folder: Folder?, trash: Bool = false) {
        for url in urls {
            guard url.scheme == "mdwriter", url.host == "note" else { continue }
            let idString = url.lastPathComponent
            if let data = Data(base64Encoded: idString),
                let id = try? JSONDecoder().decode(PersistentIdentifier.self, from: data),
                let note = modelContext.model(for: id) as? Note
            {
                executeMove(note: note, to: folder, trash: trash)
            }
        }
    }

    private func executeMove(note: Note, to folder: Folder?, trash: Bool) {
        if trash {
            moveNoteToTrash(note)
        } else {
            moveNote(note, to: folder)
        }
    }

    private var navigationTitle: String {
        switch selectionMode {
        case .all: return String(localized: "All Documents")
        case .inbox: return String(localized: "Inbox")
        case .trash: return String(localized: "Trash")
        case .folder(let folder): return folder.name
        case .tag(let tag): return "# \(tag)"
        case .externalFolder(let folder): return folder.name
        }
    }

    private func createNewNote() {
        if case .externalFolder(let folder) = selectionMode {
            if let newFileURL = try? externalFolderManager.createExternalMarkdownFile(in: folder, title: String(localized: "New Note")) {
                let synced = externalFolderManager.syncExternalNotes(for: folder, in: modelContext)
                if let createdNote = synced.first(where: { $0.externalFilePath == newFileURL.path }) {
                    selectedNote = createdNote
                    return
                }
            }
        }

        // 计算新的 order 值，使其出现在最顶部（当前最小 order - 1）
        let fetchDescriptor = FetchDescriptor<Note>(sortBy: [
            SortDescriptor(\.order, order: .forward)
        ])
        let allNotes = (try? modelContext.fetch(fetchDescriptor)) ?? []

        let minOrder = allNotes.first?.order ?? 0
        let newOrder = minOrder - 1

        let newNote = Note(title: String(localized: "New Note"), order: newOrder)
        if case .folder(let folder) = selectionMode { newNote.folder = folder }
        modelContext.insert(newNote)
        try? modelContext.save()
        selectedNote = newNote
    }

    private func createNoteFromTemplate(_ template: NoteTemplate) {
        if case .externalFolder(let folder) = selectionMode {
            let templateTitle = String(localized: String.LocalizationValue(template.localizedNameKey))
            if let newFileURL = try? externalFolderManager.createExternalMarkdownFile(in: folder, title: templateTitle, content: template.defaultContent) {
                let synced = externalFolderManager.syncExternalNotes(for: folder, in: modelContext)
                if let createdNote = synced.first(where: { $0.externalFilePath == newFileURL.path }) {
                    selectedNote = createdNote
                    return
                }
            }
        }

        let fetchDescriptor = FetchDescriptor<Note>(sortBy: [
            SortDescriptor(\.order, order: .forward)
        ])
        let allNotes = (try? modelContext.fetch(fetchDescriptor)) ?? []

        let minOrder = allNotes.first?.order ?? 0
        let newOrder = minOrder - 1

        let targetFolder: Folder? = if case .folder(let folder) = selectionMode { folder } else { nil }

        let newNote = Note(
            title: String(localized: String.LocalizationValue(template.localizedNameKey)),
            content: template.defaultContent,
            folder: targetFolder,
            order: newOrder
        )
        modelContext.insert(newNote)
        try? modelContext.save()
        selectedNote = newNote
    }

    private func moveNote(_ note: Note, to folder: Folder?) {
        note.folder = folder
        note.isTrashed = false
        try? modelContext.save()
    }

    private func moveNoteToTrash(_ note: Note) {
        note.isTrashed = true
        try? modelContext.save()
        SpotlightIndexer.shared.removeNote(note)
        if selectedNote == note { selectedNote = nil }
    }

    private func restoreNote(_ note: Note) {
        note.isTrashed = false
        try? modelContext.save()
        SpotlightIndexer.shared.indexNote(note)
    }

    private func deleteNotePermanently(_ note: Note) {
        SpotlightIndexer.shared.removeNote(note)
        modelContext.delete(note)
        try? modelContext.save()
        if selectedNote == note { selectedNote = nil }
    }

    private func emptyTrash() {
        // 使用 FetchDescriptor 手动获取废纸篓中的笔记，避免在视图中保留所有笔记的引用
        let descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.isTrashed })
        if let trashedNotes = try? modelContext.fetch(descriptor) {
            trashedNotes.forEach {
                SpotlightIndexer.shared.removeNote($0)
                modelContext.delete($0)
            }
            try? modelContext.save()
        }
        selectedNote = nil
    }

    private func startRenamingNote(_ note: Note) {
        renamingNote = note
        newName = note.title
        isRenaming = true
    }

    private func importNotes() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.plainText, .text, .markdownDocument]
        panel.begin { response in
            if response == .OK {
                for url in panel.urls {
                    if let content = try? String(contentsOf: url, encoding: .utf8) {
                        let note = Note(
                            title: url.deletingPathExtension().lastPathComponent, content: content)
                        if case .folder(let folder) = selectionMode { note.folder = folder }
                        modelContext.insert(note)
                    }
                }
                try? modelContext.save()
            }
        }
    }

    // MARK: - Sidebar Sync Status Capsule

    private var syncStatusCapsule: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                handleSyncNow()
            } label: {
                HStack(spacing: 8) {
                    if syncCoordinator.state.isSyncing {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: syncCapsuleIcon)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(syncCapsuleTint)
                            .frame(width: 14, height: 14)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(syncCapsuleTitle)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(syncCapsuleSubtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 4)

                    if case .error = syncCoordinator.state {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 6, height: 6)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    handleSyncNow()
                } label: {
                    Label(LocalizedStringKey("Sync Now"), systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(!syncCoordinator.isSyncEnabled || syncCoordinator.state.isSyncing)

                Button {
                    openSyncSettings()
                } label: {
                    Label(LocalizedStringKey("Sync Settings..."), systemImage: "gearshape")
                }

                Divider()

                Button {
                    activeBackupSheet = .create
                } label: {
                    Label(LocalizedStringKey("Create Backup (.mdwbk)..."), systemImage: "arrow.down.doc")
                }
            }
            .help(syncCoordinator.state.localizedDescription)
        }
        .background(.bar)
    }

    private var syncCapsuleIcon: String {
        if !syncCoordinator.isSyncEnabled {
            return "arrow.triangle.2.circlepath.circle"
        }
        if case .error = syncCoordinator.state {
            return "exclamationmark.triangle.fill"
        }
        return syncCoordinator.selectedProvider.systemImage
    }

    private var syncCapsuleTint: Color {
        if !syncCoordinator.isSyncEnabled {
            return .secondary
        }
        switch syncCoordinator.state {
        case .error:
            return .red
        case .success:
            return .green
        case .syncing:
            return .accentColor
        case .idle, .disabled:
            return .secondary
        }
    }

    private var syncCapsuleTitle: String {
        if !syncCoordinator.isSyncEnabled {
            return String(localized: "Set Up Sync...")
        }
        return syncCoordinator.selectedProvider.displayName
    }

    private var syncCapsuleSubtitle: String {
        if !syncCoordinator.isSyncEnabled {
            return String(localized: "5 sync providers available")
        }
        return syncCoordinator.state.localizedDescription
    }

    private func handleSyncNow() {
        if syncCoordinator.isSyncEnabled {
            syncCoordinator.performSync(trigger: .manual)
        } else {
            openSyncSettings()
        }
    }

    private func openSyncSettings() {
        SettingsNavigationState.shared.pendingTab = 5
        openSettings()
        NotificationCenter.default.post(name: .openDataSyncSettings, object: nil)
    }

    // MARK: - Note & Group Export / Version Helpers

    private func selectThenPost(_ note: Note, _ notification: Notification.Name) {
        selectedNote = note
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: notification, object: nil)
        }
    }

    private func saveVersion(for note: Note) {
        let snapshot = Snapshot(content: note.content, note: note)
        modelContext.insert(snapshot)
        try? modelContext.save()
    }

    private func browseVersions(for note: Note) {
        selectedNote = note
        showSnapshotBrowser = true
    }

    private func collectNotesRecursively(in folder: Folder) -> [Note] {
        var collected = folder.notes.filter { !$0.isTrashed }
        for sub in folder.subfolders.sorted(by: { $0.name < $1.name }) {
            collected.append(contentsOf: collectNotesRecursively(in: sub))
        }
        return collected
    }

    private func exportCompiledBookForCurrentSelection() {
        switch selectionMode {
        case .folder(let folder):
            exportFolderAsBook(folder)
        case .inbox:
            let inboxNotes = nonTrashedNotes.filter { $0.folder == nil && $0.externalFilePath == nil }
            exportNotesAsBook(inboxNotes, defaultTitle: String(localized: "Inbox"))
        case .tag(let tag):
            let tagNotes = nonTrashedNotes.filter { $0.tags.contains(tag) }
            exportNotesAsBook(tagNotes, defaultTitle: tag)
        case .all, .trash, .externalFolder:
            let internalNotes = nonTrashedNotes.filter { $0.externalFilePath == nil }
            exportNotesAsBook(internalNotes, defaultTitle: "MDWriter_Library")
        }
    }

    private func exportFolderAsBook(_ folder: Folder) {
        let notes = collectNotesRecursively(in: folder)
        exportNotesAsBook(notes, defaultTitle: folder.name)
    }

    private func exportNotesAsBook(_ notes: [Note], defaultTitle: String) {
        guard !notes.isEmpty else {
            showInfoAlert(
                title: String(localized: "Nothing to Export"),
                message: String(localized: "There are no local notes available to compile."),
                style: .informational
            )
            return
        }

        let compiled = ExportService.shared.assembleBookMarkdown(notes: notes, bookTitle: defaultTitle)
        let panel = NSSavePanel()
        panel.title = String(localized: "Export Library as Compiled Book")
        panel.allowedContentTypes = [.markdownDocument, .plainText]
        panel.nameFieldStringValue = "\(ExportService.shared.sanitizeFilename(defaultTitle, fallback: "Book")).md"

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try compiled.write(to: url, atomically: true, encoding: .utf8)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                showInfoAlert(
                    title: String(localized: "Export Failed"),
                    message: error.localizedDescription,
                    style: .warning
                )
            }
        }
    }

    private func exportFolderAsMarkdownTree(_ folder: Folder) {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Export Destination Folder")
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let count = try ExportService.shared.exportFolderAsMarkdownTree(folder: folder, to: url)
                let msg = String(localized: "Exported \(count) notes as a Markdown folder tree.")
                showInfoAlert(title: String(localized: "Export Complete"), message: msg, style: .informational)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                showInfoAlert(
                    title: String(localized: "Export Failed"),
                    message: error.localizedDescription,
                    style: .warning
                )
            }
        }
    }

    private func exportLibraryMarkdownTree() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Export Destination Folder")
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let count = try ExportService.shared.exportLibraryAsMarkdownTree(context: modelContext, to: url)
                let msg = String(localized: "Exported \(count) notes as a Markdown folder tree.")
                showInfoAlert(title: String(localized: "Export Complete"), message: msg, style: .informational)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                showInfoAlert(
                    title: String(localized: "Export Failed"),
                    message: error.localizedDescription,
                    style: .warning
                )
            }
        }
    }

    private func showInfoAlert(title: String, message: String, style: NSAlert.Style) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.runModal()
    }
}

struct FolderRow: View {
    let folder: Folder
    @Binding var selection: LibraryView.SelectionMode
    @Binding var renamingFolder: Folder?
    @Binding var isRenaming: Bool
    @Binding var newName: String
    var onMoveNote: ([URL], Folder) -> Void
    var onExportBook: (Folder) -> Void = { _ in }
    var onExportMarkdownFolder: (Folder) -> Void = { _ in }
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        Label(folder.name, systemImage: folder.icon)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { items, _ in
                onMoveNote(items, folder)
                return true
            }
            .contextMenu {
                Button {
                    renamingFolder = folder
                    newName = folder.name
                    isRenaming = true
                } label: {
                    Label(LocalizedStringKey("Rename"), systemImage: "pencil")
                }
                Button {
                    let sub = Folder(name: String(localized: "New Group"))
                    sub.parent = folder
                    modelContext.insert(sub)
                } label: {
                    Label(LocalizedStringKey("New Group"), systemImage: "folder.badge.plus")
                }
                Divider()
                Menu {
                    Button {
                        onExportBook(folder)
                    } label: {
                        Label(LocalizedStringKey("Compiled Book (.md)..."), systemImage: "book.closed")
                    }
                    Button {
                        onExportMarkdownFolder(folder)
                    } label: {
                        Label(LocalizedStringKey("Markdown Folder..."), systemImage: "folder")
                    }
                } label: {
                    Label(LocalizedStringKey("Export Group"), systemImage: "square.and.arrow.up")
                }
                Divider()
                Button(role: .destructive) {
                    modelContext.delete(folder)
                } label: {
                    Label(LocalizedStringKey("Delete"), systemImage: "trash")
                }
            }
            .tag(LibraryView.SelectionMode.folder(folder))

        if !folder.subfolders.isEmpty {
            ForEach(folder.subfolders.sorted(by: { $0.name < $1.name })) { sub in
                FolderRow(
                    folder: sub, selection: $selection, renamingFolder: $renamingFolder,
                    isRenaming: $isRenaming, newName: $newName, onMoveNote: onMoveNote,
                    onExportBook: onExportBook, onExportMarkdownFolder: onExportMarkdownFolder
                )
                .padding(.leading, 10)
            }
        }
    }
}

struct NoteRowView: View {
    let note: Note
    let searchText: String
    var isSelected: Bool = false
    var isListFocused: Bool = false
    var showBottomDivider: Bool = true
    @State private var isHovered: Bool = false
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.controlActiveState) private var controlActiveState

    private var isActiveSelection: Bool {
        isSelected && isListFocused && controlActiveState == .key
    }

    private var selectionFill: Color {
        if isActiveSelection {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.13)
        }
        if isSelected {
            return Color.primary.opacity(colorScheme == .dark ? 0.095 : 0.065)
        }
        if isHovered {
            return Color.primary.opacity(0.051)
        }
        return .clear
    }

    private var cachedSummary: NoteSummaryCache.Entry {
        NoteSummaryCache.shared.entry(
            noteKey: String(describing: note.persistentModelID),
            modifiedAt: note.modifiedAt,
            contentLength: note.content.utf8.count
        ) {
            note.content
        }
    }

    var body: some View {
        let summaryEntry = cachedSummary

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if note.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.accentColor.opacity(0.85))
                    }
                    Text(note.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                        .foregroundColor(.primary)
                    Spacer(minLength: 6)
                    Text(note.modifiedAt, style: .date)
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundColor(.secondary.opacity(0.75))
                }

                if !summaryEntry.plain.isEmpty {
                    Text(summaryEntry.attributed)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary.opacity(isSelected ? 0.92 : 0.80))
                        .lineLimit(2)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !note.tags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(note.tags.prefix(3), id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(isSelected ? .accentColor : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule()
                                        .fill(
                                            isSelected
                                                ? Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
                                                : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055)
                                        )
                                )
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selectionFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isActiveSelection ? Color.accentColor.opacity(colorScheme == .dark ? 0.40 : 0.28) : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .padding(.horizontal, 8)
            .padding(.vertical, 2)

            if showBottomDivider {
                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.065))
                    .frame(height: 0.5)
                    .padding(.horizontal, 18)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
    }
}

struct EditorWrapper: View {
    var note: Note?
    @Binding var searchText: String
    @Binding var isSearching: Bool
    @Binding var showOutline: Bool
    @Binding var textZoom: CGFloat
    var body: some View {
        ContentView(
            note: note, searchText: $searchText, isSearching: $isSearching,
            showOutline: $showOutline, textZoom: $textZoom)
    }
}

private struct LibraryDataCommandModifier: ViewModifier {
    let selectedNote: Note?
    @Binding var showSnapshotBrowser: Bool
    @Binding var activeBackupSheet: BackupSheetAction?
    let onSaveVersion: () -> Void
    let onImportNotes: () -> Void
    let onExportGroupAsBook: () -> Void
    let onExportLibraryAsMarkdown: () -> Void
    let onSyncNow: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .createSnapshot)) { _ in
                onSaveVersion()
            }
            .onReceive(NotificationCenter.default.publisher(for: .showSnapshotBrowser)) { _ in
                if selectedNote != nil {
                    showSnapshotBrowser = true
                }
            }
            .sheet(isPresented: $showSnapshotBrowser) {
                if let note = selectedNote {
                    SnapshotBrowserView(note: note, isPresented: $showSnapshotBrowser)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .importNote)) { _ in
                onImportNotes()
            }
            .onReceive(NotificationCenter.default.publisher(for: .backupLibrary)) { _ in
                activeBackupSheet = .create
            }
            .onReceive(NotificationCenter.default.publisher(for: .restoreLibrary)) { _ in
                activeBackupSheet = .restore
            }
            .onReceive(NotificationCenter.default.publisher(for: .exportGroupAsBook)) { _ in
                onExportGroupAsBook()
            }
            .onReceive(NotificationCenter.default.publisher(for: .exportLibraryAsMarkdown)) { _ in
                onExportLibraryAsMarkdown()
            }
            .onReceive(NotificationCenter.default.publisher(for: .syncNow)) { _ in
                onSyncNow()
            }
            .sheet(item: $activeBackupSheet) { action in
                BackupCoordinatorSheet(
                    action: action,
                    isPresented: Binding(
                        get: { activeBackupSheet != nil },
                        set: { if !$0 { activeBackupSheet = nil } }
                    )
                )
            }
    }
}

extension Color {
    static var tertiaryLabel: Color {
        #if os(macOS)
            return Color(nsColor: .tertiaryLabelColor)
        #else
            return .gray
        #endif
    }
}
