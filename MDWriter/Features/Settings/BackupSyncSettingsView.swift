//
//  BackupSyncSettingsView.swift
//  MDWriter
//
//  Unified Settings: Cloud Sync (multi-provider), Library Backup & Restore, Bulk Export.
//  Scheme A: no global master password, no E2EE toggle, no CloudKit section.
//

import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Local Support Types

private enum ConnectionTestOutcome: Equatable, Sendable {
    case success(String)
    case failure(String)
}

private struct BulkExportAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

// MARK: - View

struct BackupSyncSettingsView: View {

    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var sync = SyncCoordinator.shared

    // Detected cloud folders
    @State private var detectedFolders: [DetectedCloudFolder] = []

    // Connection test
    @State private var isTestingConnection = false
    @State private var testOutcome: ConnectionTestOutcome?

    // Keychain-backed secrets (mirrored into @State for editing)
    @State private var webDAVPassword: String = ""
    @State private var s3SecretKey: String = ""
    @State private var dropboxToken: String = ""
    @State private var gitToken: String = ""

    // Git executable availability
    @State private var gitExecutablePath: String?

    // Backup coordinator sheet
    @State private var activeBackupSheet: BackupSheetAction?

    // Feedback
    @State private var exportAlert: BulkExportAlert?
    @State private var isExporting = false

    var body: some View {
        Form {
            cloudSyncSection
            backupSection
            exportSection
        }
        .formStyle(.grouped)
        .onAppear {
            detectedFolders = CloudFolderDetector.detectAvailableFolders()
            gitExecutablePath = GitSyncProvider.findGitExecutable()
            loadSecretsFromKeychain()
        }
        .onChange(of: sync.selectedProvider) { _, _ in
            testOutcome = nil
        }
        .onChange(of: webDAVPassword) { _, newValue in
            sync.saveSecret(newValue, account: SyncSecretAccount.webDAVPassword)
        }
        .onChange(of: s3SecretKey) { _, newValue in
            sync.saveSecret(newValue, account: SyncSecretAccount.s3SecretKey)
        }
        .onChange(of: dropboxToken) { _, newValue in
            sync.saveSecret(newValue, account: SyncSecretAccount.dropboxToken)
        }
        .onChange(of: gitToken) { _, newValue in
            sync.saveSecret(newValue, account: SyncSecretAccount.gitToken)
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
        .alert(item: $exportAlert) { info in
            Alert(
                title: Text(info.title),
                message: Text(info.message),
                dismissButton: .default(Text(LocalizedStringKey("OK")))
            )
        }
    }

    // MARK: - Section 1: Cloud Sync

    private var cloudSyncSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(
                    LocalizedStringKey("Enable Cloud Sync"),
                    isOn: Binding(
                        get: { sync.isSyncEnabled },
                        set: { sync.isSyncEnabled = $0 }
                    )
                )
                .font(.body.bold())

                VStack(alignment: .leading, spacing: 4) {
                    Picker(
                        LocalizedStringKey("Sync Provider"),
                        selection: Binding(
                            get: { sync.selectedProvider },
                            set: { sync.selectedProvider = $0 }
                        )
                    ) {
                        ForEach(SyncProviderKind.allCases) { kind in
                            Label(kind.displayName, systemImage: kind.systemImage)
                                .tag(kind)
                        }
                    }

                    Text(sync.selectedProvider.subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Divider()

                providerConfiguration
            }
            .padding(.vertical, 4)

            actionRow
            automationRow
        } header: {
            Text(LocalizedStringKey("Cloud Sync"))
        }
    }

    @ViewBuilder
    private var providerConfiguration: some View {
        switch sync.selectedProvider {
        case .cloudFolder:
            cloudFolderConfiguration
        case .webDAV:
            webDAVConfiguration
        case .s3:
            s3Configuration
        case .git:
            gitConfiguration
        case .dropboxAPI:
            dropboxConfiguration
        }
    }

    // MARK: Cloud Folder

