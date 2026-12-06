//
//  LocalModelManager.swift
//  MDWriter
//
//  Manages on-demand one-click download, SHA-256 verification, and offline lifecycle
//  for the built-in 0.5B MLX micro-model used by MDWriterInferenceService.xpc.
//

import CryptoKit
import Foundation
import SwiftUI

enum ModelDownloadMirror: String, CaseIterable, Codable, Identifiable, Sendable {
    case huggingFace = "huggingface"
    case hfMirror = "hf-mirror"

    var id: String { rawValue }

    var hostBaseURL: String {
        switch self {
        case .huggingFace: return "https://huggingface.co"
        case .hfMirror: return "https://hf-mirror.com"
        }
    }

    var localizedName: LocalizedStringKey {
        switch self {
        case .huggingFace: return LocalizedStringKey("Hugging Face (Global)")
        case .hfMirror: return LocalizedStringKey("HF-Mirror (China)")
        }
    }
}

enum BuiltInOfflineModel: String, CaseIterable, Codable, Identifiable, Sendable {
    case qwen3Point6B = "Qwen3-0.6B-4bit"
    case qwen35Point8B = "Qwen3.5-0.8B-MLX-4bit"

    var id: String { rawValue }

    var repoID: String {
        switch self {
        case .qwen3Point6B: return "mlx-community/Qwen3-0.6B-4bit"
        case .qwen35Point8B: return "mlx-community/Qwen3.5-0.8B-MLX-4bit"
        }
    }

    var displayName: String {
        switch self {
        case .qwen3Point6B: return "Qwen3-0.6B (4-bit MLX)"
        case .qwen35Point8B: return "Qwen3.5-0.8B (4-bit MLX)"
        }
    }

    var approximateSizeLabel: String {
        switch self {
        case .qwen3Point6B: return "~340 MB"
        case .qwen35Point8B: return "~480 MB"
        }
    }

    var descriptor: BuiltInModelDescriptor {
        BuiltInModelDescriptor(
            id: rawValue,
            repoID: repoID,
            displayName: displayName,
            approximateSizeLabel: approximateSizeLabel
        )
    }
}

struct BuiltInModelDescriptor: Sendable {
    let id: String
    let repoID: String
    let displayName: String
    let approximateSizeLabel: String
}

private struct HFModelManifestResponse: Decodable {
    let siblings: [HFModelSibling]
}

private struct HFModelSibling: Decodable {
    let rfilename: String
    let size: Int64?
    let lfs: HFLFSInfo?
}

private struct HFLFSInfo: Decodable {
    let sha256: String?
    let size: Int64?
}

@MainActor
final class LocalModelManager: ObservableObject {
    static let shared = LocalModelManager()

    @Published var selectedModel: BuiltInOfflineModel {
        didSet {
            UserDefaults.standard.set(selectedModel.rawValue, forKey: "offlineSelectedModel")
            errorMessage = nil
            refreshLocalStatus()
        }
    }

    var descriptor: BuiltInModelDescriptor {
        selectedModel.descriptor
    }

    @Published var isDownloading: Bool = false
    @Published var downloadProgress: Double = 0.0
    @Published var currentFileName: String = ""
    @Published var downloadedBytes: Int64 = 0
    @Published var totalBytes: Int64 = 0
    @Published var errorMessage: String? = nil
    @Published var isModelReady: Bool = false
    @Published var diskUsageBytes: Int64 = 0

