//
//  SyncCoordinator.swift
//  MDWriter
//
//  Unified multi-provider sync orchestrator.
//  - Git provider: readable Markdown tree via local Git (pull → merge → push)
//  - Transport providers (Cloud Folder / WebDAV / S3 / Dropbox API):
//      fetch remote vault → merge → incremental image sync → upload vault
//
//  Swift 6 / strict concurrency: every stored state mutation happens on the MainActor.
//  Secrets live in Keychain via CryptoManager; only non-sensitive fields use @AppStorage.
//

import Combine
import Foundation
import SwiftData
import SwiftUI

@MainActor
public final class SyncCoordinator: ObservableObject {

    // MARK: - Singleton

    public static let shared = SyncCoordinator()

    // MARK: - UserDefaults Keys

    private enum DefaultsKey {
        static let cloudFolderBookmark = "syncCloudFolderBookmark"
        static let legacyDropboxMigrated = "syncLegacyDropboxMigrated"

        // Legacy (pre-unified-sync) Dropbox keys
        static let legacyDropboxEnabled = "dropboxSyncEnabled"
        static let legacyDropboxToken = "dropboxAPIToken"
        static let legacyDropboxFolder = "dropboxFolderPath"
    }

    // MARK: - Non-sensitive @AppStorage Configuration

    @AppStorage("syncEnabled")
    public var isSyncEnabled: Bool = false {
        didSet { handleConfigurationChange() }
    }

    @AppStorage("syncProviderKind")
    public var selectedProviderRaw: String = SyncProviderKind.cloudFolder.rawValue {
        didSet { handleConfigurationChange() }
    }

    @AppStorage("syncAutoIntervalMinutes")
    public var autoSyncIntervalMinutes: Int = 15 {
        didSet { configureTimer() }
    }

    @AppStorage("syncOnLaunch")
    public var syncOnLaunch: Bool = true

    @AppStorage("syncOnQuit")
    public var syncOnQuit: Bool = true

    @AppStorage("syncLastTimestamp")
    public var lastSyncTimestamp: Double = 0

    // Cloud Folder
    @AppStorage("syncCloudFolderPath")
    public var cloudFolderPath: String = ""

    // WebDAV
    @AppStorage("syncWebDAVServerURL")
    public var webDAVServerURL: String = ""

    @AppStorage("syncWebDAVRemotePath")
    public var webDAVRemotePath: String = "/MDWriter"

    @AppStorage("syncWebDAVUsername")
    public var webDAVUsername: String = ""

    // S3 compatible
    @AppStorage("syncS3EndpointURL")
    public var s3EndpointURL: String = ""

    @AppStorage("syncS3Region")
    public var s3Region: String = "auto"

    @AppStorage("syncS3Bucket")
    public var s3Bucket: String = ""

    @AppStorage("syncS3Prefix")
    public var s3Prefix: String = "mdwriter/"

    @AppStorage("syncS3AccessKeyID")
    public var s3AccessKeyID: String = ""

    @AppStorage("syncS3UsePathStyle")
    public var s3UsePathStyle: Bool = true

    // Git
    @AppStorage("syncGitLocalRepoPath")
    public var gitLocalRepoPath: String = ""

    @AppStorage("syncGitRemoteURL")
    public var gitRemoteURL: String = ""

    @AppStorage("syncGitBranch")
    public var gitBranch: String = "main"

    // Dropbox API
    @AppStorage("syncDropboxRemoteFolder")
    public var dropboxRemoteFolder: String = "/MDWriter"

    // MARK: - Published State

    @Published
    public private(set) var state: SyncState = .disabled

    @Published
    public private(set) var lastRunResult: SyncRunResult?

    // MARK: - Private State

    private var modelContainer: ModelContainer?
    private var syncTimer: Timer?
    private var syncTask: Task<Void, Never>?

    // MARK: - Init

    private init() {}

    // MARK: - Provider Bridging

    public var selectedProvider: SyncProviderKind {
        get { SyncProviderKind(rawValue: selectedProviderRaw) ?? .cloudFolder }
        set { selectedProviderRaw = newValue.rawValue }
    }

