//
//  BackupManager.swift
//  MDWriter
//
//  Created for v1.7.0 & v3.0 Encrypted Backup
//  v4.0: 同步就绪备份（syncID / isPinned / order / tags / memos / images / 墓碑 ID）
//        100% 向下兼容 v3 `.mdwbk`（所有新增字段均为 Optional）
//

import Foundation
import SwiftData

// MARK: - Merge Scratch State

/// 单次合并过程中累积的索引与计数（仅在 MainActor 上同步使用）。
@MainActor
private final class BackupMergeState {
    var foldersAdded = 0
    var notesAdded = 0
    var notesUpdated = 0
    var conflicts = 0

    var foldersBySyncID: [UUID: Folder] = [:]
    var foldersByPath: [String: Folder] = [:]
    var notesBySyncID: [UUID: Note] = [:]
    var notesByPathTitle: [String: [Note]] = [:]

    /// 尚未落库（同一轮合并中新增）的快照 / 便签，避免同一批数据重复插入。
    var pendingSnapshots: [String: [(content: String, createdAt: Date)]] = [:]
    var pendingMemos: [String: [(content: String, createdAt: Date)]] = [:]
}

// MARK: - Backup Manager

@MainActor
class BackupManager {
    static let shared = BackupManager()

    private static let backupVersion = "4.0"
    private static let maxSafetyBackupCount = 10
    /// ISO8601 序列化会丢失亚秒精度，比较时间戳时统一使用该容差。
    private static let timestampTolerance: TimeInterval = 1.0
    private static let createdAtMatchTolerance: TimeInterval = 2.0

    private init() {}

    // MARK: - Safety Backups

