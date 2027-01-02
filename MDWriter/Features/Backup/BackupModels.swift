//
//  BackupModels.swift
//  MDWriter
//
//  Pure Codable/Sendable backup schema models (v4.0, backward-compatible with v3.0 `.mdwbk`).
//

import Foundation

// MARK: - Backup Models (JSON Codable)

struct BackupRoot: Codable, Sendable {
    let version: String
    let createdAt: Date
    let folders: [BackupFolder]
    let rootNotes: [BackupNote]
    /// 文件名 -> Base64 字符串
    let images: [String: String]?
    /// 墓碑：自上次同步以来被删除的分组 / 笔记 syncID
    let deletedFolderIDs: [UUID]?
    let deletedNoteIDs: [UUID]?

    init(
        version: String = "4.0",
        createdAt: Date = Date(),
        folders: [BackupFolder],
        rootNotes: [BackupNote],
        images: [String: String]? = nil,
        deletedFolderIDs: [UUID]? = nil,
        deletedNoteIDs: [UUID]? = nil
    ) {
        self.version = version
        self.createdAt = createdAt
        self.folders = folders
        self.rootNotes = rootNotes
        self.images = images
        self.deletedFolderIDs = deletedFolderIDs
        self.deletedNoteIDs = deletedNoteIDs
    }
}

struct BackupFolder: Codable, Sendable {
    let syncID: UUID?
    let name: String
    let icon: String
    let createdAt: Date?
    let subfolders: [BackupFolder]
    let notes: [BackupNote]

    init(
        syncID: UUID? = nil,
        name: String,
        icon: String,
        createdAt: Date? = nil,
        subfolders: [BackupFolder] = [],
        notes: [BackupNote] = []
    ) {
        self.syncID = syncID
        self.name = name
        self.icon = icon
        self.createdAt = createdAt
        self.subfolders = subfolders
        self.notes = notes
    }
}

struct BackupNote: Codable, Sendable {
    let syncID: UUID?
    let title: String
    let content: String
    let createdAt: Date
    let modifiedAt: Date
    let isTrashed: Bool
    let isPinned: Bool?
    let order: Int
    let tags: [String]?
    let snapshots: [BackupSnapshot]
    let memos: [BackupMemo]?

    init(
        syncID: UUID? = nil,
        title: String,
        content: String,
        createdAt: Date,
        modifiedAt: Date,
        isTrashed: Bool,
        isPinned: Bool? = nil,
        order: Int = 0,
        tags: [String]? = nil,
        snapshots: [BackupSnapshot] = [],
        memos: [BackupMemo]? = nil
    ) {
        self.syncID = syncID
        self.title = title
        self.content = content
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.isTrashed = isTrashed
        self.isPinned = isPinned
        self.order = order
        self.tags = tags
        self.snapshots = snapshots
        self.memos = memos
    }
}

struct BackupMemo: Codable, Sendable {
    let content: String
    let createdAt: Date

    init(content: String, createdAt: Date) {
        self.content = content
        self.createdAt = createdAt
    }
}

struct BackupSnapshot: Codable, Sendable {
    let content: String
    let createdAt: Date

    init(content: String, createdAt: Date) {
        self.content = content
        self.createdAt = createdAt
    }
}

// MARK: - Backup Result & Preview Models

enum BackupRestoreMode: String, CaseIterable, Identifiable, Sendable {
    case merge
    case replace

    var id: String { rawValue }
}

struct BackupPreviewSummary: Sendable {
    let version: String
    let createdAt: Date
    let folderCount: Int
    let noteCount: Int
    let imageCount: Int
    let isEncrypted: Bool
}

struct BackupRestoreResult: Sendable {
    let foldersAdded: Int
    let notesAdded: Int
    let notesUpdated: Int
    let conflictsSavedAsSnapshots: Int
    let imagesRestored: Int
}