    /// 实际使用的云盘同步目录：优先用户配置，其次自动探测，最后回退到 `~/Documents/MDWriterSync`。
    public var effectiveCloudFolderURL: URL {
        let trimmed = cleaned(cloudFolderPath)
        if !trimmed.isEmpty {
            return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
        }
        if let detected = CloudFolderDetector.detectAvailableFolders().first?.url {
            return detected
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Documents", isDirectory: true)
        return documents.appendingPathComponent("MDWriterSync", isDirectory: true)
    }

    /// 实际使用的本地 Git 仓库目录：优先用户配置，否则使用 Provider 默认值。
    public var effectiveGitRepoURL: URL {
        let trimmed = cleaned(gitLocalRepoPath)
        if !trimmed.isEmpty {
            return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
        }
        return GitSyncProvider.defaultLocalRepoURL
    }

    // MARK: - Configuration

    public func configure(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer

        // 一次性迁移旧 Dropbox 配置（含把明文 token 挪进 Keychain）。
        migrateLegacyDropboxSettingsIfNeeded()

        if isSyncEnabled {
            if lastSyncTimestamp > 0 {
                state = .success(Date(timeIntervalSince1970: lastSyncTimestamp))
            } else {
                state = .idle
            }
        } else {
            state = .disabled
        }

        configureTimer()
    }

    /// 保存用户选择的云盘目录，并尽量生成 security-scoped bookmark（沙盒外访问权限）。
    public func selectCloudFolder(url: URL) {
        cloudFolderPath = url.path

        #if os(macOS)
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            UserDefaults.standard.set(bookmark, forKey: DefaultsKey.cloudFolderBookmark)
        } catch {
            // 非沙盒路径或普通文件系统目录无法生成 security-scoped bookmark，
            // 此时仅保留路径回退，不视为错误。
        }
        #endif
    }

    // MARK: - Keychain Secrets

    /// 写入一条凭据；传入空字符串等价于删除。
    @discardableResult
    public func saveSecret(_ value: String, account: String) -> Bool {
        if value.isEmpty {
            deleteSecret(account: account)
            return true
        }
        return CryptoManager.shared.saveSecret(value, account: account)
    }

    /// 读取一条凭据；不存在时返回空字符串。
    public func getSecret(account: String) -> String {
        CryptoManager.shared.getSecret(account: account) ?? ""
    }

    /// 该凭据是否存在且非空。
    public func hasSecret(account: String) -> Bool {
        !cleaned(CryptoManager.shared.getSecret(account: account) ?? "").isEmpty
    }

    private func deleteSecret(account: String) {
        CryptoManager.shared.deleteSecret(account: account)
    }

    // MARK: - Connection Test

