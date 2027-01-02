//
//  CloudFolderSyncProvider.swift
//  MDWriter
//
//  Sync transport backed by a local folder that is synchronized by a cloud
//  storage client (iCloud Drive, Dropbox, OneDrive, Google Drive, ...).
//

import Foundation

// MARK: - Detected Cloud Folder

public struct DetectedCloudFolder: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let systemImage: String
    public let url: URL

    public init(id: String, name: String, systemImage: String, url: URL) {
        self.id = id
        self.name = name
        self.systemImage = systemImage
        self.url = url
    }
}

// MARK: - Cloud Folder Detector

public enum CloudFolderDetector {
    /// Folder name used inside every cloud provider root.
    private static let appFolderName = "MDWriter"

    public static func detectAvailableFolders() -> [DetectedCloudFolder] {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let cloudStorage = home.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        var folders: [DetectedCloudFolder] = []

        // iCloud Drive
        let iCloudRoot = home
            .appendingPathComponent("Library/Mobile Documents", isDirectory: true)
            .appendingPathComponent("com~apple~CloudDocs", isDirectory: true)
        if isDirectory(iCloudRoot, fileManager: fileManager) {
            folders.append(
                DetectedCloudFolder(
                    id: "icloud",
                    name: String(localized: "iCloud Drive"),
                    systemImage: "icloud",
                    url: iCloudRoot.appendingPathComponent(appFolderName, isDirectory: true)
                )
            )
        }

        // Dropbox (legacy location or FileProvider location)
        let dropboxCandidates = [
            home.appendingPathComponent("Dropbox", isDirectory: true),
            cloudStorage.appendingPathComponent("Dropbox", isDirectory: true)
        ]
        if let dropboxRoot = dropboxCandidates.first(where: { isDirectory($0, fileManager: fileManager) }) {
            folders.append(
                DetectedCloudFolder(
                    id: "dropbox",
                    name: String(localized: "Dropbox"),
                    systemImage: "shippingbox",
                    url: dropboxRoot
                        .appendingPathComponent("Apps", isDirectory: true)
                        .appendingPathComponent(appFolderName, isDirectory: true)
                )
            )
        }

        // OneDrive & Google Drive live inside ~/Library/CloudStorage
        let cloudEntries = (try? fileManager.contentsOfDirectory(
            at: cloudStorage,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let sortedCloudDirs = cloudEntries
            .filter { isDirectory($0, fileManager: fileManager) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        let oneDriveDirs = sortedCloudDirs.filter { $0.lastPathComponent.hasPrefix("OneDrive") }
        for (index, entry) in oneDriveDirs.enumerated() {
            let label = oneDriveDirs.count == 1 ? "OneDrive" : "OneDrive \(index + 1)"
            folders.append(
                DetectedCloudFolder(
                    id: "onedrive-\(entry.lastPathComponent)",
                    name: label,
                    systemImage: "cloud",
                    url: entry.appendingPathComponent(appFolderName, isDirectory: true)
                )
            )
        }

        let googleDriveDirs = sortedCloudDirs.filter { $0.lastPathComponent.hasPrefix("GoogleDrive") }
        for (index, entry) in googleDriveDirs.enumerated() {
            let label = googleDriveDirs.count == 1 ? "Google Drive" : "Google Drive \(index + 1)"
            folders.append(
                DetectedCloudFolder(
                    id: "google-drive-\(entry.lastPathComponent)",
                    name: label,
                    systemImage: "externaldrive.badge.icloud",
                    url: entry.appendingPathComponent(appFolderName, isDirectory: true)
                )
            )
        }

        return folders
    }

    private static func isDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        var isDirectoryValue: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectoryValue) else {
            return false
        }
        return isDirectoryValue.boolValue
    }
}

// MARK: - Cloud Folder Sync Provider

public struct CloudFolderSyncProvider: SyncTransportProvider {
    public let kind: SyncProviderKind = .cloudFolder

