//
//  BackupCoordinatorSheet.swift
//  MDWriter
//
//  Unified Library Backup / Restore sheet.
//  Used by BOTH the menu bar (File → Library Backup ▸) and
//  Settings (Data & Sync → Library Backup) so there is exactly one
//  implementation of backup creation and restore behavior.
//
//  Scheme A:
//   - Create: always writes a plaintext `.mdwbk` (v4) file. No master password step.
//   - Restore: auto-detects legacy encrypted `.mdwbk` files and only then asks
//     for the decryption password.
//

import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Action

enum BackupSheetAction: String, Identifiable, Sendable {
    case create
    case restore

    var id: String { rawValue }
}

// MARK: - Local Statistics Model

private struct BackupLibraryStats: Sendable {
    let folders: Int
    let notes: Int
    let images: Int
}

// MARK: - Coordinator Sheet

@MainActor
struct BackupCoordinatorSheet: View {

    let action: BackupSheetAction
    @Binding var isPresented: Bool

    @Environment(\.modelContext) private var modelContext

    // Create state
    @State private var stats: BackupLibraryStats?
    @State private var isLoadingStats = false
    @State private var includeImages = true
    @State private var isSaving = false
    @State private var savedFileURL: URL?
    @State private var createError: String?

    // Restore state
    @State private var backupData: Data?
    @State private var selectedFileName: String?
    @State private var summary: BackupPreviewSummary?
    @State private var isSummaryReady = false
    @State private var needsPassword = false
    @State private var password = ""
    @State private var passwordError: String?
    @State private var decryptionPassword: String?
    @State private var restoreMode: BackupRestoreMode = .merge
    @State private var isInspecting = false
    @State private var isRestoring = false
    @State private var restoreResult: BackupRestoreResult?
    @State private var restoreError: String?
    @State private var safetyBackupURL: URL?

