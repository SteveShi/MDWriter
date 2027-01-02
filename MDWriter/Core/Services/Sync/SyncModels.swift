//
//  SyncModels.swift
//  MDWriter
//
//  Unified Multi-Provider Sync Types & Transport Protocol
//

import Foundation

public enum SyncProviderKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case cloudFolder = "cloudFolder"
    case webDAV = "webDAV"
    case s3 = "s3"
    case git = "git"
    case dropboxAPI = "dropboxAPI"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cloudFolder:
            return String(localized: "Cloud Folder")
        case .webDAV:
            return String(localized: "WebDAV")
        case .s3:
            return String(localized: "S3-Compatible Storage")
        case .git:
            return String(localized: "Git Repository")
        case .dropboxAPI:
            return String(localized: "Dropbox API")
        }
    }

    public var subtitle: String {
        switch self {
        case .cloudFolder:
            return String(localized: "iCloud Drive, Dropbox, OneDrive, Google Drive, or any local folder")
        case .webDAV:
            return String(localized: "Nextcloud, Jianguoyun, Synology NAS, Alist, or any WebDAV server")
        case .s3:
            return String(localized: "Cloudflare R2, AWS S3, Backblaze B2, MinIO, or Aliyun OSS")
        case .git:
            return String(localized: "Readable Markdown folder tree synced via local Git to GitHub/GitLab/Gitee")
        case .dropboxAPI:
            return String(localized: "Direct bidirectional sync via Dropbox REST API v2")
        }
    }

    public var systemImage: String {
        switch self {
        case .cloudFolder:
            return "folder.badge.gearshape"
        case .webDAV:
            return "server.rack"
        case .s3:
            return "externaldrive.connected.to.line.below"
        case .git:
            return "arrow.triangle.branch"
        case .dropboxAPI:
            return "shippingbox"
        }
    }
}

public enum SyncState: Equatable, Sendable {
    case disabled
    case idle
    case syncing(String)
    case success(Date)
    case error(String)

    public var isSyncing: Bool {
        if case .syncing = self { return true }
        return false
    }

    public var localizedDescription: String {
        switch self {
        case .disabled:
            return String(localized: "Sync Disabled")
        case .idle:
            return String(localized: "Ready to sync")
        case .syncing(let stage):
            return stage.isEmpty ? String(localized: "Synchronizing...") : stage
        case .success(let date):
            let formatted = DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short)
            return "\(String(localized: "Last synced")): \(formatted)"
        case .error(let message):
            return message
        }
    }
}

public enum SyncTrigger: String, Sendable {
    case manual
    case timer
    case launch
    case quit
}

public struct SyncRemoteSnapshot: Sendable {
    public let vaultData: Data
    public let revision: String?
    public let modifiedAt: Date?

    public init(vaultData: Data, revision: String? = nil, modifiedAt: Date? = nil) {
        self.vaultData = vaultData
        self.revision = revision
        self.modifiedAt = modifiedAt
    }
}

public struct SyncRunResult: Sendable {
    public let notesAdded: Int
    public let notesUpdated: Int
    public let conflictsSaved: Int
    public let imagesDownloaded: Int
    public let imagesUploaded: Int
    public let completedAt: Date
    public let detail: String?

    public init(
        notesAdded: Int = 0,
        notesUpdated: Int = 0,
        conflictsSaved: Int = 0,
        imagesDownloaded: Int = 0,
        imagesUploaded: Int = 0,
        completedAt: Date = Date(),
        detail: String? = nil
    ) {
        self.notesAdded = notesAdded
        self.notesUpdated = notesUpdated
        self.conflictsSaved = conflictsSaved
        self.imagesDownloaded = imagesDownloaded
        self.imagesUploaded = imagesUploaded
        self.completedAt = completedAt
        self.detail = detail
    }
}

public enum SyncError: Error, LocalizedError, Sendable {
    case notConfigured(String)
    case missingCredentials(String)
    case invalidURL(String)
    case folderAccessDenied(String)
    case networkError(String)
    case httpError(Int, String)
    case gitUnavailable
    case gitCommandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let msg):
            return msg
        case .missingCredentials(let msg):
            return msg
        case .invalidURL(let raw):
            return "\(String(localized: "Invalid server URL")): \(raw)"
        case .folderAccessDenied(let path):
            return "\(String(localized: "Cannot access sync folder")): \(path)"
        case .networkError(let msg):
            return msg
        case .httpError(let code, let body):
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "HTTP \(code)"
            }
            return "HTTP \(code): \(String(trimmed.prefix(180)))"
        case .gitUnavailable:
            return String(localized: "Git executable was not found. Install Xcode Command Line Tools or Git first.")
        case .gitCommandFailed(let msg):
            return msg
        }
    }
}

public enum SyncSecretAccount {
    public static let webDAVPassword = "sync.webdav.password"
    public static let s3SecretKey = "sync.s3.secretKey"
    public static let dropboxToken = "sync.dropbox.token"
    public static let gitToken = "sync.git.token"
}

public protocol SyncTransportProvider: Sendable {
    var kind: SyncProviderKind { get }
    func testConnection() async throws -> String
    func fetchRemoteVault() async throws -> SyncRemoteSnapshot?
    func uploadVault(_ data: Data, expectedRevision: String?) async throws -> String?
    func listRemoteImages() async throws -> Set<String>
    func downloadImage(named filename: String) async throws -> Data
    func uploadImage(_ data: Data, named filename: String) async throws
}