    @ViewBuilder
    private var cloudFolderConfiguration: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !detectedFolders.isEmpty {
                Text(LocalizedStringKey("Detected Cloud Folders"))
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 8) {
                    ForEach(detectedFolders) { folder in
                        let isSelected = isCloudFolderSelected(folder.url)
                        Button {
                            sync.selectCloudFolder(url: folder.url)
                            testOutcome = nil
                        } label: {
                            Label(folder.name, systemImage: folder.systemImage)
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .tint(isSelected ? Color.accentColor : nil)
                        .help((folder.url.path as NSString).abbreviatingWithTildeInPath)
                    }
                }
            }

            Text(LocalizedStringKey("Active Sync Folder"))
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(spacing: 8) {
                Text((sync.effectiveCloudFolderURL.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(4)

                Button(LocalizedStringKey("Choose Folder...")) {
                    chooseCloudFolder()
                }

                Button(LocalizedStringKey("Reveal in Finder")) {
                    revealInFinder(sync.effectiveCloudFolderURL)
                }
            }
        }
    }

    private func isCloudFolderSelected(_ url: URL) -> Bool {
        let configured = sync.cloudFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if configured.isEmpty {
            return url.path == sync.effectiveCloudFolderURL.path
        }
        return url.standardizedFileURL.path == URL(fileURLWithPath: configured).standardizedFileURL.path
    }

    // MARK: WebDAV

