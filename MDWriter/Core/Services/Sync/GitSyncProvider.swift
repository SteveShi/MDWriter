//
//  GitSyncProvider.swift
//  MDWriter
//
//  Readable Markdown folder-tree Git sync (local repository + optional remote).
//
//  Security notes:
//  - A personal access token is NEVER written to `.git/config` or any other file.
//    It is only injected into the `git` child process environment through
//    `GIT_CONFIG_COUNT=1` / `GIT_CONFIG_KEY_0=http.extraheader` /
//    `GIT_CONFIG_VALUE_0=AUTHORIZATION: basic <base64("x-access-token:<token>")>`,
//    together with `GIT_TERMINAL_PROMPT=0`.
//  - No hardcoded user home paths are used (`NSHomeDirectory()` / FileManager only).
//

import CryptoKit
import Foundation

// MARK: - Configuration

public struct GitSyncConfiguration: Sendable {
    public let localRepoPath: String
    public let remoteURL: String
    public let branch: String
    public let personalAccessToken: String?

    public init(localRepoPath: String, remoteURL: String, branch: String, personalAccessToken: String?) {
        self.localRepoPath = localRepoPath
        self.remoteURL = remoteURL
        self.branch = branch
        self.personalAccessToken = personalAccessToken
    }
}

// MARK: - Provider

public struct GitSyncProvider: Sendable {
    private let config: GitSyncConfiguration

    public init(config: GitSyncConfiguration) {
        self.config = config
    }

    // MARK: - Locations