    /// 安全备份目录：`~/Library/Application Support/MDWriter/SafetyBackups`（自动创建）。
    nonisolated static var safetyBackupsDirectoryURL: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
        let directory = base
            .appendingPathComponent("MDWriter", isDirectory: true)
            .appendingPathComponent("SafetyBackups", isDirectory: true)

        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory
    }

    /// 在破坏性操作（恢复 / 替换 / 合并导入）前落盘一份明文安全备份，仅保留最近 10 份。
    @discardableResult
    func saveSafetyBackup(context: ModelContext) -> URL? {
        do {
            // 不内嵌图片，保证秒级落盘、不阻塞 UI
            let root = try createBackupRoot(context: context, includeImages: false)
            let data = try encodeBackupRoot(root)

            let filename = "SafetyBackup-\(Self.safetyBackupTimestamp()).mdwbk"
            let url = Self.safetyBackupsDirectoryURL.appendingPathComponent(filename)
            try data.write(to: url, options: .atomic)

            pruneSafetyBackups()
            return url
        } catch {
            print("[BackupManager] Failed to create safety backup: \(error)")
            return nil
        }
    }

    private func pruneSafetyBackups() {
        let fm = FileManager.default
        let directory = Self.safetyBackupsDirectoryURL
        guard let contents = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }

        // 文件名带 "yyyyMMdd-HHmmss-SSS" 时间戳，按名称倒序即为时间倒序
        let backups = contents
            .filter { $0.pathExtension.lowercased() == "mdwbk" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }

        guard backups.count > Self.maxSafetyBackupCount else { return }
        for url in backups.dropFirst(Self.maxSafetyBackupCount) {
            try? fm.removeItem(at: url)
        }
    }

    private static func safetyBackupTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: Date())
    }

    // MARK: - Statistics & Inspection

    func countStats(in root: BackupRoot) -> (folders: Int, notes: Int, images: Int) {
        var folderCount = 0
        var noteCount = 0

        func walk(_ folder: BackupFolder) {
            folderCount += 1
            noteCount += folder.notes.count
            for sub in folder.subfolders {
                walk(sub)
            }
        }

        for folder in root.folders {
            walk(folder)
        }
        noteCount += root.rootNotes.count
        return (folderCount, noteCount, root.images?.count ?? 0)
    }

    /// 检查备份内容并返回预览摘要；加密且未提供密码时返回占位摘要。
    func inspectBackup(data: Data, password: String? = nil) throws -> BackupPreviewSummary {
        let encrypted = CryptoManager.shared.isEncrypted(data: data)

        if encrypted {
            guard let pwd = password, !pwd.isEmpty else {
                return BackupPreviewSummary(
                    version: "Encrypted",
                    createdAt: Date(),
                    folderCount: 0,
                    noteCount: 0,
                    imageCount: 0,
                    isEncrypted: true
                )
            }
        }

        let root = try decodeBackup(from: data, password: password)
        let stats = countStats(in: root)

        return BackupPreviewSummary(
            version: root.version,
            createdAt: root.createdAt,
            folderCount: stats.folders,
            noteCount: stats.notes,
            imageCount: stats.images,
            isEncrypted: encrypted
        )
    }

    // MARK: - Export (v4 plaintext root)

    /// 构建 v4 备份模型。
    /// 说明：外部磁盘挂载笔记（`externalFilePath != nil`）不会进入内部库备份，避免把外部目录塞进备份文件。
    func createBackupRoot(
        context: ModelContext,
        includeImages: Bool = true,
        deletedFolderIDs: [UUID] = [],
        deletedNoteIDs: [UUID] = []
    ) throws -> BackupRoot {
        let folderDescriptor = FetchDescriptor<Folder>(predicate: #Predicate { $0.parent == nil })
        let rootFolders = try context.fetch(folderDescriptor)
            .sorted { ($0.createdAt, $0.name) < ($1.createdAt, $1.name) }

        let noteDescriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.folder == nil })
        let rootNoteModels = try context.fetch(noteDescriptor)
            .filter { $0.externalFilePath == nil }
            .sorted { ($0.order, $0.createdAt) < ($1.order, $1.createdAt) }

        let backupFolders = rootFolders.map { mapFolder($0) }
        let backupRootNotes = rootNoteModels.map { mapNote($0) }

        var images: [String: String]?
        if includeImages {
            var collected: [String: String] = [:]
            let contents = Self.allNoteContents(in: backupFolders, rootNotes: backupRootNotes)
            for content in contents {
                for filename in ImageManager.shared.referencedImageFilenames(in: content) {
                    guard collected[filename] == nil else { continue }
                    if let data = ImageManager.shared.readImageData(named: filename) {
                        collected[filename] = data.base64EncodedString()
                    }
                }
            }
            images = collected.isEmpty ? nil : collected
        }

        return BackupRoot(
            version: Self.backupVersion,
            createdAt: Date(),
            folders: backupFolders,
            rootNotes: backupRootNotes,
            images: images,
            deletedFolderIDs: deletedFolderIDs.isEmpty ? nil : deletedFolderIDs,
            deletedNoteIDs: deletedNoteIDs.isEmpty ? nil : deletedNoteIDs
        )
    }

    /// 备份中涉及的全部图片文件名（正文引用 + 内嵌字典键），供同步引擎做图片增量同步。
    func referencedImages(in root: BackupRoot) -> Set<String> {
        var result = Set<String>()
        if let images = root.images {
            result.formUnion(images.keys)
        }
        for content in Self.allNoteContents(in: root.folders, rootNotes: root.rootNotes) {
            result.formUnion(ImageManager.shared.referencedImageFilenames(in: content))
        }
        return result
    }

    /// 明文 JSON 编码（ISO8601 日期 + 可读排序输出）。
    func encodeBackupRoot(_ root: BackupRoot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(root)
    }

    func createBackupData(context: ModelContext, includeImages: Bool = true) throws -> Data {
        let root = try createBackupRoot(context: context, includeImages: includeImages)
        return try encodeBackupRoot(root)
    }

    /// 旧签名兼容重载：忽略 `password`，直接输出明文 v4 备份（供旧调用点平滑过渡）。
    func createBackupData(context: ModelContext, password: String?) throws -> Data {
        let root = try createBackupRoot(context: context)
        return try encodeBackupRoot(root)
    }

    private func mapFolder(_ folder: Folder) -> BackupFolder {
        let subfolders = folder.subfolders
            .sorted { ($0.createdAt, $0.name) < ($1.createdAt, $1.name) }
            .map { mapFolder($0) }
        let notes = folder.notes
            .filter { $0.externalFilePath == nil }
            .sorted { ($0.order, $0.createdAt) < ($1.order, $1.createdAt) }
            .map { mapNote($0) }

        return BackupFolder(
            syncID: folder.syncID,
            name: folder.name,
            icon: folder.icon,
            createdAt: folder.createdAt,
            subfolders: subfolders,
            notes: notes
        )
    }

    private func mapNote(_ note: Note) -> BackupNote {
        let snapshots = note.snapshots
            .sorted { $0.createdAt < $1.createdAt }
            .map { BackupSnapshot(content: $0.content, createdAt: $0.createdAt) }
        let memos = note.memos
            .sorted { $0.createdAt < $1.createdAt }
            .map { BackupMemo(content: $0.content, createdAt: $0.createdAt) }

        return BackupNote(
            syncID: note.syncID,
            title: note.title,
            content: note.content,
            createdAt: note.createdAt,
            modifiedAt: note.modifiedAt,
            isTrashed: note.isTrashed,
            isPinned: note.isPinned,
            order: note.order,
            tags: note.tags.isEmpty ? nil : note.tags,
            snapshots: snapshots,
            memos: memos.isEmpty ? nil : memos
        )
    }

    private static func allNoteContents(in folders: [BackupFolder], rootNotes: [BackupNote]) -> [String] {
        var contents: [String] = []
        contents.reserveCapacity(rootNotes.count)

        func walk(_ folder: BackupFolder) {
            for note in folder.notes {
                contents.append(note.content)
            }
            for sub in folder.subfolders {
                walk(sub)
            }
        }

        for folder in folders {
            walk(folder)
        }
        for note in rootNotes {
            contents.append(note.content)
        }
        return contents
    }

    // MARK: - Decoding

    func decodeBackup(from data: Data, password: String? = nil) throws -> BackupRoot {
        var payload = data

        if CryptoManager.shared.isEncrypted(data: data) {
            guard let pwd = password, !pwd.isEmpty else {
                throw CryptoError.missingPassword
            }
            payload = try CryptoManager.shared.decrypt(data: data, password: pwd)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BackupRoot.self, from: payload)
    }

    // MARK: - Restore (entry points)

    func restoreBackup(
        from data: Data,
        password: String? = nil,
        context: ModelContext,
        mode: BackupRestoreMode
    ) throws -> BackupRestoreResult {
        let root = try decodeBackup(from: data, password: password)

        switch mode {
        case .replace:
            return try replaceLibrary(with: root, context: context)
        case .merge:
            return try mergeBackupRoot(root, into: context)
        }
    }

    /// 旧签名兼容重载。
    func restoreBackup(
        from data: Data,
        password: String? = nil,
        context: ModelContext,
        replaceLibrary: Bool
    ) throws {
        _ = try restoreBackup(
            from: data,
            password: password,
            context: context,
            mode: replaceLibrary ? .replace : .merge
        )
    }

    // MARK: - Replace Restore

    private func replaceLibrary(with root: BackupRoot, context: ModelContext) throws -> BackupRestoreResult {
        try context.delete(model: ChatMessage.self)
        try context.delete(model: Memo.self)
        try context.delete(model: Snapshot.self)
        try context.delete(model: Note.self)
        try context.delete(model: Folder.self)

        var foldersAdded = 0
        var notesAdded = 0

        for backupFolder in root.folders {
            let folder = restoreFolder(
                backupFolder,
                context: context,
                foldersAdded: &foldersAdded,
                notesAdded: &notesAdded
            )
            context.insert(folder)
        }

        for backupNote in root.rootNotes {
            let note = restoreNote(backupNote, context: context)
            context.insert(note)
            notesAdded += 1
        }

        let imagesRestored = restoreImages(root.images)
        try context.save()

        return BackupRestoreResult(
            foldersAdded: foldersAdded,
            notesAdded: notesAdded,
            notesUpdated: 0,
            conflictsSavedAsSnapshots: 0,
            imagesRestored: imagesRestored
        )
    }

    private func restoreFolder(
        _ backup: BackupFolder,
        context: ModelContext,
        foldersAdded: inout Int,
        notesAdded: inout Int
    ) -> Folder {
        let folder = Folder(name: backup.name, icon: backup.icon, syncID: backup.syncID ?? UUID())
        if let createdAt = backup.createdAt {
            folder.createdAt = createdAt
        }
        foldersAdded += 1

        for sub in backup.subfolders {
            let subFolder = restoreFolder(
                sub,
                context: context,
                foldersAdded: &foldersAdded,
                notesAdded: &notesAdded
            )
            subFolder.parent = folder
            context.insert(subFolder)
        }

        for noteBackup in backup.notes {
            let note = restoreNote(noteBackup, context: context)
            note.folder = folder
            context.insert(note)
            notesAdded += 1
        }

        return folder
    }

    private func restoreNote(_ backup: BackupNote, context: ModelContext) -> Note {
        let note = Note(
            title: backup.title,
            content: backup.content,
            order: backup.order,
            isPinned: backup.isPinned ?? false,
            syncID: backup.syncID ?? UUID()
        )
        note.createdAt = backup.createdAt
        note.modifiedAt = backup.modifiedAt
        note.isTrashed = backup.isTrashed
        if let tags = backup.tags {
            note.tags = tags
        }

        context.insert(note)

        for snapBackup in backup.snapshots {
            let snapshot = Snapshot(content: snapBackup.content, note: note)
            snapshot.createdAt = snapBackup.createdAt
            context.insert(snapshot)
        }

        for memoBackup in backup.memos ?? [] {
            let memo = Memo(content: memoBackup.content, note: note)
            memo.createdAt = memoBackup.createdAt
            context.insert(memo)
        }

        return note
    }

    // MARK: - Merge (Sync Engine)

    func mergeBackupRoot(
        _ remote: BackupRoot,
        into context: ModelContext,
        applyTombstones: Bool = false,
        lastSyncDate: Date? = nil
    ) throws -> BackupRestoreResult {
        let state = BackupMergeState()

        // 1. 索引本地数据（仅内部笔记参与合并，外部挂载笔记保持原样）
        let localFolders = try context.fetch(FetchDescriptor<Folder>())
        for folder in localFolders {
            state.foldersBySyncID[folder.syncID] = folder
            state.foldersByPath[Self.folderPath(of: folder)] = folder
        }

        let localNotes = try context.fetch(FetchDescriptor<Note>())
            .filter { $0.externalFilePath == nil }
        for note in localNotes {
            state.notesBySyncID[note.syncID] = note
            let key = Self.noteMatchKey(folderPath: Self.folderPath(of: note.folder), title: note.title)
            state.notesByPathTitle[key, default: []].append(note)
        }

        // 2. 递归合并分组与笔记
        for remoteFolder in remote.folders {
            mergeFolder(remoteFolder, parent: nil, parentPath: "", context: context, state: state)
        }
        for remoteNote in remote.rootNotes {
            mergeNote(remoteNote, into: nil, folderPath: "", context: context, state: state)
        }

        // 3. 恢复图片二进制
        let imagesRestored = restoreImages(remote.images)

        // 4. 应用墓碑
        if applyTombstones {
            applyRemoteTombstones(
                remote,
                context: context,
                state: state,
                lastSyncDate: lastSyncDate
            )
        }

        try context.save()

        return BackupRestoreResult(
            foldersAdded: state.foldersAdded,
            notesAdded: state.notesAdded,
            notesUpdated: state.notesUpdated,
            conflictsSavedAsSnapshots: state.conflicts,
            imagesRestored: imagesRestored
        )
    }

    @discardableResult
    private func mergeFolder(
        _ remoteFolder: BackupFolder,
        parent: Folder?,
        parentPath: String,
        context: ModelContext,
        state: BackupMergeState
    ) -> Folder {
        let path = parentPath.isEmpty ? remoteFolder.name : parentPath + "/" + remoteFolder.name

        var matched: Folder?
        if let syncID = remoteFolder.syncID, let hit = state.foldersBySyncID[syncID] {
            matched = hit
        } else if let hit = state.foldersByPath[path] {
            matched = hit
        }

        let folder: Folder
        if let existing = matched {
            folder = existing
            if let syncID = remoteFolder.syncID, existing.syncID != syncID {
                // 采纳远端稳定 ID，后续同步可直接按 syncID 命中
                existing.syncID = syncID
            }
            existing.name = remoteFolder.name
            existing.icon = remoteFolder.icon
            if let createdAt = remoteFolder.createdAt, existing.createdAt > createdAt {
                existing.createdAt = createdAt
            }
            if existing.parent !== parent {
                existing.parent = parent
            }
            state.foldersBySyncID[existing.syncID] = existing
        } else {
            let created = Folder(
                name: remoteFolder.name,
                icon: remoteFolder.icon,
                syncID: remoteFolder.syncID ?? UUID()
            )
            if let createdAt = remoteFolder.createdAt {
                created.createdAt = createdAt
            }
            created.parent = parent
            context.insert(created)
            state.foldersAdded += 1
            state.foldersBySyncID[created.syncID] = created
            folder = created
        }

        state.foldersByPath[path] = folder

        for remoteNote in remoteFolder.notes {
            mergeNote(remoteNote, into: folder, folderPath: path, context: context, state: state)
        }
        for sub in remoteFolder.subfolders {
            mergeFolder(sub, parent: folder, parentPath: path, context: context, state: state)
        }

        return folder
    }

    private func mergeNote(
        _ remoteNote: BackupNote,
        into folder: Folder?,
        folderPath: String,
        context: ModelContext,
        state: BackupMergeState
    ) {
        let matchKey = Self.noteMatchKey(folderPath: folderPath, title: remoteNote.title)

        // 1. 按 syncID 优先匹配
        var matched: Note?
        if let syncID = remoteNote.syncID, let hit = state.notesBySyncID[syncID] {
            matched = hit
        } else if let candidates = state.notesByPathTitle[matchKey] {
            // 2. v3 无 syncID：按 (folderPath, title, createdAt ±2s) 匹配
            matched = candidates.first {
                abs($0.createdAt.timeIntervalSince(remoteNote.createdAt)) <= Self.createdAtMatchTolerance
            }
        }

        guard let local = matched else {
            // 新笔记：直接重建
            let created = restoreNote(remoteNote, context: context)
            created.folder = folder
            context.insert(created)
            state.notesAdded += 1
            state.notesBySyncID[created.syncID] = created
            state.notesByPathTitle[matchKey, default: []].append(created)
            return
        }

        let noteKey = String(describing: local.persistentModelID)

        if let syncID = remoteNote.syncID, local.syncID != syncID {
            state.notesBySyncID.removeValue(forKey: local.syncID)
            local.syncID = syncID
            state.notesBySyncID[syncID] = local
        } else {
            state.notesBySyncID[local.syncID] = local
        }
        if local.folder !== folder {
            local.folder = folder
        }

        if local.content != remoteNote.content {
            if remoteNote.modifiedAt > local.modifiedAt {
                // 远端更新：把本地旧正文保存为快照，再用远端覆写
                if !hasSnapshot(note: local, noteKey: noteKey, content: local.content, state: state) {
                    let snapshot = Snapshot(content: local.content, note: local)
                    snapshot.createdAt = local.modifiedAt
                    context.insert(snapshot)
                    state.pendingSnapshots[noteKey, default: []].append((local.content, local.modifiedAt))
                    state.conflicts += 1
                }

                local.title = remoteNote.title
                local.content = remoteNote.content
                local.modifiedAt = remoteNote.modifiedAt
                local.isTrashed = remoteNote.isTrashed
                if let isPinned = remoteNote.isPinned {
                    local.isPinned = isPinned
                }
                local.order = remoteNote.order
                if let tags = remoteNote.tags {
                    local.tags = tags
                }
                state.notesUpdated += 1
            } else {
                // 本地更新或并列：保留本地正文，把远端正文保存为快照
                if !hasSnapshot(note: local, noteKey: noteKey, content: remoteNote.content, state: state) {
                    let snapshot = Snapshot(content: remoteNote.content, note: local)
                    snapshot.createdAt = remoteNote.modifiedAt
                    context.insert(snapshot)
                    state.pendingSnapshots[noteKey, default: []].append((remoteNote.content, remoteNote.modifiedAt))
                    state.conflicts += 1
                }
            }
        } else if remoteNote.modifiedAt > local.modifiedAt {
            // 正文一致但远端更新：同步元数据（不计入 notesUpdated）
            local.isTrashed = remoteNote.isTrashed
            if let isPinned = remoteNote.isPinned {
                local.isPinned = isPinned
            }
            local.order = remoteNote.order
            if let tags = remoteNote.tags {
                local.tags = tags
            }
            local.modifiedAt = remoteNote.modifiedAt
        }

        mergeSnapshots(remoteNote.snapshots, into: local, noteKey: noteKey, context: context, state: state)
        mergeMemos(remoteNote.memos ?? [], into: local, noteKey: noteKey, context: context, state: state)
    }

    private func mergeSnapshots(
        _ snapshots: [BackupSnapshot],
        into note: Note,
        noteKey: String,
        context: ModelContext,
        state: BackupMergeState
    ) {
        for snapshot in snapshots {
            let exists = note.snapshots.contains {
                $0.content == snapshot.content
                    && abs($0.createdAt.timeIntervalSince(snapshot.createdAt)) <= Self.timestampTolerance
            } || (state.pendingSnapshots[noteKey] ?? []).contains {
                $0.content == snapshot.content
                    && abs($0.createdAt.timeIntervalSince(snapshot.createdAt)) <= Self.timestampTolerance
            }
            guard !exists else { continue }

            let entity = Snapshot(content: snapshot.content, note: note)
            entity.createdAt = snapshot.createdAt
            context.insert(entity)
            state.pendingSnapshots[noteKey, default: []].append((snapshot.content, snapshot.createdAt))
        }
    }

    private func mergeMemos(
        _ memos: [BackupMemo],
        into note: Note,
        noteKey: String,
        context: ModelContext,
        state: BackupMergeState
    ) {
        for memo in memos {
            let exists = note.memos.contains {
                $0.content == memo.content
                    && abs($0.createdAt.timeIntervalSince(memo.createdAt)) <= Self.timestampTolerance
            } || (state.pendingMemos[noteKey] ?? []).contains {
                $0.content == memo.content
                    && abs($0.createdAt.timeIntervalSince(memo.createdAt)) <= Self.timestampTolerance
            }
            guard !exists else { continue }

            let entity = Memo(content: memo.content, note: note)
            entity.createdAt = memo.createdAt
            context.insert(entity)
            state.pendingMemos[noteKey, default: []].append((memo.content, memo.createdAt))
        }
    }

    private func hasSnapshot(note: Note, noteKey: String, content: String, state: BackupMergeState) -> Bool {
        if note.snapshots.contains(where: { $0.content == content }) {
            return true
        }
        return (state.pendingSnapshots[noteKey] ?? []).contains(where: { $0.content == content })
    }

    // MARK: - Tombstones

    private func applyRemoteTombstones(
        _ remote: BackupRoot,
        context: ModelContext,
        state: BackupMergeState,
        lastSyncDate: Date?
    ) {
        for noteID in remote.deletedNoteIDs ?? [] {
            guard let note = state.notesBySyncID[noteID] else { continue }
            if let lastSyncDate, note.modifiedAt > lastSyncDate { continue }
            context.delete(note)
        }

        for folderID in remote.deletedFolderIDs ?? [] {
            guard let folder = state.foldersBySyncID[folderID] else { continue }
            if let lastSyncDate, folder.createdAt > lastSyncDate { continue }
            context.delete(folder)
        }
    }

    // MARK: - Images

    private func restoreImages(_ images: [String: String]?) -> Int {
        guard let images, !images.isEmpty else { return 0 }

        var restored = 0
        for (filename, base64) in images {
            guard let data = Data(base64Encoded: base64) else { continue }
            if ImageManager.shared.saveImageData(data, preferredFilename: filename) {
                restored += 1
            }
        }
        return restored
    }

    // MARK: - Path Helpers

    /// 分组的规范路径（"Root/Child/Leaf"），用于 v3 无 syncID 的匹配。
    private static func folderPath(of folder: Folder?) -> String {
        guard let folder else { return "" }

        var components: [String] = [folder.name]
        var current = folder.parent
        var depth = 0
        while let parent = current, depth < 64 {
            components.append(parent.name)
            current = parent.parent
            depth += 1
        }
        return components.reversed().joined(separator: "/")
    }

    private static func noteMatchKey(folderPath: String, title: String) -> String {
        folderPath + "\u{1F}" + title
    }
}