    public func testConnection() async -> Result<String, Error> {
        do {
            if selectedProvider == .git {
                let provider = try makeGitProvider()
                let message = try await provider.testConnection()
                return .success(message)
            } else {
                let provider = try makeTransportProvider()
                let message = try await provider.testConnection()
                return .success(message)
            }
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Provider Factories

    private func makeGitProvider() throws -> GitSyncProvider {
        let remote = cleaned(gitRemoteURL)
        guard !remote.isEmpty else {
            throw SyncError.notConfigured(String(localized: "Enter the remote Git repository URL first."))
        }

        let branchName = cleaned(gitBranch)
        let token = cleaned(getSecret(account: SyncSecretAccount.gitToken))

        let config = GitSyncConfiguration(
            localRepoPath: effectiveGitRepoURL.path,
            remoteURL: remote,
            branch: branchName.isEmpty ? "main" : branchName,
            personalAccessToken: token.isEmpty ? nil : token
        )
        return GitSyncProvider(config: config)
    }

    private func makeTransportProvider() throws -> any SyncTransportProvider {
        switch selectedProvider {
        case .cloudFolder:
            let folderURL = effectiveCloudFolderURL
            let bookmark = UserDefaults.standard.data(forKey: DefaultsKey.cloudFolderBookmark)
            return CloudFolderSyncProvider(folderURL: folderURL, securityBookmarkData: bookmark)

        case .webDAV:
            let serverURL = cleaned(webDAVServerURL)
            guard !serverURL.isEmpty else {
                throw SyncError.notConfigured(String(localized: "Enter the WebDAV server URL first."))
            }
            let username = cleaned(webDAVUsername)
            guard !username.isEmpty else {
                throw SyncError.missingCredentials(String(localized: "Enter the WebDAV username first."))
            }
            let password = getSecret(account: SyncSecretAccount.webDAVPassword)
            guard !password.isEmpty else {
                throw SyncError.missingCredentials(String(localized: "WebDAV password is missing. Please save it again in Sync settings."))
            }
            let config = WebDAVConfiguration(
                serverURL: serverURL,
                remotePath: normalizedAbsolutePath(webDAVRemotePath, fallback: "/MDWriter"),
                username: username,
                password: password
            )
            return WebDAVSyncProvider(config: config)

        case .s3:
            let endpoint = cleaned(s3EndpointURL)
            guard !endpoint.isEmpty else {
                throw SyncError.notConfigured(String(localized: "Enter the S3 endpoint URL first."))
            }
            let bucket = cleaned(s3Bucket)
            guard !bucket.isEmpty else {
                throw SyncError.notConfigured(String(localized: "Enter the S3 bucket name first."))
            }
            let accessKey = cleaned(s3AccessKeyID)
            guard !accessKey.isEmpty else {
                throw SyncError.missingCredentials(String(localized: "S3 Access Key ID is missing."))
            }
            let secretKey = getSecret(account: SyncSecretAccount.s3SecretKey)
            guard !secretKey.isEmpty else {
                throw SyncError.missingCredentials(String(localized: "S3 Secret Access Key is missing. Please save it again in Sync settings."))
            }
            let region = cleaned(s3Region)
            let prefix = cleaned(s3Prefix)
            let config = S3Configuration(
                endpointURL: endpoint,
                region: region.isEmpty ? "auto" : region,
                bucket: bucket,
                prefix: prefix.isEmpty ? "mdwriter/" : prefix,
                accessKeyID: accessKey,
                secretAccessKey: secretKey,
                usePathStyle: s3UsePathStyle
            )
            return S3SyncProvider(config: config)

        case .dropboxAPI:
            let token = cleaned(getSecret(account: SyncSecretAccount.dropboxToken))
            guard !token.isEmpty else {
                throw SyncError.missingCredentials(String(localized: "Dropbox access token is missing. Please save it again in Sync settings."))
            }
            let config = DropboxAPIConfiguration(
                accessToken: token,
                remoteFolder: normalizedAbsolutePath(dropboxRemoteFolder, fallback: "/MDWriter")
            )
            return DropboxAPISyncProvider(config: config)

        case .git:
            throw SyncError.notConfigured(String(localized: "Git provider uses a dedicated sync flow."))
        }
    }

    // MARK: - Sync Entry Points

    public func performSync(trigger: SyncTrigger = .manual) {
        guard isSyncEnabled else {
            state = .disabled
            return
        }
        guard !state.isSyncing else { return }
        guard let container = modelContainer else {
            state = .error(String(localized: "Library container is not ready."))
            return
        }

        let previousSyncDate: Date? = lastSyncTimestamp > 0
            ? Date(timeIntervalSince1970: lastSyncTimestamp)
            : nil
        let kind = selectedProvider

        syncTask?.cancel()
        syncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.executeSync(kind: kind, container: container, lastSyncDate: previousSyncDate)
            self.syncTask = nil
        }
    }

    public func syncOnLaunchIfNeeded() {
        guard isSyncEnabled, syncOnLaunch else { return }
        performSync(trigger: .launch)
    }

    public func syncOnQuitIfNeeded() {
        guard isSyncEnabled, syncOnQuit else { return }
        performSync(trigger: .quit)
    }

    /// 退出流程中可调用的等待版本：触发退出同步并最多等待 `timeout` 秒。
    public func syncOnQuitIfNeededAndWait(timeout: TimeInterval = 10) async {
        guard isSyncEnabled, syncOnQuit else { return }
        performSync(trigger: .quit)
        guard let task = syncTask else { return }

        await withTaskGroup(of: Void.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
            }
            await group.next()
            group.cancelAll()
        }
    }

    // MARK: - Sync Execution