    @ViewBuilder
    private var webDAVConfiguration: some View {
        VStack(alignment: .leading, spacing: 8) {
            labeledField(LocalizedStringKey("Server URL")) {
                TextField(
                    LocalizedStringKey("https://dav.example.com/dav/"),
                    text: Binding(
                        get: { sync.webDAVServerURL },
                        set: { sync.webDAVServerURL = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Remote Path")) {
                TextField(
                    LocalizedStringKey("/MDWriter"),
                    text: Binding(
                        get: { sync.webDAVRemotePath },
                        set: { sync.webDAVRemotePath = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Username")) {
                TextField(
                    LocalizedStringKey("Username"),
                    text: Binding(
                        get: { sync.webDAVUsername },
                        set: { sync.webDAVUsername = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Password")) {
                SecureField(LocalizedStringKey("Password"), text: $webDAVPassword)
                    .textFieldStyle(.roundedBorder)
            }

            credentialNote(LocalizedStringKey("Stored securely in the macOS Keychain."))
        }
    }

    // MARK: S3

    @ViewBuilder
    private var s3Configuration: some View {
        VStack(alignment: .leading, spacing: 8) {
            labeledField(LocalizedStringKey("Endpoint URL")) {
                TextField(
                    LocalizedStringKey("https://<account>.r2.cloudflarestorage.com"),
                    text: Binding(
                        get: { sync.s3EndpointURL },
                        set: { sync.s3EndpointURL = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Region")) {
                TextField(
                    LocalizedStringKey("auto"),
                    text: Binding(
                        get: { sync.s3Region },
                        set: { sync.s3Region = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Bucket")) {
                TextField(
                    LocalizedStringKey("Bucket name"),
                    text: Binding(
                        get: { sync.s3Bucket },
                        set: { sync.s3Bucket = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Prefix")) {
                TextField(
                    LocalizedStringKey("mdwriter/"),
                    text: Binding(
                        get: { sync.s3Prefix },
                        set: { sync.s3Prefix = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Access Key ID")) {
                TextField(
                    LocalizedStringKey("Access Key ID"),
                    text: Binding(
                        get: { sync.s3AccessKeyID },
                        set: { sync.s3AccessKeyID = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Secret Access Key")) {
                SecureField(LocalizedStringKey("Secret Access Key"), text: $s3SecretKey)
                    .textFieldStyle(.roundedBorder)
            }

            Toggle(
                LocalizedStringKey("Use Path-Style URLs"),
                isOn: Binding(
                    get: { sync.s3UsePathStyle },
                    set: { sync.s3UsePathStyle = $0 }
                )
            )
            .font(.subheadline)

            credentialNote(LocalizedStringKey("Stored securely in the macOS Keychain."))
        }
    }

    // MARK: Git

    @ViewBuilder
    private var gitConfiguration: some View {
        VStack(alignment: .leading, spacing: 8) {
            if gitExecutablePath == nil {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(LocalizedStringKey("Git executable was not found. Install Xcode Command Line Tools or Git first."))
                        .font(.caption)
                        .foregroundColor(.orange)
                }
            }

            Text(LocalizedStringKey("Local Repository Path"))
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(spacing: 8) {
                Text(sync.effectiveGitRepoURL.path)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(4)

                Button(LocalizedStringKey("Choose Folder...")) {
                    chooseGitRepoFolder()
                }

                Button(LocalizedStringKey("Reveal in Finder")) {
                    revealInFinder(sync.effectiveGitRepoURL)
                }
            }

            labeledField(LocalizedStringKey("Remote URL")) {
                TextField(
                    LocalizedStringKey("https://github.com/user/mdwriter-notes.git"),
                    text: Binding(
                        get: { sync.gitRemoteURL },
                        set: { sync.gitRemoteURL = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Branch")) {
                TextField(
                    LocalizedStringKey("main"),
                    text: Binding(
                        get: { sync.gitBranch },
                        set: { sync.gitBranch = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Personal Access Token (Optional)")) {
                SecureField(LocalizedStringKey("Personal Access Token"), text: $gitToken)
                    .textFieldStyle(.roundedBorder)
            }

            credentialNote(LocalizedStringKey("The token is stored in the macOS Keychain and is never written to .git/config."))
        }
    }

    // MARK: Dropbox API

    @ViewBuilder
    private var dropboxConfiguration: some View {
        VStack(alignment: .leading, spacing: 8) {
            labeledField(LocalizedStringKey("Remote Folder Path")) {
                TextField(
                    LocalizedStringKey("/MDWriter"),
                    text: Binding(
                        get: { sync.dropboxRemoteFolder },
                        set: { sync.dropboxRemoteFolder = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            labeledField(LocalizedStringKey("Access Token")) {
                SecureField(LocalizedStringKey("Access Token"), text: $dropboxToken)
                    .textFieldStyle(.roundedBorder)
            }

            credentialNote(LocalizedStringKey("Stored securely in the macOS Keychain."))
        }
    }

    // MARK: Action Row

    @ViewBuilder
    private var actionRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    runConnectionTest()
                } label: {
                    if isTestingConnection {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        buttonLabel(LocalizedStringKey("Test Connection"), systemImage: "bolt.horizontal.circle")
                    }
                }
                .disabled(isTestingConnection || sync.state.isSyncing)

                Button {
                    sync.performSync(trigger: .manual)
                } label: {
                    buttonLabel(LocalizedStringKey("Sync Now"), systemImage: "arrow.clockwise")
                }
                .disabled(!sync.isSyncEnabled || sync.state.isSyncing)

                Spacer()

                HStack(spacing: 6) {
                    if sync.state.isSyncing {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Circle()
                        .fill(stateColor)
                        .frame(width: 8, height: 8)
                    Text(sync.state.localizedDescription)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            if let outcome = testOutcome {
                HStack(spacing: 6) {
                    switch outcome {
                    case .success(let message):
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text(message)
                            .font(.caption)
                            .foregroundColor(.green)
                    case .failure(let message):
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.red)
                        Text(message)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }
            }

            if let result = sync.lastRunResult {
                Text(runResultSummary(result))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var stateColor: Color {
        switch sync.state {
        case .disabled:
            return .gray
        case .idle:
            return .secondary
        case .syncing:
            return .accentColor
        case .success:
            return .green
        case .error:
            return .red
        }
    }

    private func runResultSummary(_ result: SyncRunResult) -> String {
        let format = String(
            localized: "Last run: %lld added, %lld updated, %lld conflicts, %lld images downloaded, %lld images uploaded",
            comment: "Sync run result summary counts"
        )
        return String(
            format: format,
            result.notesAdded,
            result.notesUpdated,
            result.conflictsSaved,
            result.imagesDownloaded,
            result.imagesUploaded
        )
    }

    // MARK: Automation Row

    @ViewBuilder
    private var automationRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(
                LocalizedStringKey("Auto Sync Frequency"),
                selection: Binding(
                    get: { sync.autoSyncIntervalMinutes },
                    set: { sync.autoSyncIntervalMinutes = $0 }
                )
            ) {
                Text(LocalizedStringKey("Off")).tag(0)
                Text(LocalizedStringKey("Every 5 minutes")).tag(5)
                Text(LocalizedStringKey("Every 15 minutes")).tag(15)
                Text(LocalizedStringKey("Every 30 minutes")).tag(30)
                Text(LocalizedStringKey("Every 1 hour")).tag(60)
            }

            Toggle(
                LocalizedStringKey("Sync on Launch"),
                isOn: Binding(
                    get: { sync.syncOnLaunch },
                    set: { sync.syncOnLaunch = $0 }
                )
            )

            Toggle(
                LocalizedStringKey("Sync Before Quit"),
                isOn: Binding(
                    get: { sync.syncOnQuit },
                    set: { sync.syncOnQuit = $0 }
                )
            )
        }
    }

    // MARK: - Section 2: Library Backup & Restore

    @ViewBuilder
    private var backupSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(LocalizedStringKey("Create a portable .mdwbk snapshot of your entire library (folders, notes, images) or restore from a previous backup. Safety backups are created automatically before every restore."))
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 12) {
                    Button {
                        activeBackupSheet = .create
                    } label: {
                        buttonLabel(LocalizedStringKey("Create Backup (.mdwbk)..."), systemImage: "arrow.down.doc")
                    }

                    Button {
                        activeBackupSheet = .restore
                    } label: {
                        buttonLabel(LocalizedStringKey("Restore Backup (.mdwbk)..."), systemImage: "arrow.up.doc")
                    }
                }

                Divider()

                Button {
                    openSafetyBackupsFolder()
                } label: {
                    buttonLabel(LocalizedStringKey("Open Safety Backups Folder"), systemImage: "folder")
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(LocalizedStringKey("Library Backup & Restore"))
        }
    }

    // MARK: - Section 3: Bulk Export

    @ViewBuilder
    private var exportSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(LocalizedStringKey("Export your whole library as a portable Markdown folder tree, or assemble all local notes into a single compiled Markdown book file."))
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 12) {
                    Button {
                        exportLibraryAsMarkdownFolder()
                    } label: {
                        buttonLabel(LocalizedStringKey("Export Library as Markdown Folder..."), systemImage: "tray.and.arrow.up")
                    }
                    .disabled(isExporting)

                    Button {
                        exportLibraryAsCompiledBook()
                    } label: {
                        buttonLabel(LocalizedStringKey("Export Library as Compiled Book (.md)..."), systemImage: "book")
                    }
                    .disabled(isExporting)
                }

                if isExporting {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(LocalizedStringKey("Exporting..."))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(LocalizedStringKey("Bulk Export"))
        }
    }

    // MARK: - Field Helpers

    private func buttonLabel(_ title: LocalizedStringKey, systemImage: String) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 14, height: 14, alignment: .center)
            Text(title)
        }
    }

    @ViewBuilder
    private func labeledField<Content: View>(
        _ label: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            content()
        }
    }

    private func credentialNote(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.fill")
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(text)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    // MARK: - Secrets

    private func loadSecretsFromKeychain() {
        webDAVPassword = sync.getSecret(account: SyncSecretAccount.webDAVPassword)
        s3SecretKey = sync.getSecret(account: SyncSecretAccount.s3SecretKey)
        dropboxToken = sync.getSecret(account: SyncSecretAccount.dropboxToken)
        gitToken = sync.getSecret(account: SyncSecretAccount.gitToken)
    }

    // MARK: - Actions

    private func runConnectionTest() {
        guard !isTestingConnection else { return }
        isTestingConnection = true
        testOutcome = nil

        Task { @MainActor in
            let result = await sync.testConnection()
            switch result {
            case .success(let message):
                testOutcome = .success(message)
            case .failure(let error):
                testOutcome = .failure(error.localizedDescription)
            }
            isTestingConnection = false
        }
    }

    private func chooseCloudFolder() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Select Cloud Sync Folder", comment: "Open panel title")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = sync.effectiveCloudFolderURL

        if panel.runModal() == .OK, let url = panel.url {
            sync.selectCloudFolder(url: url)
            testOutcome = nil
        }
    }

    private func chooseGitRepoFolder() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Select Local Git Repository Folder", comment: "Open panel title")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = sync.effectiveGitRepoURL

        if panel.runModal() == .OK, let url = panel.url {
            sync.gitLocalRepoPath = url.path
            testOutcome = nil
        }
    }

    private func openSafetyBackupsFolder() {
        let directory = BackupManager.safetyBackupsDirectoryURL
        if FileManager.default.fileExists(atPath: directory.path) {
            NSWorkspace.shared.open(directory)
        } else {
            NSWorkspace.shared.open(directory.deletingLastPathComponent())
        }
    }

    private func revealInFinder(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    private func exportLibraryAsMarkdownFolder() {
        guard !isExporting else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Export Destination Folder", comment: "Open panel title")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let destination = panel.url else { return }

        isExporting = true
        defer { isExporting = false }

        do {
            let count = try ExportService.shared.exportLibraryAsMarkdownTree(
                context: modelContext,
                to: destination
            )
            let format = String(
                localized: "Exported %lld notes as a Markdown folder tree.",
                comment: "Markdown folder export success message"
            )
            exportAlert = BulkExportAlert(
                title: String(localized: "Export Complete", comment: "Alert title"),
                message: String(format: format, count)
            )
        } catch {
            exportAlert = BulkExportAlert(
                title: String(localized: "Export Failed", comment: "Alert title"),
                message: error.localizedDescription
            )
        }
    }

    private func exportLibraryAsCompiledBook() {
        guard !isExporting else { return }

        isExporting = true
        defer { isExporting = false }

        let notes: [Note]
        do {
            let descriptor = FetchDescriptor<Note>(
                predicate: #Predicate<Note> { note in
                    note.isTrashed == false && note.externalFilePath == nil
                },
                sortBy: [SortDescriptor(\Note.order), SortDescriptor(\Note.createdAt)]
            )
            notes = try modelContext.fetch(descriptor)
        } catch {
            exportAlert = BulkExportAlert(
                title: String(localized: "Export Failed", comment: "Alert title"),
                message: error.localizedDescription
            )
            return
        }

        guard !notes.isEmpty else {
            exportAlert = BulkExportAlert(
                title: String(localized: "Nothing to Export", comment: "Alert title"),
                message: String(localized: "There are no local notes available to compile.", comment: "Alert message")
            )
            return
        }

        let panel = NSSavePanel()
        panel.title = String(localized: "Export Library as Compiled Book", comment: "Save panel title")
        panel.nameFieldStringValue = "MDWriter_Library.md"
        panel.allowedContentTypes = [.markdownDocument, .plainText]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let bookTitle = url.deletingPathExtension().lastPathComponent
        let markdown = ExportService.shared.assembleBookMarkdown(notes: notes, bookTitle: bookTitle)

        do {
            try markdown.write(to: url, atomically: true, encoding: .utf8)
            let format = String(
                localized: "Compiled %lld notes into %@.",
                comment: "Compiled book export success message"
            )
            exportAlert = BulkExportAlert(
                title: String(localized: "Export Complete", comment: "Alert title"),
                message: String(format: format, notes.count, url.lastPathComponent)
            )
        } catch {
            exportAlert = BulkExportAlert(
                title: String(localized: "Export Failed", comment: "Alert title"),
                message: error.localizedDescription
            )
        }
    }
}