    /// `~/Library/Application Support/MDWriter/GitSyncRepo`
    public static var defaultLocalRepoURL: URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
        return base
            .appendingPathComponent("MDWriter", isDirectory: true)
            .appendingPathComponent("GitSyncRepo", isDirectory: true)
    }

    /// Checks the common Git locations and returns the first executable path.
    public static func findGitExecutable() -> String? {
        let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        let fm = FileManager.default
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private var repoURL: URL {
        let raw = config.localRepoPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return GitSyncProvider.defaultLocalRepoURL }
        return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
    }

    private var branchName: String {
        let trimmed = config.branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" "), !trimmed.contains(".."), !trimmed.hasPrefix("-") else {
            return "main"
        }
        return trimmed
    }

    private var normalizedToken: String? {
        guard let raw = config.personalAccessToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return raw
    }

    private static let manifestFileName = ".mdwriter-manifest.json"

    // MARK: - Connection Test

    public func testConnection() async throws -> String {
        guard GitSyncProvider.findGitExecutable() != nil else { throw SyncError.gitUnavailable }

        let remote = try normalizedRemoteURL()
        if remote.isEmpty {
            let url = repoURL
            try ensureDirectory(url)
            try verifyWritable(url)
            return String(localized: "Local Git repository folder is ready.")
        }

        let result = try await runGit(
            ["ls-remote", "--heads", remote],
            workingDirectory: nil,
            includeAuth: true,
            allowFailure: true
        )
        guard result.isSuccess else {
            throw SyncError.gitCommandFailed(describeFailure(arguments: ["ls-remote"], result: result))
        }
        let branchCount = result.stdout
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .count
        if branchCount == 0 {
            return String(localized: "Git remote is reachable. The repository has no branches yet.")
        }
        return "\(String(localized: "Git remote is reachable.")) · \(branchCount) \(String(localized: "branches"))"
    }

    // MARK: - Pull

    /// Fetches the remote branch (if any) and rebuilds a `BackupRoot` from the readable
    /// Markdown tree plus `.mdwriter-manifest.json`.
    ///
    /// Declared `internal` (not `public`) on purpose: `BackupRoot` / `BackupNote` / … are
    /// module-internal types, and a `public` signature exposing them would not compile.
    func pullAndReadRemote(imagesDirectory: URL?) async throws -> (remoteRoot: BackupRoot?, imagesDownloaded: Int) {
        guard GitSyncProvider.findGitExecutable() != nil else { throw SyncError.gitUnavailable }

        let repoURL = self.repoURL
        let branch = branchName
        let remote = try normalizedRemoteURL()

        try ensureDirectory(repoURL)
        try await prepareRepository(at: repoURL, branch: branch)
        try await ensureUserIdentity(at: repoURL)
        try await ensureCurrentBranch(branch: branch, at: repoURL)

        if !remote.isEmpty {
            try await configureOrigin(remote: remote, at: repoURL)
            try await fetchAndIntegrate(remote: "origin", branch: branch, at: repoURL)
        }

        let manifest = readManifest(at: repoURL)
        let files = markdownFiles(in: repoURL)

        // Completely empty repository: no manifest and no Markdown files.
        if manifest == nil && files.isEmpty {
            return (nil, 0)
        }

        let root = try buildRootFromRepo(repoURL: repoURL, manifest: manifest, files: files)
        let imagesDownloaded = copyImagesFromRepo(repoURL: repoURL, to: imagesDirectory)
        return (root, imagesDownloaded)
    }

    // MARK: - Write & Push

    /// Writes `mergedRoot` as a readable Markdown tree, syncs referenced images,
    /// refreshes `.mdwriter-manifest.json`, commits, and pushes when a remote is configured.
    ///
    /// Declared `internal` (not `public`) on purpose: `BackupRoot` / `BackupNote` / … are
    /// module-internal types, and a `public` signature exposing them would not compile.
    func writeAndPush(
        mergedRoot: BackupRoot,
        imagesDirectory: URL?
    ) async throws -> (pushed: Bool, imagesWritten: Int, commitHash: String?) {
        guard GitSyncProvider.findGitExecutable() != nil else { throw SyncError.gitUnavailable }

        let repoURL = self.repoURL
        let branch = branchName
        let remote = try normalizedRemoteURL()

        try ensureDirectory(repoURL)
        try await prepareRepository(at: repoURL, branch: branch)
        try await ensureUserIdentity(at: repoURL)
        try await ensureCurrentBranch(branch: branch, at: repoURL)
        if !remote.isEmpty {
            try await configureOrigin(remote: remote, at: repoURL)
        }

        let previousManifest = readManifest(at: repoURL)
        var previousPaths = Set<String>()
        if let previousManifest {
            for note in previousManifest.notes {
                if let path = note.filePath { previousPaths.insert(path) }
            }
        }

        // 1) Readable Markdown tree (trashed notes keep manifest metadata only).
        let tree = try writeTree(root: mergedRoot, repoURL: repoURL)
        removeStaleMarkdownFiles(repoURL: repoURL, stalePaths: previousPaths.subtracting(tree.filePaths))

        // 2) Referenced images.
        let imagesWritten = copyReferencedImages(root: mergedRoot, imagesDirectory: imagesDirectory, repoURL: repoURL)

        // 3) Manifest (deterministic output, ISO8601 + sortedKeys).
        let manifest = GitSyncManifest(
            manifestVersion: "1.0",
            rootVersion: mergedRoot.version,
            rootCreatedAt: mergedRoot.createdAt,
            folders: tree.folders,
            notes: tree.notes,
            deletedFolderIDs: mergedRoot.deletedFolderIDs,
            deletedNoteIDs: mergedRoot.deletedNoteIDs
        )
        try writeManifest(manifest, to: repoURL)

        // 4) Stage + commit when something changed.
        _ = try await runGit(["add", "-A"], workingDirectory: repoURL, includeAuth: false)
        let status = try await runGit(["status", "--porcelain"], workingDirectory: repoURL, includeAuth: false)
        if !status.trimmedStdout.isEmpty {
            let stamp = ISO8601DateFormatter().string(from: Date())
            _ = try await runGit(
                ["commit", "--no-gpg-sign", "-m", "MDWriter sync \(stamp)"],
                workingDirectory: repoURL,
                includeAuth: false
            )
        }

        let hashResult = try await runGit(
            ["rev-parse", "--short", "HEAD"],
            workingDirectory: repoURL,
            includeAuth: false,
            allowFailure: true
        )
        let commitHash = hashResult.isSuccess && !hashResult.trimmedStdout.isEmpty
            ? hashResult.trimmedStdout
            : nil

        // 5) Push when a remote is configured and a local commit exists.
        var pushed = false
        if !remote.isEmpty, commitHash != nil {
            let push = try await runGit(
                ["push", "-u", "origin", branch],
                workingDirectory: repoURL,
                includeAuth: true,
                allowFailure: true
            )
            guard push.isSuccess else {
                throw SyncError.gitCommandFailed(describeFailure(arguments: ["push"], result: push))
            }
            let combined = (push.stdout + "\n" + push.stderr).lowercased()
            pushed = !combined.contains("everything up-to-date")
        }

        return (pushed: pushed, imagesWritten: imagesWritten, commitHash: commitHash)
    }

    // MARK: - Remote URL Handling

    private func normalizedRemoteURL() throws -> String {
        let trimmed = config.remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if trimmed.contains("\n") || trimmed.contains("\r") { throw SyncError.invalidURL(trimmed) }
        if trimmed.hasPrefix("git@") { return trimmed }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
           ["https", "http", "ssh", "git", "file"].contains(scheme) {
            if scheme != "file", url.host == nil { throw SyncError.invalidURL(trimmed) }
            return trimmed
        }
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            return (trimmed as NSString).expandingTildeInPath
        }
        throw SyncError.invalidURL(trimmed)
    }

    private static func isHTTPS(_ urlString: String) -> Bool {
        urlString.lowercased().hasPrefix("https://")
    }

    private func gitEnvironment(includeAuth: Bool) -> [String: String] {
        var env: [String: String] = [:]
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["LC_ALL"] = "en_US.UTF-8"
        if config.remoteURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("ssh")
            || config.remoteURL.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("git@") {
            env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes"
        }
        guard includeAuth, let token = normalizedToken, GitSyncProvider.isHTTPS(config.remoteURL) else {
            return env
        }
        let credentials = Data("x-access-token:\(token)".utf8).base64EncodedString()
        env["GIT_CONFIG_COUNT"] = "1"
        env["GIT_CONFIG_KEY_0"] = "http.extraheader"
        env["GIT_CONFIG_VALUE_0"] = "AUTHORIZATION: basic \(credentials)"
        return env
    }

    // MARK: - Repository Preparation

    private func ensureDirectory(_ url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw SyncError.folderAccessDenied(url.path)
        }
    }

    private func verifyWritable(_ url: URL) throws {
        let probe = url.appendingPathComponent(".mdwriter-write-test-\(UUID().uuidString)", isDirectory: false)
        do {
            try Data("ok".utf8).write(to: probe, options: .atomic)
            try? FileManager.default.removeItem(at: probe)
        } catch {
            throw SyncError.folderAccessDenied(url.path)
        }
    }

    private func prepareRepository(at repoURL: URL, branch: String) async throws {
        let gitDir = repoURL.appendingPathComponent(".git", isDirectory: true)
        if FileManager.default.fileExists(atPath: gitDir.path) { return }

        let initResult = try await runGit(
            ["init", "-b", branch],
            workingDirectory: repoURL,
            includeAuth: false,
            allowFailure: true
        )
        if initResult.isSuccess { return }

        // Older Git without `-b`: plain init + symbolic-ref.
        let legacy = try await runGit(["init"], workingDirectory: repoURL, includeAuth: false, allowFailure: true)
        guard legacy.isSuccess else {
            throw SyncError.gitCommandFailed(describeFailure(arguments: ["init"], result: legacy))
        }
        _ = try await runGit(
            ["symbolic-ref", "HEAD", "refs/heads/\(branch)"],
            workingDirectory: repoURL,
            includeAuth: false,
            allowFailure: true
        )
    }

    private func ensureUserIdentity(at repoURL: URL) async throws {
        let name = try await runGit(
            ["config", "--get", "user.name"],
            workingDirectory: repoURL,
            includeAuth: false,
            allowFailure: true
        )
        if !name.isSuccess || name.trimmedStdout.isEmpty {
            _ = try await runGit(
                ["config", "user.name", "MDWriter"],
                workingDirectory: repoURL,
                includeAuth: false,
                allowFailure: true
            )
        }
        let email = try await runGit(
            ["config", "--get", "user.email"],
            workingDirectory: repoURL,
            includeAuth: false,
            allowFailure: true
        )
        if !email.isSuccess || email.trimmedStdout.isEmpty {
            _ = try await runGit(
                ["config", "user.email", "mdwriter@local"],
                workingDirectory: repoURL,
                includeAuth: false,
                allowFailure: true
            )
        }
    }

    private func ensureCurrentBranch(branch: String, at repoURL: URL) async throws {
        let current = try await runGit(
            ["rev-parse", "--abbrev-ref", "HEAD"],
            workingDirectory: repoURL,
            includeAuth: false,
            allowFailure: true
        )
        guard current.isSuccess else { return } // Unborn branch: nothing to switch.
        let currentName = current.trimmedStdout
        guard !currentName.isEmpty, currentName != branch else { return }
        let localExists = try await runGit(
            ["rev-parse", "--verify", "--quiet", "refs/heads/\(branch)"],
            workingDirectory: repoURL,
            includeAuth: false,
            allowFailure: true
        )
        if localExists.isSuccess {
            _ = try await runGit(
                ["checkout", branch],
                workingDirectory: repoURL,
                includeAuth: false,
                allowFailure: true
            )
        }
    }

    private func configureOrigin(remote: String, at repoURL: URL) async throws {
        let existing = try await runGit(
            ["remote", "get-url", "origin"],
            workingDirectory: repoURL,
            includeAuth: false,
            allowFailure: true
        )
        if existing.isSuccess {
            if existing.trimmedStdout != remote {
                _ = try await runGit(
                    ["remote", "set-url", "origin", remote],
                    workingDirectory: repoURL,
                    includeAuth: false
                )
            }
        } else {
            _ = try await runGit(
                ["remote", "add", "origin", remote],
                workingDirectory: repoURL,
                includeAuth: false
            )
        }
    }

    private func fetchAndIntegrate(remote: String, branch: String, at repoURL: URL) async throws {
        let fetch = try await runGit(
            ["fetch", remote, branch],
            workingDirectory: repoURL,
            includeAuth: true,
            allowFailure: true
        )
        if !fetch.isSuccess {
            // An empty remote repository has no branch yet: ignore and continue locally.
            let heads = try await runGit(
                ["ls-remote", "--heads", remote, branch],
                workingDirectory: repoURL,
                includeAuth: true,
                allowFailure: true
            )
            if heads.isSuccess && heads.trimmedStdout.isEmpty { return }
            throw SyncError.gitCommandFailed(describeFailure(arguments: ["fetch"], result: fetch))
        }

        let remoteRef = try await runGit(
            ["rev-parse", "--verify", "--quiet", "refs/remotes/\(remote)/\(branch)"],
            workingDirectory: repoURL,
            includeAuth: false,
            allowFailure: true
        )
        guard remoteRef.isSuccess else { return }

        let hasLocalHead = try await runGit(
            ["rev-parse", "--verify", "--quiet", "HEAD"],
            workingDirectory: repoURL,
            includeAuth: false,
            allowFailure: true
        )
        if !hasLocalHead.isSuccess {
            // No local commits yet: adopt the remote branch content.
            let checkout = try await runGit(
                ["checkout", "-B", branch, "refs/remotes/\(remote)/\(branch)"],
                workingDirectory: repoURL,
                includeAuth: false,
                allowFailure: true
            )
            if checkout.isSuccess { return }
            let reset = try await runGit(
                ["reset", "--hard", "refs/remotes/\(remote)/\(branch)"],
                workingDirectory: repoURL,
                includeAuth: false,
                allowFailure: true
            )
            guard reset.isSuccess else {
                throw SyncError.gitCommandFailed(describeFailure(arguments: ["reset"], result: reset))
            }
            return
        }

        let pull = try await runGit(
            ["pull", "--rebase", "--autostash", remote, branch],
            workingDirectory: repoURL,
            includeAuth: true,
            allowFailure: true
        )
        if !pull.isSuccess {
            _ = try await runGit(
                ["rebase", "--abort"],
                workingDirectory: repoURL,
                includeAuth: false,
                allowFailure: true
            )
            throw SyncError.gitCommandFailed(describeFailure(arguments: ["pull"], result: pull))
        }
    }

    // MARK: - Git Process Execution

    private struct GitProcessResult: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String

        var isSuccess: Bool { exitCode == 0 }

        var trimmedStdout: String {
            stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var detail: String {
            let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let out = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = err.isEmpty ? out : err
            guard !raw.isEmpty else { return "" }
            return String(raw.prefix(400))
        }
    }

    private final class GitPipeBox: @unchecked Sendable {
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
    }

    private final class GitStreamCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var outData = Data()
        private var errData = Data()

        func store(stdout: Data) {
            lock.lock(); outData = stdout; lock.unlock()
        }

        func store(stderr: Data) {
            lock.lock(); errData = stderr; lock.unlock()
        }

        func snapshot() -> (stdout: Data, stderr: Data) {
            lock.lock()
            defer { lock.unlock() }
            return (outData, errData)
        }
    }

    private func runGit(
        _ arguments: [String],
        workingDirectory: URL?,
        includeAuth: Bool,
        allowFailure: Bool = false
    ) async throws -> GitProcessResult {
        guard let executable = GitSyncProvider.findGitExecutable() else { throw SyncError.gitUnavailable }
        let result = try await GitSyncProvider.launchGitProcess(
            executable: executable,
            arguments: arguments,
            environment: gitEnvironment(includeAuth: includeAuth),
            workingDirectory: workingDirectory
        )
        if !allowFailure && !result.isSuccess {
            throw SyncError.gitCommandFailed(describeFailure(arguments: arguments, result: result))
        }
        return result
    }

    private static func launchGitProcess(
        executable: String,
        arguments: [String],
        environment: [String: String],
        workingDirectory: URL?
    ) async throws -> GitProcessResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<GitProcessResult, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                var env = ProcessInfo.processInfo.environment
                for (key, value) in environment { env[key] = value }
                process.environment = env
                if let workingDirectory { process.currentDirectoryURL = workingDirectory }
                process.standardInput = FileHandle.nullDevice

                let pipes = GitPipeBox()
                process.standardOutput = pipes.stdoutPipe
                process.standardError = pipes.stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(
                        throwing: SyncError.gitCommandFailed(
                            "git: \(error.localizedDescription)"
                        )
                    )
                    return
                }

                let collector = GitStreamCollector()
                let group = DispatchGroup()
                let queue = DispatchQueue(label: "mdwriter.gitsync.pipes", attributes: .concurrent)

                group.enter()
                queue.async {
                    let data = pipes.stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    collector.store(stdout: data)
                    group.leave()
                }
                group.enter()
                queue.async {
                    let data = pipes.stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    collector.store(stderr: data)
                    group.leave()
                }

                process.waitUntilExit()
                group.wait()

                let streams = collector.snapshot()
                continuation.resume(
                    returning: GitProcessResult(
                        exitCode: process.terminationStatus,
                        stdout: String(decoding: streams.stdout, as: UTF8.self),
                        stderr: String(decoding: streams.stderr, as: UTF8.self)
                    )
                )
            }
        }
    }

    private func describeFailure(arguments: [String], result: GitProcessResult) -> String {
        let command = arguments.first ?? "git"
        let detail = result.detail
        let reason = detail.isEmpty ? "\(String(localized: "Exit code")) \(result.exitCode)" : detail
        return "git \(command) \(String(localized: "failed")): \(redactSecrets(reason))"
    }

    private func redactSecrets(_ text: String) -> String {
        guard let token = normalizedToken else { return text }
        var output = text.replacingOccurrences(of: token, with: "***")
        let credentials = Data("x-access-token:\(token)".utf8).base64EncodedString()
        output = output.replacingOccurrences(of: credentials, with: "***")
        return output
    }

    // MARK: - Manifest Model

    private struct GitSyncManifest: Codable, Sendable {
        var manifestVersion: String
        var rootVersion: String
        var rootCreatedAt: Date
        var folders: [ManifestFolder]
        var notes: [ManifestNote]
        var deletedFolderIDs: [UUID]?
        var deletedNoteIDs: [UUID]?
    }

    private struct ManifestFolder: Codable, Sendable {
        var syncID: UUID?
        var name: String
        var icon: String
        var createdAt: Date?
        var indexPath: [Int]
        var dirName: String?
    }

    private struct ManifestNote: Codable, Sendable {
        var syncID: UUID?
        var title: String
        var createdAt: Date
        var modifiedAt: Date
        var isTrashed: Bool
        var isPinned: Bool?
        var order: Int
        var tags: [String]?
        var snapshots: [BackupSnapshot]
        var memos: [BackupMemo]?
        var folderIndexPath: [Int]
        var filePath: String?
        var contentHash: String?
    }

    private struct GitTreeWriteOutput {
        var folders: [ManifestFolder]
        var notes: [ManifestNote]
        var filePaths: Set<String>
    }

    private func readManifest(at repoURL: URL) -> GitSyncManifest? {
        let url = repoURL.appendingPathComponent(GitSyncProvider.manifestFileName, isDirectory: false)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GitSyncManifest.self, from: data)
    }

    private func writeManifest(_ manifest: GitSyncManifest, to repoURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(manifest)
        let url = repoURL.appendingPathComponent(GitSyncProvider.manifestFileName, isDirectory: false)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw SyncError.folderAccessDenied(url.path)
        }
    }

    // MARK: - Names & Hashing

    private static func sanitizedComponent(_ raw: String, fallback: String) -> String {
        let illegal: Set<Character> = ["/", "\\", ":", "*", "?", "\"", "<", ">", "|", "\n", "\r", "\t", "\0"]
        var name = ""
        for character in raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            name.append(illegal.contains(character) ? "-" : character)
        }
        while name.hasPrefix(".") { name.removeFirst() }
        while name.hasSuffix(".") || name.hasSuffix(" ") { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count > 80 {
            name = String(name.prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if name.isEmpty || name == "." || name == ".." { name = fallback }
        return name
    }

    private static func uniqueName(_ base: String, fileExtension: String?, used: inout Set<String>) -> String {
        func compose(_ stem: String) -> String {
            if let fileExtension, !fileExtension.isEmpty { return "\(stem).\(fileExtension)" }
            return stem
        }
        var candidate = compose(base)
        var index = 2
        while used.contains(candidate.lowercased()) {
            candidate = compose("\(base)-\(index)")
            index += 1
        }
        used.insert(candidate.lowercased())
        return candidate
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func isSafeImageName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 200 else { return false }
        guard name == name.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        guard !name.hasPrefix(".") else { return false }
        guard !name.contains("/"), !name.contains("\\"), !name.contains(".."), !name.contains("\0") else {
            return false
        }
        return true
    }

    // MARK: - Repository Scanning

    private func relativePath(of url: URL, in root: URL) -> String? {
        let rootPath = root.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard filePath.hasPrefix(prefix) else { return nil }
        return String(filePath.dropFirst(prefix.count))
    }

    private func markdownFiles(in repoURL: URL) -> [String: URL] {
        var result: [String: URL] = [:]
        guard let enumerator = FileManager.default.enumerator(
            at: repoURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return result }

        for case let url as URL in enumerator {
            guard url.pathExtension.lowercased() == "md" else { continue }
            guard let relative = relativePath(of: url, in: repoURL) else { continue }
            if relative.hasPrefix("images/") { continue }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            result[relative] = url
        }
        return result
    }

    private static func fileDates(_ url: URL) -> (created: Date, modified: Date)? {
        guard let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]) else {
            return nil
        }
        let modified = values.contentModificationDate ?? Date()
        let created = values.creationDate ?? modified
        return (created, modified)
    }

    // MARK: - Reading The Repository Into A BackupRoot

    private func buildRootFromRepo(
        repoURL: URL,
        manifest: GitSyncManifest?,
        files: [String: URL]
    ) throws -> BackupRoot {
        let untitled = String(localized: "Untitled")

        var folderRecords: [[Int]: ManifestFolder] = [:]
        var noteRecords: [[Int]: [ManifestNote]] = [:]
        var childrenByParent: [[Int]: [Int]] = [:]
        var indexDirectory: [[Int]: [String]] = [:]
        var directoryIndex: [[String]: [Int]] = [:]
        var knownPaths = Set<String>()

        if let manifest {
            for folder in manifest.folders {
                folderRecords[folder.indexPath] = folder
                let parent = Array(folder.indexPath.dropLast())
                if let last = folder.indexPath.last {
                    childrenByParent[parent, default: []].append(last)
                }
            }
            for key in Array(childrenByParent.keys) {
                childrenByParent[key]?.sort()
            }
            for note in manifest.notes {
                noteRecords[note.folderIndexPath, default: []].append(note)
                if let path = note.filePath { knownPaths.insert(path) }
            }
            let sortedFolders = folderRecords.values.sorted { lhs, rhs in
                if lhs.indexPath.count != rhs.indexPath.count {
                    return lhs.indexPath.count < rhs.indexPath.count
                }
                return lhs.indexPath.lexicographicallyPrecedes(rhs.indexPath)
            }
            for folder in sortedFolders {
                let parent = Array(folder.indexPath.dropLast())
                let parentDirectory = parent.isEmpty ? [] : (indexDirectory[parent] ?? [])
                let dirName = folder.dirName
                    ?? GitSyncProvider.sanitizedComponent(folder.name, fallback: untitled)
                let directory = parentDirectory + [dirName]
                indexDirectory[folder.indexPath] = directory
                if directoryIndex[directory] == nil {
                    directoryIndex[directory] = folder.indexPath
                }
            }
        }

        func ensureFolder(for directory: [String]) -> [Int] {
            if directory.isEmpty { return [] }
            if let existing = directoryIndex[directory] { return existing }
            let parentDirectory = Array(directory.dropLast())
            let parentIndexPath = parentDirectory.isEmpty ? [] : ensureFolder(for: parentDirectory)
            let name = directory.last ?? untitled
            let siblings = childrenByParent[parentIndexPath] ?? []
            let nextIndex = (siblings.max() ?? -1) + 1
            let indexPath = parentIndexPath + [nextIndex]
            folderRecords[indexPath] = ManifestFolder(
                syncID: nil,
                name: name,
                icon: "folder",
                createdAt: nil,
                indexPath: indexPath,
                dirName: name
            )
            childrenByParent[parentIndexPath, default: []].append(nextIndex)
            childrenByParent[parentIndexPath]?.sort()
            indexDirectory[indexPath] = directory
            directoryIndex[directory] = indexPath
            return indexPath
        }

        // Markdown files that exist on disk but are not tracked by the manifest
        // (for example notes created directly on the GitHub web UI).
        let newPaths = files.keys.filter { !knownPaths.contains($0) }.sorted()
        for path in newPaths {
            guard let url = files[path] else { continue }
            let components = path.split(separator: "/").map(String.init)
            guard let fileName = components.last else { continue }
            let directory = Array(components.dropLast())
            let folderIndexPath = ensureFolder(for: directory)
            guard let data = try? Data(contentsOf: url) else { continue }
            let dates = GitSyncProvider.fileDates(url)
            let modified = dates?.modified ?? Date()
            let created = dates?.created ?? modified
            let title = (fileName as NSString).deletingPathExtension
            let order = (noteRecords[folderIndexPath] ?? []).count
            let record = ManifestNote(
                syncID: nil,
                title: title,
                createdAt: created,
                modifiedAt: modified,
                isTrashed: false,
                isPinned: nil,
                order: order,
                tags: nil,
                snapshots: [],
                memos: nil,
                folderIndexPath: folderIndexPath,
                filePath: path,
                contentHash: GitSyncProvider.sha256Hex(data)
            )
            noteRecords[folderIndexPath, default: []].append(record)
        }

        func buildNote(_ record: ManifestNote) -> BackupNote {
            var content = ""
            var modifiedAt = record.modifiedAt
            if !record.isTrashed, let path = record.filePath, let url = files[path],
               let data = try? Data(contentsOf: url) {
                content = String(decoding: data, as: UTF8.self)
                let hash = GitSyncProvider.sha256Hex(data)
                if record.contentHash == nil || record.contentHash != hash,
                   let fileModified = GitSyncProvider.fileDates(url)?.modified {
                    modifiedAt = fileModified
                }
            }
            return BackupNote(
                syncID: record.syncID,
                title: record.title,
                content: content,
                createdAt: record.createdAt,
                modifiedAt: modifiedAt,
                isTrashed: record.isTrashed,
                isPinned: record.isPinned,
                order: record.order,
                tags: record.tags,
                snapshots: record.snapshots,
                memos: record.memos
            )
        }

        func buildFolder(at indexPath: [Int]) -> BackupFolder? {
            guard let record = folderRecords[indexPath] else { return nil }
            let subfolders = (childrenByParent[indexPath] ?? []).compactMap { child in
                buildFolder(at: indexPath + [child])
            }
            let notes = (noteRecords[indexPath] ?? [])
                .enumerated()
                .sorted { lhs, rhs in
                    if lhs.element.order != rhs.element.order { return lhs.element.order < rhs.element.order }
                    return lhs.offset < rhs.offset
                }
                .map { buildNote($0.element) }
            return BackupFolder(
                syncID: record.syncID,
                name: record.name,
                icon: record.icon,
                createdAt: record.createdAt,
                subfolders: subfolders,
                notes: notes
            )
        }

        let folders = (childrenByParent[[]] ?? []).compactMap { buildFolder(at: [$0]) }
        let rootNotes = (noteRecords[[]] ?? [])
            .enumerated()
            .sorted { lhs, rhs in
                if lhs.element.order != rhs.element.order { return lhs.element.order < rhs.element.order }
                return lhs.offset < rhs.offset
            }
            .map { buildNote($0.element) }

        return BackupRoot(
            version: manifest?.rootVersion ?? "4.0",
            createdAt: manifest?.rootCreatedAt ?? Date(),
            folders: folders,
            rootNotes: rootNotes,
            images: nil,
            deletedFolderIDs: manifest?.deletedFolderIDs,
            deletedNoteIDs: manifest?.deletedNoteIDs
        )
    }

    // MARK: - Writing The Markdown Tree

    private func writeTree(root: BackupRoot, repoURL: URL) throws -> GitTreeWriteOutput {
        let fm = FileManager.default
        let untitled = String(localized: "Untitled")

        var folders: [ManifestFolder] = []
        var notes: [ManifestNote] = []
        var filePaths = Set<String>()

        func writeNotes(
            _ list: [BackupNote],
            folderIndexPath: [Int],
            directory: URL,
            relativeDirectory: String,
            used: inout Set<String>
        ) throws {
            let sorted = list
                .enumerated()
                .sorted { lhs, rhs in
                    if lhs.element.order != rhs.element.order { return lhs.element.order < rhs.element.order }
                    return lhs.offset < rhs.offset
                }
                .map(\.element)

            var nextOrder = 0
            for note in sorted {
                let assignedOrder = nextOrder
                nextOrder += 1

                if note.isTrashed {
                    // Deleted from the readable tree, metadata kept in the manifest.
                    notes.append(
                        ManifestNote(
                            syncID: note.syncID,
                            title: note.title,
                            createdAt: note.createdAt,
                            modifiedAt: note.modifiedAt,
                            isTrashed: true,
                            isPinned: note.isPinned,
                            order: assignedOrder,
                            tags: note.tags,
                            snapshots: note.snapshots,
                            memos: note.memos,
                            folderIndexPath: folderIndexPath,
                            filePath: nil,
                            contentHash: nil
                        )
                    )
                    continue
                }

                let base = GitSyncProvider.sanitizedComponent(note.title, fallback: untitled)
                let fileName = GitSyncProvider.uniqueName(base, fileExtension: "md", used: &used)
                let fileURL = directory.appendingPathComponent(fileName, isDirectory: false)
                let relative = relativeDirectory.isEmpty ? fileName : relativeDirectory + "/" + fileName

                if !fm.fileExists(atPath: directory.path) {
                    do {
                        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                    } catch {
                        throw SyncError.folderAccessDenied(directory.path)
                    }
                }
                let data = Data(note.content.utf8)
                do {
                    try data.write(to: fileURL, options: .atomic)
                } catch {
                    throw SyncError.folderAccessDenied(fileURL.path)
                }
                filePaths.insert(relative)
                notes.append(
                    ManifestNote(
                        syncID: note.syncID,
                        title: note.title,
                        createdAt: note.createdAt,
                        modifiedAt: note.modifiedAt,
                        isTrashed: false,
                        isPinned: note.isPinned,
                        order: assignedOrder,
                        tags: note.tags,
                        snapshots: note.snapshots,
                        memos: note.memos,
                        folderIndexPath: folderIndexPath,
                        filePath: relative,
                        contentHash: GitSyncProvider.sha256Hex(data)
                    )
                )
            }
        }

        func writeDirectory(
            notes list: [BackupNote],
            subfolders: [BackupFolder],
            folderIndexPath: [Int],
            directory: URL,
            relativeDirectory: String
        ) throws {
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw SyncError.folderAccessDenied(directory.path)
            }
            var used = Set<String>()
            try writeNotes(
                list,
                folderIndexPath: folderIndexPath,
                directory: directory,
                relativeDirectory: relativeDirectory,
                used: &used
            )
            var subIndex = 0
            for subfolder in subfolders {
                let base = GitSyncProvider.sanitizedComponent(subfolder.name, fallback: untitled)
                let dirName = GitSyncProvider.uniqueName(base, fileExtension: nil, used: &used)
                let childIndexPath = folderIndexPath + [subIndex]
                subIndex += 1
                folders.append(
                    ManifestFolder(
                        syncID: subfolder.syncID,
                        name: subfolder.name,
                        icon: subfolder.icon,
                        createdAt: subfolder.createdAt,
                        indexPath: childIndexPath,
                        dirName: dirName
                    )
                )
                let childDirectory = directory.appendingPathComponent(dirName, isDirectory: true)
                let childRelative = relativeDirectory.isEmpty ? dirName : relativeDirectory + "/" + dirName
                try writeDirectory(
                    notes: subfolder.notes,
                    subfolders: subfolder.subfolders,
                    folderIndexPath: childIndexPath,
                    directory: childDirectory,
                    relativeDirectory: childRelative
                )
            }
        }

        // The repository root itself is never created here (it already exists).
        var rootUsed = Set<String>()
        try writeNotes(
            root.rootNotes,
            folderIndexPath: [],
            directory: repoURL,
            relativeDirectory: "",
            used: &rootUsed
        )
        var rootSubIndex = 0
        for folder in root.folders {
            let base = GitSyncProvider.sanitizedComponent(folder.name, fallback: untitled)
            let dirName = GitSyncProvider.uniqueName(base, fileExtension: nil, used: &rootUsed)
            let childIndexPath = [rootSubIndex]
            rootSubIndex += 1
            folders.append(
                ManifestFolder(
                    syncID: folder.syncID,
                    name: folder.name,
                    icon: folder.icon,
                    createdAt: folder.createdAt,
                    indexPath: childIndexPath,
                    dirName: dirName
                )
            )
            let childDirectory = repoURL.appendingPathComponent(dirName, isDirectory: true)
            try writeDirectory(
                notes: folder.notes,
                subfolders: folder.subfolders,
                folderIndexPath: childIndexPath,
                directory: childDirectory,
                relativeDirectory: dirName
            )
        }

        return GitTreeWriteOutput(folders: folders, notes: notes, filePaths: filePaths)
    }

    private func removeStaleMarkdownFiles(repoURL: URL, stalePaths: Set<String>) {
        let fm = FileManager.default
        let rootPath = repoURL.standardizedFileURL.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        for path in stalePaths {
            let fileURL = repoURL.appendingPathComponent(path, isDirectory: false)
            guard fileURL.standardizedFileURL.path.hasPrefix(rootPrefix) else { continue }
            if fm.fileExists(atPath: fileURL.path) {
                try? fm.removeItem(at: fileURL)
            }
            var directory = fileURL.deletingLastPathComponent()
            while directory.standardizedFileURL.path.hasPrefix(rootPrefix) {
                let name = directory.lastPathComponent
                if name.hasPrefix(".") || name == "images" { break }
                guard let contents = try? fm.contentsOfDirectory(atPath: directory.path) else { break }
                if contents.isEmpty {
                    try? fm.removeItem(at: directory)
                    directory = directory.deletingLastPathComponent()
                } else {
                    break
                }
            }
        }
    }

    // MARK: - Images

    private static func allNotes(in root: BackupRoot) -> [BackupNote] {
        var result: [BackupNote] = root.rootNotes
        func collect(_ folder: BackupFolder) {
            result.append(contentsOf: folder.notes)
            for subfolder in folder.subfolders { collect(subfolder) }
        }
        for folder in root.folders { collect(folder) }
        return result
    }

    private static func referencedImageNames(in root: BackupRoot) -> Set<String> {
        var names = Set<String>()
        if let keys = root.images?.keys { names.formUnion(keys) }
        for note in allNotes(in: root) {
            names.formUnion(imageReferences(in: note.content))
        }
        return Set(names.filter { isSafeImageName($0) })
    }

    private static func imageReferences(in content: String) -> Set<String> {
        var names = Set<String>()

        for path in markdownImagePaths(in: content) {
            if let name = imageName(from: path) { names.insert(name) }
        }

        var searchRange = content.startIndex..<content.endIndex
        while let range = content.range(of: "images/", range: searchRange) {
            var cursor = range.upperBound
            var collected = ""
            while cursor < content.endIndex {
                let character = content[cursor]
                if character.isWhitespace || character == "\"" || character == "'" || character == ")"
                    || character == ">" || character == "?" || character == "#" || character == "<" {
                    break
                }
                collected.append(character)
                cursor = content.index(after: cursor)
            }
            if let name = imageName(from: collected) { names.insert(name) }
            searchRange = cursor..<content.endIndex
        }

        return names
    }

    private static func markdownImagePaths(in content: String) -> [String] {
        var paths: [String] = []
        var searchStart = content.startIndex
        while let openRange = content.range(of: "![", range: searchStart..<content.endIndex) {
            guard let closeBracket = content.range(of: "](", range: openRange.upperBound..<content.endIndex) else {
                break
            }
            guard let closeParen = content.range(of: ")", range: closeBracket.upperBound..<content.endIndex) else {
                break
            }
            var raw = String(content[closeBracket.upperBound..<closeParen.lowerBound])
            raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let cut = raw.firstIndex(where: { $0 == " " || $0 == "\"" || $0 == "\t" }) {
                raw = String(raw[raw.startIndex..<cut])
            }
            if !raw.isEmpty { paths.append(raw) }
            searchStart = closeParen.upperBound
        }
        return paths
    }

    private static func imageName(from rawPath: String) -> String? {
        var text = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("<"), text.hasSuffix(">"), text.count > 2 {
            text = String(text.dropFirst().dropLast())
        }
        if let cut = text.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            text = String(text[text.startIndex..<cut])
        }
        let decoded = text.removingPercentEncoding ?? text
        let name = (decoded as NSString).lastPathComponent
        guard isSafeImageName(name) else { return nil }
        return name
    }

    /// Copies images that exist in `<repo>/images/` but are still missing locally.
    private func copyImagesFromRepo(repoURL: URL, to imagesDirectory: URL?) -> Int {
        guard let imagesDirectory else { return 0 }
        let fm = FileManager.default
        let repoImages = repoURL.appendingPathComponent("images", isDirectory: true)
        guard let entries = try? fm.contentsOfDirectory(
            at: repoImages,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var copied = 0
        var directoryReady = false
        for entry in entries {
            let name = entry.lastPathComponent
            guard GitSyncProvider.isSafeImageName(name) else { continue }
            let values = try? entry.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let destination = imagesDirectory.appendingPathComponent(name, isDirectory: false)
            if fm.fileExists(atPath: destination.path) { continue }
            if !directoryReady {
                do {
                    try fm.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
                    directoryReady = true
                } catch {
                    continue
                }
            }
            do {
                let data = try Data(contentsOf: entry)
                try data.write(to: destination, options: .atomic)
                copied += 1
            } catch {
                continue
            }
        }
        return copied
    }

    /// Copies images referenced by `root` from `imagesDirectory` into `<repo>/images/`.
    private func copyReferencedImages(root: BackupRoot, imagesDirectory: URL?, repoURL: URL) -> Int {
        guard let imagesDirectory else { return 0 }
        let names = GitSyncProvider.referencedImageNames(in: root)
        guard !names.isEmpty else { return 0 }

        let fm = FileManager.default
        let repoImages = repoURL.appendingPathComponent("images", isDirectory: true)
        var written = 0
        var directoryReady = false

        for name in names.sorted() {
            guard GitSyncProvider.isSafeImageName(name) else { continue }
            let source = imagesDirectory.appendingPathComponent(name, isDirectory: false)
            guard fm.fileExists(atPath: source.path) else { continue }
            guard let sourceData = try? Data(contentsOf: source) else { continue }

            let destination = repoImages.appendingPathComponent(name, isDirectory: false)
            if let existing = try? Data(contentsOf: destination), existing == sourceData {
                continue // Identical bytes already synced.
            }
            if !directoryReady {
                do {
                    try fm.createDirectory(at: repoImages, withIntermediateDirectories: true)
                    directoryReady = true
                } catch {
                    continue
                }
            }
            do {
                try sourceData.write(to: destination, options: .atomic)
                written += 1
            } catch {
                continue
            }
        }
        return written
    }
}