    private func executeSync(kind: SyncProviderKind, container: ModelContainer, lastSyncDate: Date?) async {
        do {
            if kind == .git {
                try await runGitSync(container: container, lastSyncDate: lastSyncDate)
            } else {
                try await runTransportSync(container: container, lastSyncDate: lastSyncDate)
            }
        } catch is CancellationError {
            state = .idle
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    // MARK: Git Flow

    private func runGitSync(container: ModelContainer, lastSyncDate: Date?) async throws {
        // 1. 拉取最新远端内容（Markdown 文件树直接落盘到本地仓库工作区）
        state = .syncing(String(localized: "Pulling from Git..."))
        let provider = try makeGitProvider()
        let (remoteRoot, imagesDown) = try await provider.pullAndReadRemote(
            imagesDirectory: ImageManager.shared.imagesDirectoryURL
        )

        // 2. 合并到本地库
        var mergeRes = BackupRestoreResult(
            foldersAdded: 0,
            notesAdded: 0,
            notesUpdated: 0,
            conflictsSavedAsSnapshots: 0,
            imagesRestored: 0
        )
        if let remote = remoteRoot {
            state = .syncing(String(localized: "Merging changes..."))
            mergeRes = try BackupManager.shared.mergeBackupRoot(
                remote,
                into: container.mainContext,
                applyTombstones: true,
                lastSyncDate: lastSyncDate
            )
        }

        // 3. 导出合并后的库并推送
        let mergedRoot = try BackupManager.shared.createBackupRoot(
            context: container.mainContext,
            includeImages: false
        )
        state = .syncing(String(localized: "Pushing to Git..."))
        let (_, imagesUp, commitHash) = try await provider.writeAndPush(
            mergedRoot: mergedRoot,
            imagesDirectory: ImageManager.shared.imagesDirectoryURL
        )

        let now = Date()
        lastSyncTimestamp = now.timeIntervalSince1970
        lastRunResult = SyncRunResult(
            notesAdded: mergeRes.notesAdded,
            notesUpdated: mergeRes.notesUpdated,
            conflictsSaved: mergeRes.conflictsSavedAsSnapshots,
            imagesDownloaded: imagesDown,
            imagesUploaded: imagesUp,
            completedAt: now,
            detail: commitHash
        )
        state = .success(now)
    }

    // MARK: Transport Flow (Cloud Folder / WebDAV / S3 / Dropbox API)

    private func runTransportSync(container: ModelContainer, lastSyncDate: Date?) async throws {
        // 1. 拉取远端快照
        state = .syncing(String(localized: "Checking remote..."))
        let provider = try makeTransportProvider()
        let remoteSnap = try await provider.fetchRemoteVault()

        var mergeRes = BackupRestoreResult(
            foldersAdded: 0,
            notesAdded: 0,
            notesUpdated: 0,
            conflictsSavedAsSnapshots: 0,
            imagesRestored: 0
        )
        var remoteReferencedNames = Set<String>()

        if let snap = remoteSnap {
            // 旧版本加密 `.mdwbk` 无法直接合并：绝不能用本地库静默覆盖，必须先让用户解密恢复。
            if CryptoManager.shared.isEncrypted(data: snap.vaultData) {
                throw SyncError.notConfigured(
                    String(localized: "The remote vault is an encrypted backup file. Use \"Restore Backup\" to decrypt and restore it first, then sync again.")
                )
            }

            state = .syncing(String(localized: "Merging changes..."))
            let remoteRoot = try BackupManager.shared.decodeBackup(from: snap.vaultData)
            remoteReferencedNames = BackupManager.shared.referencedImages(in: remoteRoot)
            mergeRes = try BackupManager.shared.mergeBackupRoot(
                remoteRoot,
                into: container.mainContext,
                applyTombstones: true,
                lastSyncDate: lastSyncDate
            )
        }

        // 2. 导出合并结果（图片单独增量同步，避免塞进 vault）
        let mergedRoot = try BackupManager.shared.createBackupRoot(
            context: container.mainContext,
            includeImages: false
        )

        // 3. 图片增量同步
        state = .syncing(String(localized: "Syncing images..."))
        let localImageNames = BackupManager.shared.referencedImages(in: mergedRoot)
        let remoteImageNames = (try? await provider.listRemoteImages()) ?? []

        var imagesDownloaded = 0
        var imagesUploaded = 0

        // 3a. 下载本地缺失的（远端引用或合并结果引用的）图片
        let neededLocally = localImageNames.union(remoteReferencedNames)
        for filename in neededLocally.sorted() {
            guard ImageManager.shared.readImageData(named: filename) == nil else { continue }
            // 远端清单已知且不含该图片时跳过，避免无谓的 404 请求。
            if !remoteImageNames.isEmpty && !remoteImageNames.contains(filename) { continue }
            let data = try await provider.downloadImage(named: filename)
            if ImageManager.shared.saveImageData(data, preferredFilename: filename) {
                imagesDownloaded += 1
            }
        }

        // 3b. 上传远端缺失的本地引用图片
        for filename in localImageNames.subtracting(remoteImageNames).sorted() {
            guard let data = ImageManager.shared.readImageData(named: filename) else { continue }
            try await provider.uploadImage(data, named: filename)
            imagesUploaded += 1
        }

        // 4. 上传合并后的库
        state = .syncing(String(localized: "Uploading library..."))
        let vaultData = try BackupManager.shared.encodeBackupRoot(mergedRoot)
        _ = try await provider.uploadVault(vaultData, expectedRevision: remoteSnap?.revision)

        let now = Date()
        lastSyncTimestamp = now.timeIntervalSince1970
        lastRunResult = SyncRunResult(
            notesAdded: mergeRes.notesAdded,
            notesUpdated: mergeRes.notesUpdated,
            conflictsSaved: mergeRes.conflictsSavedAsSnapshots,
            imagesDownloaded: imagesDownloaded,
            imagesUploaded: imagesUploaded,
            completedAt: now,
            detail: nil
        )
        state = .success(now)
    }

    // MARK: - Timer

    private func configureTimer() {
        syncTimer?.invalidate()
        syncTimer = nil

        let minutes = autoSyncIntervalMinutes
        guard isSyncEnabled, minutes > 0 else { return }

        let interval = TimeInterval(minutes) * 60
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.performSync(trigger: .timer)
            }
        }
        timer.tolerance = min(60, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        syncTimer = timer
    }

    // MARK: - Configuration Change Handling

    private func handleConfigurationChange() {
        objectWillChange.send()

        if !isSyncEnabled {
            syncTimer?.invalidate()
            syncTimer = nil
            state = .disabled
            return
        }

        if case .disabled = state {
            if lastSyncTimestamp > 0 {
                state = .success(Date(timeIntervalSince1970: lastSyncTimestamp))
            } else {
                state = .idle
            }
        }
        configureTimer()
    }

    // MARK: - Legacy Dropbox Migration

    /// 一次性迁移 v1.x 旧 Dropbox 配置：
    /// - `dropboxSyncEnabled` / `dropboxFolderPath` → 新 key
    /// - `dropboxAPIToken`（明文）→ Keychain `SyncSecretAccount.dropboxToken`，随后从 UserDefaults 删除明文
    private func migrateLegacyDropboxSettingsIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: DefaultsKey.legacyDropboxMigrated) else { return }