    var mirror: ModelDownloadMirror {
        get {
            let raw = UserDefaults.standard.string(forKey: "offlineModelMirror") ?? ModelDownloadMirror.huggingFace.rawValue
            return ModelDownloadMirror(rawValue: raw) ?? .huggingFace
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "offlineModelMirror")
        }
    }

    private var downloadTask: Task<Void, Never>?

    init() {
        let savedRaw = UserDefaults.standard.string(forKey: "offlineSelectedModel") ?? BuiltInOfflineModel.qwen3Point6B.rawValue
        self.selectedModel = BuiltInOfflineModel(rawValue: savedRaw) ?? .qwen3Point6B
        refreshLocalStatus()
    }

    // MARK: - Storage Locations

    var modelsRootDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return appSupport
            .appendingPathComponent("MDWriter", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    var modelDirectoryURL: URL {
        modelsRootDirectory.appendingPathComponent(descriptor.id, isDirectory: true)
    }

    var formattedDiskUsage: String {
        ByteCountFormatter.string(fromByteCount: diskUsageBytes, countStyle: .file)
    }

    // MARK: - Status Inspection

    func refreshLocalStatus() {
        let fm = FileManager.default
        let dir = modelDirectoryURL
        guard fm.fileExists(atPath: dir.path),
              let contents = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])
        else {
            isModelReady = false
            diskUsageBytes = 0
            return
        }

        let names = Set(contents.map(\.lastPathComponent))
        let hasConfig = names.contains("config.json")
        let hasTokenizer = names.contains("tokenizer.json") || names.contains("tokenizer_config.json")
        let hasWeights = contents.contains { $0.pathExtension == "safetensors" }

        var total: Int64 = 0
        for item in contents {
            if let size = try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }

        isModelReady = hasConfig && hasTokenizer && hasWeights
        diskUsageBytes = total
    }

    // MARK: - Download Lifecycle

    func startDownload() {
        guard !isDownloading else { return }

        isDownloading = true
        downloadProgress = 0.0
        downloadedBytes = 0
        totalBytes = 0
        currentFileName = ""
        errorMessage = nil

        let selectedMirror = mirror
        let repoID = descriptor.repoID
        let targetDir = modelDirectoryURL
        let rootDir = modelsRootDirectory

        downloadTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.performDownload(
                    mirror: selectedMirror,
                    repoID: repoID,
                    rootDir: rootDir,
                    targetDir: targetDir
                )
                self.isDownloading = false
                self.downloadProgress = 1.0
                self.currentFileName = ""
                self.refreshLocalStatus()
            } catch is CancellationError {
                self.isDownloading = false
                self.downloadProgress = 0.0
                self.currentFileName = ""
            } catch {
                self.isDownloading = false
                self.errorMessage = error.localizedDescription
                self.currentFileName = ""
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        isDownloading = false
        downloadProgress = 0.0
        currentFileName = ""
    }

    func deleteModel() async {
        cancelDownload()
        await BuiltInInferenceClient.shared.unloadModel()
        let fm = FileManager.default
        if fm.fileExists(atPath: modelDirectoryURL.path) {
            try? fm.removeItem(at: modelDirectoryURL)
        }
        refreshLocalStatus()
    }

    // MARK: - Download Implementation

    private func performDownload(
        mirror: ModelDownloadMirror,
        repoID: String,
        rootDir: URL,
        targetDir: URL
    ) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: rootDir, withIntermediateDirectories: true)

        guard let apiURL = URL(string: "\(mirror.hostBaseURL)/api/models/\(repoID)?blobs=true") else {
            throw URLError(.badURL)
        }

        var apiReq = URLRequest(url: apiURL)
        apiReq.timeoutInterval = 20.0
        let (manifestData, manifestResp) = try await URLSession.shared.data(for: apiReq)
        guard let httpResp = manifestResp as? HTTPURLResponse, (200...299).contains(httpResp.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let manifest = try JSONDecoder().decode(HFModelManifestResponse.self, from: manifestData)
        let requiredFiles = manifest.siblings.filter { sibling in
            Self.isRequiredModelFile(sibling.rfilename)
        }

        guard !requiredFiles.isEmpty else {
            throw NSError(
                domain: "MDWriter.LocalModelManager",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Model manifest returned no downloadable MLX files."]
            )
        }

        let expectedTotal = requiredFiles.reduce(Int64(0)) { partial, item in
            partial + (item.lfs?.size ?? item.size ?? 0)
        }
        self.totalBytes = expectedTotal

        let stagingDir = rootDir.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer {
            if fm.fileExists(atPath: stagingDir.path) {
                try? fm.removeItem(at: stagingDir)
            }
        }

        var completedBytes: Int64 = 0

        for file in requiredFiles {
            try Task.checkCancellation()
            guard let safeName = Self.safeRelativeModelFilename(file.rfilename) else {
                continue
            }

            self.currentFileName = safeName
            guard let fileURL = URL(string: "\(mirror.hostBaseURL)/\(repoID)/resolve/main/\(safeName)?download=true") else {
                throw URLError(.badURL)
            }

            let destinationURL = stagingDir.appendingPathComponent(safeName)
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            try await downloadSingleFile(
                from: fileURL,
                to: destinationURL,
                expectedSHA256: file.lfs?.sha256,
                baseCompletedBytes: completedBytes,
                totalExpectedBytes: expectedTotal
            )

            let actualSize = (try? destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                ?? (file.lfs?.size ?? file.size ?? 0)
            completedBytes += actualSize
            self.downloadedBytes = completedBytes
            if expectedTotal > 0 {
                self.downloadProgress = min(0.99, Double(completedBytes) / Double(expectedTotal))
            }
        }

        try Task.checkCancellation()
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.moveItem(at: stagingDir, to: targetDir)
    }

    private func downloadSingleFile(
        from remoteURL: URL,
        to localURL: URL,
        expectedSHA256: String?,
        baseCompletedBytes: Int64,
        totalExpectedBytes: Int64
    ) async throws {
        var request = URLRequest(url: remoteURL)
        request.timeoutInterval = 120.0

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let httpResp = response as? HTTPURLResponse, (200...299).contains(httpResp.statusCode) else {
            throw URLError(.badServerResponse)
        }

        FileManager.default.createFile(atPath: localURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: localURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)
        var fileBytesWritten: Int64 = 0
        var lastUIReportBytes: Int64 = 0

        for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 64 * 1024 {
                hasher.update(data: buffer)
                try handle.write(contentsOf: buffer)
                fileBytesWritten += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)

                if fileBytesWritten - lastUIReportBytes >= 256 * 1024 {
                    lastUIReportBytes = fileBytesWritten
                    let aggregate = baseCompletedBytes + fileBytesWritten
                    self.downloadedBytes = aggregate
                    if totalExpectedBytes > 0 {
                        self.downloadProgress = min(0.99, Double(aggregate) / Double(totalExpectedBytes))
                    }
                }
            }
        }

        if !buffer.isEmpty {
            hasher.update(data: buffer)
            try handle.write(contentsOf: buffer)
            fileBytesWritten += Int64(buffer.count)
        }

        if let expected = expectedSHA256?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty {
            let digestHex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            guard digestHex.caseInsensitiveCompare(expected) == .orderedSame else {
                throw NSError(
                    domain: "MDWriter.LocalModelManager",
                    code: 422,
                    userInfo: [NSLocalizedDescriptionKey: "SHA-256 verification failed for \(localURL.lastPathComponent)."]
                )
            }
        }
    }

    // MARK: - Pure Security & Filter Helpers (Unit-Tested)

    nonisolated static func safeRelativeModelFilename(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~"),
              !trimmed.contains(".."),
              !trimmed.contains("\\"),
              !trimmed.lowercased().contains("%2e")
        else {
            return nil
        }
        return trimmed
    }

    nonisolated static func isRequiredModelFile(_ filename: String) -> Bool {
        guard let safe = safeRelativeModelFilename(filename) else { return false }
        let lower = safe.lowercased()
        if lower.hasPrefix(".") || lower == "readme.md" || lower == "license" {
            return false
        }
        return lower.hasSuffix(".safetensors")
            || lower.hasSuffix(".json")
            || lower.hasSuffix(".txt")
            || lower.hasSuffix(".tiktoken")
            || lower.hasSuffix(".model")
    }

    nonisolated static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