    // MARK: Body

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                switch action {
                case .create:
                    createContent
                case .restore:
                    restoreContent
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            footerBar
        }
        .frame(width: 460)
        .background(Color(nsColor: .windowBackgroundColor))
        .interactiveDismissDisabled(isSaving || isRestoring)
        .onAppear {
            if action == .create {
                loadLibraryStats()
            }
        }
    }

    // MARK: Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: action == .create ? "shippingbox.fill" : "arrow.counterclockwise.circle.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(
                    action == .create
                        ? LocalizedStringKey("Create Library Backup")
                        : LocalizedStringKey("Restore Library from Backup")
                )
                .font(.headline)

                Text(
                    action == .create
                        ? LocalizedStringKey("Export your internal library as a portable .mdwbk (v4) file.")
                        : LocalizedStringKey("Import a .mdwbk backup and merge it or replace your library.")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    // MARK: - Create Content

    @ViewBuilder
    private var createContent: some View {
        libraryStatsCard
        includeImagesCard

        if let savedFileURL {
            createSuccessBanner(savedFileURL)
        }
        if let createError {
            errorBanner(createError)
        }
    }

    private var libraryStatsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(LocalizedStringKey("Current Library"))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                statTile(
                    icon: "folder.fill",
                    value: stats?.folders,
                    label: LocalizedStringKey("Folders"),
                    tint: .accentColor
                )
                statTile(
                    icon: "doc.text.fill",
                    value: stats?.notes,
                    label: LocalizedStringKey("Notes"),
                    tint: .blue
                )
                statTile(
                    icon: "photo.fill",
                    value: stats?.images,
                    label: LocalizedStringKey("Images"),
                    tint: .purple
                )
            }
        }
        .modifier(CardStyle())
    }

    private var includeImagesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(
                LocalizedStringKey("Include local images in backup"),
                isOn: $includeImages
            )
            .toggleStyle(.switch)
            .font(.subheadline.weight(.medium))
            .disabled(isSaving || savedFileURL != nil)

            Text(LocalizedStringKey("Including images makes the backup fully portable across machines. Excluding them produces a much smaller file."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()
                .padding(.vertical, 2)

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lock.open.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(LocalizedStringKey("Backups are written as plaintext .mdwbk version 4 files. Store them in a safe location."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .modifier(CardStyle())
    }

    private func createSuccessBanner(_ url: URL) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: 4) {
                Text(LocalizedStringKey("Backup Saved"))
                    .font(.subheadline.weight(.semibold))
                Text(url.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.green.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.green.opacity(0.40), lineWidth: 1)
        )
    }

    // MARK: - Restore Content

    @ViewBuilder
    private var restoreContent: some View {
        if let restoreResult {
            restoreResultCard(restoreResult)
            if let safetyBackupURL {
                safetyBackupNote(safetyBackupURL)
            }
        } else {
            backupFileCard

            if needsPassword {
                encryptedBackupCard
            }

            if isSummaryReady, let summary {
                summaryCard(summary)
                restoreModeCard
            }

            if let restoreError {
                errorBanner(restoreError)
            }
        }
    }

    private var backupFileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey("Backup File"))
                        .font(.subheadline.weight(.semibold))

                    if let selectedFileName {
                        Text(selectedFileName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(LocalizedStringKey("No backup file selected yet."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 0)
            }

            Button {
                presentOpenPanel()
            } label: {
                if isInspecting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text(
                        selectedFileName == nil
                            ? LocalizedStringKey("Choose Backup File (.mdwbk)...")
                            : LocalizedStringKey("Choose Another File...")
                    )
                }
            }
            .disabled(isInspecting || isRestoring)
        }
        .modifier(CardStyle())
    }

    private var encryptedBackupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.fill")
                    .font(.title3)
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey("Legacy Encrypted Backup Detected"))
                        .font(.subheadline.weight(.semibold))
                    Text(LocalizedStringKey("This backup was created by an older version of MDWriter and is password protected. Enter the password to continue."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 8) {
                SecureField(LocalizedStringKey("Decryption Password"), text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        decryptAndInspect()
                    }

                Button {
                    decryptAndInspect()
                } label: {
                    Text(LocalizedStringKey("Decrypt & Inspect"))
                }
                .disabled(password.isEmpty || isInspecting)
            }

            if let passwordError {
                Text(passwordError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.40), lineWidth: 1)
        )
    }

    private func summaryCard(_ summary: BackupPreviewSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(LocalizedStringKey("Backup Summary"))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Text(LocalizedStringKey("Version"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(summary.version)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
                Image(systemName: "calendar")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(LocalizedStringKey("Created"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(summary.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
            }

            Divider()

            HStack(spacing: 10) {
                statTile(
                    icon: "folder.fill",
                    value: summary.folderCount,
                    label: LocalizedStringKey("Folders"),
                    tint: .accentColor
                )
                statTile(
                    icon: "doc.text.fill",
                    value: summary.noteCount,
                    label: LocalizedStringKey("Notes"),
                    tint: .blue
                )
                statTile(
                    icon: "photo.fill",
                    value: summary.imageCount,
                    label: LocalizedStringKey("Images"),
                    tint: .purple
                )
            }
        }
        .modifier(CardStyle())
    }

    private var restoreModeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(LocalizedStringKey("Restore Mode"))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }

            Picker(LocalizedStringKey("Restore Mode"), selection: $restoreMode) {
                Text(LocalizedStringKey("Merge with Current Library (Recommended)"))
                    .tag(BackupRestoreMode.merge)
                Text(LocalizedStringKey("Replace Entire Library"))
                    .tag(BackupRestoreMode.replace)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .disabled(isRestoring)

            modeDescription
        }
        .modifier(CardStyle())
    }

    @ViewBuilder
    private var modeDescription: some View {
        switch restoreMode {
        case .merge:
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Text(LocalizedStringKey("Notes are merged by note ID. Conflicting versions are kept automatically as history snapshots, and existing notes are never deleted."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .replace:
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text(LocalizedStringKey("All current notes and folders will be erased and replaced by this backup. A safety snapshot is written to Application Support/MDWriter/SafetyBackups before the restore begins."))
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func restoreResultCard(_ result: BackupRestoreResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey("Restore Complete"))
                        .font(.subheadline.weight(.semibold))
                    Text(LocalizedStringKey("Your library has been restored from the backup."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            Divider()

            resultRow(
                icon: "folder.fill",
                title: LocalizedStringKey("Folders added"),
                value: result.foldersAdded
            )
            resultRow(
                icon: "doc.text.fill",
                title: LocalizedStringKey("Notes added"),
                value: result.notesAdded
            )
            resultRow(
                icon: "arrow.triangle.2.circlepath",
                title: LocalizedStringKey("Notes updated"),
                value: result.notesUpdated
            )
            resultRow(
                icon: "clock.arrow.circlepath",
                title: LocalizedStringKey("Conflicts kept as snapshots"),
                value: result.conflictsSavedAsSnapshots
            )
            resultRow(
                icon: "photo.on.rectangle",
                title: LocalizedStringKey("Images restored"),
                value: result.imagesRestored
            )
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.green.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.green.opacity(0.40), lineWidth: 1)
        )
    }

    private func safetyBackupNote(_ url: URL) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text(LocalizedStringKey("Safety Backup Created"))
                    .font(.caption.weight(.semibold))
                Text(url.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 0)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Text(LocalizedStringKey("Reveal in Finder"))
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
    }

    // MARK: - Reusable Pieces

    private func statTile(icon: String, value: Int?, label: LocalizedStringKey, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(tint)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let value {
                Text(value.formatted())
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 1)
        )
    }

    private func resultRow(icon: String, title: LocalizedStringKey, value: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(title)
                .font(.caption)
            Spacer(minLength: 0)
            Text(value.formatted())
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.red)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.red.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.red.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Footer

    @ViewBuilder
    private var footerBar: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)

            switch action {
            case .create:
                if let savedFileURL {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([savedFileURL])
                    } label: {
                        Label(LocalizedStringKey("Reveal in Finder"), systemImage: "folder")
                    }
                    Button(LocalizedStringKey("Done")) {
                        isPresented = false
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(LocalizedStringKey("Cancel")) {
                        isPresented = false
                    }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)

                    Button {
                        presentSavePanel()
                    } label: {
                        if isSaving {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(LocalizedStringKey("Save Backup (.mdwbk)..."))
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || isLoadingStats)
                }

            case .restore:
                if restoreResult != nil {
                    Button(LocalizedStringKey("Done")) {
                        isPresented = false
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(LocalizedStringKey("Cancel")) {
                        isPresented = false
                    }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRestoring)

                    Button {
                        performRestore()
                    } label: {
                        if isRestoring {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(LocalizedStringKey("Restore Library"))
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isSummaryReady || isInspecting || isRestoring)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Statistics

    private func loadLibraryStats() {
        guard stats == nil, !isLoadingStats else { return }
        isLoadingStats = true
        defer { isLoadingStats = false }

        do {
            let root = try BackupManager.shared.createBackupRoot(
                context: modelContext,
                includeImages: false
            )
            let counts = BackupManager.shared.countStats(in: root)
            let imageCount = BackupManager.shared.referencedImages(in: root).count
            stats = BackupLibraryStats(
                folders: counts.folders,
                notes: counts.notes,
                images: imageCount
            )
        } catch {
            createError = error.localizedDescription
        }
    }

    // MARK: - Create Flow

    private func presentSavePanel() {
        let panel = NSSavePanel()
        panel.title = String(localized: "Save Library Backup")
        panel.prompt = String(localized: "Save")
        panel.nameFieldStringValue = Self.defaultBackupFileName()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowedContentTypes = Self.savePanelContentTypes()

        guard panel.runModal() == .OK, let picked = panel.url else { return }

        let url: URL
        if picked.pathExtension.lowercased() == "mdwbk" {
            url = picked
        } else {
            url = picked.appendingPathExtension("mdwbk")
        }

        saveBackup(to: url)
    }

    private func saveBackup(to url: URL) {
        guard !isSaving else { return }
        createError = nil
        isSaving = true

        Task { @MainActor in
            defer { isSaving = false }
            do {
                let data = try BackupManager.shared.createBackupData(
                    context: modelContext,
                    includeImages: includeImages
                )
                try await Self.writeData(data, to: url)
                savedFileURL = url
            } catch {
                createError = error.localizedDescription
            }
        }
    }

    // MARK: - Restore Flow

    private func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Backup File")
        panel.prompt = String(localized: "Choose")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = Self.openPanelContentTypes()

        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadBackupFile(from: url)
    }

    private func loadBackupFile(from url: URL) {
        restoreError = nil
        restoreResult = nil
        safetyBackupURL = nil
        summary = nil
        isSummaryReady = false
        needsPassword = false
        passwordError = nil
        password = ""
        decryptionPassword = nil
        selectedFileName = url.lastPathComponent
        isInspecting = true

        Task { @MainActor in
            defer { isInspecting = false }
            do {
                let data = try await Self.readData(at: url)
                backupData = data
                let inspected = try BackupManager.shared.inspectBackup(data: data)
                applyInspection(inspected, passwordUsed: nil)
            } catch {
                backupData = nil
                restoreError = error.localizedDescription
            }
        }
    }

    private func decryptAndInspect() {
        guard let data = backupData, !password.isEmpty, !isInspecting else { return }
        passwordError = nil
        restoreError = nil
        isInspecting = true
        let attempt = password

        Task { @MainActor in
            defer { isInspecting = false }
            do {
                let inspected = try BackupManager.shared.inspectBackup(data: data, password: attempt)
                applyInspection(inspected, passwordUsed: attempt)
            } catch {
                isSummaryReady = false
                passwordError = String(localized: "Incorrect password. Please try again.")
            }
        }
    }

    private func applyInspection(_ inspected: BackupPreviewSummary, passwordUsed: String?) {
        summary = inspected
        decryptionPassword = passwordUsed

        if inspected.isEncrypted, passwordUsed == nil {
            // Encrypted legacy backup with no password yet: ask for it.
            needsPassword = true
            isSummaryReady = false
            passwordError = nil
            if let master = CryptoManager.shared.getMasterPassword(), !master.isEmpty {
                // One-click pre-fill so the user can simply confirm.
                password = master
            }
        } else {
            needsPassword = false
            passwordError = nil
            isSummaryReady = true
        }
    }

    private func performRestore() {
        guard let data = backupData, isSummaryReady, !isRestoring else { return }
        restoreError = nil
        isRestoring = true
        let mode = restoreMode
        let pwd = decryptionPassword

        Task { @MainActor in
            defer { isRestoring = false }

            if mode == .replace {
                safetyBackupURL = BackupManager.shared.saveSafetyBackup(context: modelContext)
            }

            do {
                let result = try BackupManager.shared.restoreBackup(
                    from: data,
                    password: pwd,
                    context: modelContext,
                    mode: mode
                )
                restoreResult = result
            } catch {
                restoreError = error.localizedDescription
            }
        }
    }

    // MARK: - File Helpers

    private static func savePanelContentTypes() -> [UTType] {
        if let mdwbk = UTType(filenameExtension: "mdwbk") {
            return [mdwbk]
        }
        return [.data]
    }

    private static func openPanelContentTypes() -> [UTType] {
        var types: [UTType] = []
        if let mdwbk = UTType(filenameExtension: "mdwbk") {
            types.append(mdwbk)
        }
        types.append(.json)
        types.append(.data)
        return types
    }

    private static func defaultBackupFileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "MDWriter-Backup-\(formatter.string(from: Date())).mdwbk"
    }

    nonisolated private static func readData(at url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            try Data(contentsOf: url, options: [.mappedIfSafe])
        }.value
    }

    nonisolated private static func writeData(_ data: Data, to url: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            try data.write(to: url, options: .atomic)
        }.value
    }
}

// MARK: - Card Style

private struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
            )
    }
}