    public static let vaultFileName = "mdwriter_vault.mdwbk"
    public static let imagesDirectoryName = "images"
    private static let probeFileName = ".mdwriter_probe"

    private let folderURL: URL
    private let securityBookmarkData: Data?

    public init(folderURL: URL, securityBookmarkData: Data? = nil) {
        self.folderURL = folderURL
        self.securityBookmarkData = securityBookmarkData
    }

    // MARK: SyncTransportProvider

    public func testConnection() async throws -> String {
        try withRoot { root in
            let fileManager = FileManager.default
            try self.createDirectoryIfNeeded(root, fileManager: fileManager)
            let imagesURL = root.appendingPathComponent(Self.imagesDirectoryName, isDirectory: true)
            try self.createDirectoryIfNeeded(imagesURL, fileManager: fileManager)

            let probeURL = root.appendingPathComponent(Self.probeFileName, isDirectory: false)
            let payload = Data("mdwriter-probe-\(UUID().uuidString)".utf8)
            try self.coordinatedWrite(payload, to: probeURL)
            let readBack = try self.coordinatedReadData(at: probeURL)
            _ = try? self.coordinatedRemove(at: probeURL)

            guard readBack == payload else {
                throw SyncError.folderAccessDenied(root.path)
            }
            return String(localized: "Cloud folder is ready for synchronization.")
        }
    }

    public func fetchRemoteVault() async throws -> SyncRemoteSnapshot? {
        try withRoot { root -> SyncRemoteSnapshot? in
            let vaultURL = root.appendingPathComponent(Self.vaultFileName, isDirectory: false)
            guard FileManager.default.fileExists(atPath: vaultURL.path) else {
                return nil
            }
            let result = try self.coordinatedReadVault(at: vaultURL)
            return SyncRemoteSnapshot(
                vaultData: result.data,
                revision: result.revision,
                modifiedAt: result.modifiedAt
            )
        }
    }

    public func uploadVault(_ data: Data, expectedRevision: String?) async throws -> String? {
        // `expectedRevision` is not enforced here: conflicts are resolved by the sync
        // engine, and the cloud client itself may rewrite the file underneath us.
        try withRoot { root -> String? in
            try self.ensureBaseDirectories(in: root)
            let vaultURL = root.appendingPathComponent(Self.vaultFileName, isDirectory: false)
            try self.coordinatedWrite(data, to: vaultURL)
            return try self.vaultRevision(at: vaultURL)
        }
    }

    public func listRemoteImages() async throws -> Set<String> {
        try withRoot { root -> Set<String> in
            let imagesURL = root.appendingPathComponent(Self.imagesDirectoryName, isDirectory: true)
            guard FileManager.default.fileExists(atPath: imagesURL.path) else {
                return []
            }
            return try self.coordinatedListFileNames(in: imagesURL)
        }
    }

    public func downloadImage(named filename: String) async throws -> Data {
        let name = try imageFileName(filename)
        return try withRoot { root -> Data in
            let imagesURL = root.appendingPathComponent(Self.imagesDirectoryName, isDirectory: true)
            let imageURL = imagesURL.appendingPathComponent(name, isDirectory: false)
            guard FileManager.default.fileExists(atPath: imageURL.path) else {
                throw SyncError.folderAccessDenied(imageURL.path)
            }
            return try self.coordinatedReadData(at: imageURL)
        }
    }

    public func uploadImage(_ data: Data, named filename: String) async throws {
        let name = try imageFileName(filename)
        try withRoot { root in
            let imagesURL = root.appendingPathComponent(Self.imagesDirectoryName, isDirectory: true)
            try self.createDirectoryIfNeeded(imagesURL)
            let imageURL = imagesURL.appendingPathComponent(name, isDirectory: false)
            try self.coordinatedWrite(data, to: imageURL)
        }
    }

    // MARK: Root Access