        let legacyEnabled = defaults.bool(forKey: DefaultsKey.legacyDropboxEnabled)
        let legacyToken = cleaned(defaults.string(forKey: DefaultsKey.legacyDropboxToken) ?? "")
        let legacyFolder = cleaned(defaults.string(forKey: DefaultsKey.legacyDropboxFolder) ?? "")

        guard legacyEnabled || !legacyToken.isEmpty || !legacyFolder.isEmpty else {
            defaults.set(true, forKey: DefaultsKey.legacyDropboxMigrated)
            return
        }

        if !legacyFolder.isEmpty {
            dropboxRemoteFolder = normalizedAbsolutePath(legacyFolder, fallback: "/MDWriter")
        }

        if !legacyToken.isEmpty {
            // 先写入 Keychain，再彻底清除 UserDefaults 中的明文 token。
            _ = saveSecret(legacyToken, account: SyncSecretAccount.dropboxToken)
            defaults.removeObject(forKey: DefaultsKey.legacyDropboxToken)
        }

        if legacyEnabled {
            selectedProviderRaw = SyncProviderKind.dropboxAPI.rawValue
            isSyncEnabled = true
        }

        defaults.set(true, forKey: DefaultsKey.legacyDropboxMigrated)
    }

    // MARK: - String Helpers

    private func cleaned(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizedAbsolutePath(_ raw: String, fallback: String) -> String {
        let trimmed = cleaned(raw)
        let value = trimmed.isEmpty ? fallback : trimmed
        return value.hasPrefix("/") ? value : "/" + value
    }
}