    private func resolveRootURL() throws -> URL {
        if let securityBookmarkData {
            var staleWithScope = false
            if let resolved = try? URL(
                resolvingBookmarkData: securityBookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &staleWithScope
            ) {
                return resolved
            }
            var stalePlain = false
            if let resolved = try? URL(
                resolvingBookmarkData: securityBookmarkData,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stalePlain
            ) {
                return resolved
            }
            throw SyncError.folderAccessDenied(folderURL.path)
        }
        return folderURL
    }

    /// Resolves the sync root, balances security-scoped access and validates that
    /// the root is a directory when it already exists.
    private func withRoot<T>(_ body: (URL) throws -> T) throws -> T {
        let root = try resolveRootURL()
        let didStartAccessing = root.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                root.stopAccessingSecurityScopedResource()
            }
        }

        var isDirectoryValue: ObjCBool = false
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: root.path, isDirectory: &isDirectoryValue),
           !isDirectoryValue.boolValue {
            throw SyncError.folderAccessDenied(root.path)
        }

        return try body(root)
    }

    // MARK: Directory Helpers

    private func ensureBaseDirectories(in root: URL) throws {
        let fileManager = FileManager.default
        try createDirectoryIfNeeded(root, fileManager: fileManager)
        let imagesURL = root.appendingPathComponent(Self.imagesDirectoryName, isDirectory: true)
        try createDirectoryIfNeeded(imagesURL, fileManager: fileManager)
    }

    private func createDirectoryIfNeeded(_ url: URL, fileManager: FileManager = .default) throws {
        var isDirectoryValue: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectoryValue) {
            guard isDirectoryValue.boolValue else {
                throw SyncError.folderAccessDenied(url.path)
            }
            return
        }
        do {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw localAccessError(error, url: url)
        }
    }

    // MARK: Coordinated File Access

    private func coordinatedReadData(at url: URL) throws -> Data {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        let box = CoordinationBox()
        var coordinationError: NSError?

        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { accessURL in
            do {
                box.data = try Data(contentsOf: accessURL)
            } catch {
                box.error = error
            }
        }

        if let error = box.error { throw localAccessError(error, url: url) }
        if let coordinationError { throw localAccessError(coordinationError, url: url) }
        guard let data = box.data else { throw SyncError.folderAccessDenied(url.path) }
        return data
    }

    private func coordinatedReadVault(at url: URL) throws -> (data: Data, revision: String, modifiedAt: Date?) {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        let box = CoordinationBox()
        var coordinationError: NSError?

        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { accessURL in
            do {
                box.data = try Data(contentsOf: accessURL)
                let attributes = try FileManager.default.attributesOfItem(atPath: accessURL.path)
                let modifiedAt = attributes[.modificationDate] as? Date
                let size = (attributes[.size] as? NSNumber)?.int64Value ?? Int64(box.data?.count ?? 0)
                box.modifiedAt = modifiedAt
                box.revision = Self.revisionString(modifiedAt: modifiedAt, size: size)
            } catch {
                box.error = error
            }
        }

        if let error = box.error { throw localAccessError(error, url: url) }
        if let coordinationError { throw localAccessError(coordinationError, url: url) }
        guard let data = box.data, let revision = box.revision else {
            throw SyncError.folderAccessDenied(url.path)
        }
        return (data, revision, box.modifiedAt)
    }

    private func coordinatedWrite(_ data: Data, to url: URL) throws {
        try createDirectoryIfNeeded(url.deletingLastPathComponent())

        let coordinator = NSFileCoordinator(filePresenter: nil)
        let box = CoordinationBox()
        var coordinationError: NSError?

        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { accessURL in
            do {
                let fm = FileManager.default
                let tempURL = accessURL
                    .deletingLastPathComponent()
                    .appendingPathComponent(".\(accessURL.lastPathComponent).tmp-\(UUID().uuidString)")
                try data.write(to: tempURL, options: [])
                if fm.fileExists(atPath: accessURL.path) {
                    _ = try fm.replaceItemAt(accessURL, withItemAt: tempURL)
                } else {
                    try fm.moveItem(at: tempURL, to: accessURL)
                }
            } catch {
                box.error = error
            }
        }

        if let error = box.error { throw localAccessError(error, url: url) }
        if let coordinationError { throw localAccessError(coordinationError, url: url) }
    }

    private func coordinatedListFileNames(in directory: URL) throws -> Set<String> {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        let box = CoordinationBox()
        var coordinationError: NSError?

        coordinator.coordinate(readingItemAt: directory, options: [], error: &coordinationError) { accessURL in
            do {
                let contents = try FileManager.default.contentsOfDirectory(
                    at: accessURL,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )
                var names = Set<String>()
                for item in contents {
                    let values = try? item.resourceValues(forKeys: [.isRegularFileKey])
                    if values?.isRegularFile == false { continue }
                    names.insert(item.lastPathComponent)
                }
                box.names = names
            } catch {
                box.error = error
            }
        }

        if let error = box.error { throw localAccessError(error, url: directory) }
        if let coordinationError { throw localAccessError(coordinationError, url: directory) }
        return box.names
    }

    private func coordinatedRemove(at url: URL) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        let box = CoordinationBox()
        var coordinationError: NSError?

        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { accessURL in
            do {
                if FileManager.default.fileExists(atPath: accessURL.path) {
                    try FileManager.default.removeItem(at: accessURL)
                }
            } catch {
                box.error = error
            }
        }

        if let error = box.error { throw localAccessError(error, url: url) }
        if let coordinationError { throw localAccessError(coordinationError, url: url) }
    }

    // MARK: Revisions & Validation

    private func vaultRevision(at url: URL) throws -> String {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let modifiedAt = attributes[.modificationDate] as? Date
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            return Self.revisionString(modifiedAt: modifiedAt, size: size)
        } catch {
            throw localAccessError(error, url: url)
        }
    }

    private static func revisionString(modifiedAt: Date?, size: Int64) -> String {
        let reference = modifiedAt ?? Date(timeIntervalSince1970: 0)
        let milliseconds = Int64((reference.timeIntervalSince1970 * 1000).rounded())
        return "\(milliseconds)-\(size)"
    }

    private func imageFileName(_ filename: String) throws -> String {
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (trimmed as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !trimmed.contains("/") else {
            throw SyncError.notConfigured(String(localized: "Invalid image file name."))
        }
        return name
    }

    private func localAccessError(_ error: Error, url: URL) -> SyncError {
        if let syncError = error as? SyncError {
            return syncError
        }
        let nsError = error as NSError
        switch (nsError.domain, nsError.code) {
        case (NSCocoaErrorDomain, NSFileReadNoPermissionError),
             (NSCocoaErrorDomain, NSFileWriteNoPermissionError),
             (NSCocoaErrorDomain, NSFileReadUnknownError),
             (NSCocoaErrorDomain, NSFileNoSuchFileError),
             (NSCocoaErrorDomain, NSFileWriteVolumeReadOnlyError),
             (NSPOSIXErrorDomain, Int(EACCES)),
             (NSPOSIXErrorDomain, Int(ENOENT)),
             (NSPOSIXErrorDomain, Int(EROFS)):
            return .folderAccessDenied(url.path)
        default:
            return .networkError(nsError.localizedDescription)
        }
    }

    // MARK: - Coordination Box

    /// Mutable storage handed to `NSFileCoordinator` accessors. The accessor is invoked
    /// synchronously by the coordinator, so no concurrent access can occur.
    private final class CoordinationBox: @unchecked Sendable {
        var data: Data?
        var error: Error?
        var modifiedAt: Date?
        var revision: String?
        var names: Set<String> = []
    }
}
