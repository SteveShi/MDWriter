//
//  MDWriterInvariantTests.swift
//  Executable Swift 6 unit test harness for core pure-Swift MDWriter types.
//

import Foundation
import SwiftUI

@MainActor
private var failures: [String] = []

@MainActor
private func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if !condition() {
        failures.append("\(file):\(line) — \(message)")
    }
}

@MainActor
private func runAppThemeTests() {
    expect(AppTheme.allCases.count == 3, "AppTheme should expose system, light, dark")
    expect(AppTheme.system.colorScheme == nil, "AppTheme.system must return nil ColorScheme")
    expect(AppTheme.light.colorScheme == .light, "AppTheme.light must return .light")
    expect(AppTheme.dark.colorScheme == .dark, "AppTheme.dark must return .dark")
    expect(AppTheme.system.nsAppearance == nil, "AppTheme.system must return nil NSAppearance")
    expect(AppTheme.light.nsAppearance?.name == .aqua, "AppTheme.light must map to .aqua")
    expect(AppTheme.dark.nsAppearance?.name == .darkAqua, "AppTheme.dark must map to .darkAqua")
    expect(!AppTheme.light.isDark(in: .dark), "AppTheme.light must stay light regardless of environment")
    expect(AppTheme.dark.isDark(in: .light), "AppTheme.dark must stay dark regardless of environment")
    expect(AppTheme.system.isDark(in: .dark), "AppTheme.system must follow dark environment")
    expect(!AppTheme.system.isDark(in: .light), "AppTheme.system must follow light environment")
}

@MainActor
private func runExportStyleTests() {
    let expectedRawValues = Set(["Swiss", "Academic", "Manuscript", "Editorial", "Business", "Editor Theme"])
    let actualRawValues = Set(ExportStyle.allCases.map(\.rawValue))
    expect(expectedRawValues.isSubset(of: actualRawValues), "Missing core ExportStyle cases: \(expectedRawValues.subtracting(actualRawValues))")

    expect(abs(ExportPaperSize.a4.sizeInPoints.width - 595.28) < 0.01, "A4 width must be 595.28 pt")
    expect(abs(ExportPaperSize.a4.sizeInPoints.height - 841.89) < 0.01, "A4 height must be 841.89 pt")
    expect(ExportPaperSize.a4.cssPageSize == "A4", "A4 CSS @page size must be A4")

    expect(abs(ExportPaperSize.usLetter.sizeInPoints.width - 612.0) < 0.01, "US Letter width must be 612 pt")
    expect(abs(ExportPaperSize.usLetter.sizeInPoints.height - 792.0) < 0.01, "US Letter height must be 792 pt")
    expect(ExportPaperSize.usLetter.cssPageSize == "letter", "US Letter CSS @page size must be letter")
}

@MainActor
private func runLLMProviderTests() {
    expect(LLMProvider.allCases.count >= 7, "LLMProvider should keep all built-in local HTTP providers")
    for provider in LLMProvider.allCases {
        expect(provider.defaultBaseURL.hasPrefix("http://"), "\(provider.rawValue) must use out-of-process HTTP endpoint")
        expect(provider.defaultPort > 0 && provider.defaultPort < 65536, "\(provider.rawValue) port out of range")
        expect(provider.modelsPath == "/v1/models", "\(provider.rawValue) modelsPath should be /v1/models")
        expect(provider.responsesPath == "/v1/responses", "\(provider.rawValue) responsesPath should be /v1/responses")
    }
    expect(LLMProvider.ollama.healthCheckPath == "/", "Ollama healthCheckPath must be /")
    expect(LLMProvider.llamaCpp.healthCheckPath == "/health", "llama.cpp healthCheckPath must be /health")
    expect(LLMAPIProtocol.allCases.count == 3, "LLMAPIProtocol must expose auto, responses, chatCompletions")
}

@MainActor
private func runImageManagerSecurityTests() {
    let manager = ImageManager.shared
    let hostilePaths = [
        "../etc/passwd",
        "../../Library/Preferences/com.apple.finder.plist",
        "%2e%2e/secret.png",
        "file:///etc/hosts",
        "/etc/hosts",
    ]
    for path in hostilePaths {
        expect(manager.fileURL(for: path) == nil, "ImageManager must reject unsafe path: \(path)")
    }
}

@MainActor
private func runSSEParserDualProtocolTests() {
    let parser = SSEParser()
    let delta = ChatStreamDelta(content: "hello", reasoningContent: "think", toolCalls: nil, finishReason: "stop")
    expect(delta.content == "hello", "ChatStreamDelta.content mismatch")
    expect(delta.reasoningContent == "think", "ChatStreamDelta.reasoningContent mismatch")
    expect(delta.finishReason == "stop", "ChatStreamDelta.finishReason mismatch")

    // 1. Chat Completions delta parsing
    var chatState = ResponsesStreamState()
    let chatJSON = Data(#"{"choices":[{"delta":{"content":"Hi","reasoning_content":"Plan"},"finish_reason":null}]}"#.utf8)
    let parsedChat = try? parser.parseEvent(eventType: nil, payload: chatJSON, apiProtocol: .chatCompletions, state: &chatState)
    expect(parsedChat?.content == "Hi", "Chat Completions content delta mismatch")
    expect(parsedChat?.reasoningContent == "Plan", "Chat Completions reasoning_content delta mismatch")

    // 2. Responses API text, reasoning, tool_calls, and completion sequence
    var respState = ResponsesStreamState()
    let textJSON = Data(#"{"type":"response.output_text.delta","delta":"World"}"#.utf8)
    let textDelta = try? parser.parseEvent(eventType: "response.output_text.delta", payload: textJSON, apiProtocol: .responses, state: &respState)
    expect(textDelta?.content == "World", "Responses output_text.delta mismatch")

    let reasoningJSON = Data(#"{"type":"response.reasoning_summary_text.delta","delta":"Step 1"}"#.utf8)
    let reasoningDelta = try? parser.parseEvent(eventType: "response.reasoning_summary_text.delta", payload: reasoningJSON, apiProtocol: .responses, state: &respState)
    expect(reasoningDelta?.reasoningContent == "Step 1", "Responses reasoning_summary_text.delta mismatch")

    let itemAddedJSON = Data(#"{"type":"response.output_item.added","output_index":0,"item":{"id":"fc_1","type":"function_call","call_id":"call_abc","name":"search_notes","arguments":""}}"#.utf8)
    let addedDelta = try? parser.parseEvent(eventType: "response.output_item.added", payload: itemAddedJSON, apiProtocol: .responses, state: &respState)
    expect(addedDelta?.toolCalls?.first?.id == "call_abc", "Responses function_call call_id mismatch")
    expect(addedDelta?.toolCalls?.first?.function?.name == "search_notes", "Responses function_call name mismatch")

    let argsDeltaJSON = Data(#"{"type":"response.function_call_arguments.delta","output_index":0,"delta":"{\"query\":\"mlx\"}"}"#.utf8)
    let argsDelta = try? parser.parseEvent(eventType: "response.function_call_arguments.delta", payload: argsDeltaJSON, apiProtocol: .responses, state: &respState)
    expect(argsDelta?.toolCalls?.first?.function?.arguments == #"{"query":"mlx"}"#, "Responses function_call_arguments.delta mismatch")

    let completedJSON = Data(#"{"type":"response.completed","response":{"status":"completed"}}"#.utf8)
    let completedDelta = try? parser.parseEvent(eventType: "response.completed", payload: completedJSON, apiProtocol: .responses, state: &respState)
    expect(completedDelta?.finishReason == "tool_calls", "Responses completed after tool_calls must report tool_calls")
    expect(respState.didFinish, "Responses state.didFinish must become true on response.completed")

    // 3. Responses API error propagation
    let failedJSON = Data(#"{"type":"response.failed","response":{"error":{"message":"Quota exceeded"}}}"#.utf8)
    var caughtError = false
    do {
        _ = try parser.parseEvent(eventType: "response.failed", payload: failedJSON, apiProtocol: .responses, state: &respState)
    } catch let error as LLMStreamError {
        caughtError = (error == .serverError("Quota exceeded"))
    } catch {
        caughtError = false
    }
    expect(caughtError, "Responses response.failed must throw LLMStreamError.serverError")
}

@MainActor
private func runOpenAIResponsesRequestTests() async {
    let client = OpenAIClient()
    let messages = [
        OpenAIMessage(role: "system", content: "You are a concise writing assistant."),
        OpenAIMessage(role: "user", content: "Find notes about Swift"),
        OpenAIMessage(
            role: "assistant",
            content: nil,
            toolCalls: [
                OpenAIToolCall(
                    id: "call_42",
                    type: "function",
                    function: OpenAIFunctionCall(name: "search_notes", arguments: #"{"query":"Swift"}"#)
                )
            ]
        ),
        OpenAIMessage(role: "tool", content: "Found 2 notes", name: "search_notes", toolCallId: "call_42"),
    ]
    let tool = OpenAIToolDefinition(
        name: "search_notes",
        description: "Search notes",
        parametersData: Data(#"{"type":"object","properties":{"query":{"type":"string"}}}"#.utf8)
    )

    let body = try? client.buildResponsesRequestBody(
        model: "qwen2.5",
        messages: messages,
        tools: [tool],
        maxOutputTokens: 128
    )
    expect(body?["model"] as? String == "qwen2.5", "Responses request model mismatch")
    expect(body?["instructions"] as? String == "You are a concise writing assistant.", "Responses instructions extraction mismatch")
    expect(body?["max_output_tokens"] as? Int == 128, "Responses max_output_tokens mismatch")

    let inputItems = body?["input"] as? [[String: Any]] ?? []
    expect(inputItems.count == 3, "Responses input should contain user message, function_call, and function_call_output")
    expect(inputItems.count == 3 && (inputItems[1]["type"] as? String) == "function_call", "Second input item must be function_call")
    expect(inputItems.count == 3 && (inputItems[2]["type"] as? String) == "function_call_output", "Third input item must be function_call_output")

    let toolsArray = body?["tools"] as? [[String: Any]] ?? []
    expect(toolsArray.first?["name"] as? String == "search_notes", "Responses tool schema must be flattened with top-level name")

    expect(OpenAIClient.shouldFallbackToChatCompletions(statusCode: 404), "HTTP 404 must trigger chat/completions fallback")
    expect(OpenAIClient.shouldFallbackToChatCompletions(statusCode: 405), "HTTP 405 must trigger chat/completions fallback")
    expect(!OpenAIClient.shouldFallbackToChatCompletions(statusCode: 401), "HTTP 401 auth error must NOT silently fallback")

    let cache = EndpointProtocolCache()
    await cache.record(.chatCompletions, for: "http://localhost:11434/")
    let cached = await cache.resolvedProtocol(for: "http://localhost:11434")
    expect(cached == .chatCompletions, "EndpointProtocolCache must normalize trailing slash and return cached protocol")
}

@MainActor
private func runLocalModelManagerSecurityTests() {
    expect(LocalModelManager.safeRelativeModelFilename("model.safetensors") == "model.safetensors", "Valid safetensors filename must pass")
    expect(LocalModelManager.safeRelativeModelFilename("../evil.safetensors") == nil, "Parent traversal filename must be rejected")
    expect(LocalModelManager.safeRelativeModelFilename("/etc/passwd") == nil, "Absolute path must be rejected")
    expect(LocalModelManager.safeRelativeModelFilename("%2e%2e/config.json") == nil, "URL-encoded traversal must be rejected")

    expect(LocalModelManager.isRequiredModelFile("config.json"), "config.json must be downloaded")
    expect(LocalModelManager.isRequiredModelFile("model.safetensors"), "model.safetensors must be downloaded")
    expect(!LocalModelManager.isRequiredModelFile("README.md"), "README.md should be skipped")
    expect(!LocalModelManager.isRequiredModelFile(".gitattributes"), "Hidden dotfiles should be skipped")

    let digest = LocalModelManager.sha256Hex(of: Data("mdwriter".utf8))
    expect(digest.count == 64, "SHA-256 hex digest must be 64 characters")
    expect(MDWriterInferenceServiceConstants.serviceName == "listentotherain.MDWriter.InferenceService", "XPC service name constant mismatch")
    expect(BuiltInOfflineModel.allCases.count == 2, "BuiltInOfflineModel must expose Qwen3-0.6B and Qwen3.5-0.8B")
    expect(BuiltInOfflineModel.qwen3Point6B.repoID == "mlx-community/Qwen3-0.6B-4bit", "Qwen3-0.6B repoID mismatch")
    expect(BuiltInOfflineModel.qwen35Point8B.repoID == "mlx-community/Qwen3.5-0.8B-MLX-4bit", "Qwen3.5-0.8B repoID mismatch")
}

@MainActor
private func runAppleIntelligenceAvailabilityTests() {
    expect(
        AppleIntelligenceAvailability.standardIconName == "apple.intelligence",
        "Apple Intelligence must use the standard apple.intelligence SF Symbol"
    )

    // Available state
    expect(AppleIntelligenceAvailability.available.isAvailable, ".available must report isAvailable == true")
    expect(
        AppleIntelligenceAvailability.available.unavailableDetail.isEmpty,
        ".available must not expose an unavailable detail string"
    )
    expect(
        !AppleIntelligenceAvailability.available.statusTitle.isEmpty,
        ".available must expose a non-empty statusTitle"
    )

    // Unavailable states
    let unavailableStates: [AppleIntelligenceAvailability] = [
        .deviceNotEligible,
        .notEnabledInSettings,
        .modelNotReady,
        .unsupportedOS,
    ]
    for state in unavailableStates {
        expect(!state.isAvailable, "\(state) must report isAvailable == false")
        expect(!state.statusTitle.isEmpty, "\(state) must expose a non-empty statusTitle")
        expect(!state.unavailableDetail.isEmpty, "\(state) must expose a non-empty unavailableDetail")
    }

    // Distinct states must not be equal
    expect(
        AppleIntelligenceAvailability.available != .unsupportedOS,
        ".available and .unsupportedOS must be distinct"
    )
}

@MainActor
private func runNoteSummaryFormatterTests() {
    let markdown = """
    # Heading One

    ## Subheading
      First summary line with **bold** text.

    Second summary line.
    Third line must not be included.
    """
    let summary = NoteSummaryFormatter.extractPlainSummary(from: markdown)
    expect(
        summary == "First summary line with **bold** text. Second summary line.",
        "extractPlainSummary should skip headings/blank lines and stop after 2 lines, got: \(summary)"
    )

    let longLine = "# Title\n" + String(repeating: "a", count: 500) + "\nSecond line"
    let truncated = NoteSummaryFormatter.extractPlainSummary(from: longLine, maxLines: 2, maxCharacters: 120)
    expect(
        truncated.count == 120,
        "extractPlainSummary should cap character length at 120, got \(truncated.count)"
    )

    let emptyHeadings = "# Only Heading\n\n## Another Heading\n   "
    expect(
        NoteSummaryFormatter.extractPlainSummary(from: emptyHeadings).isEmpty,
        "extractPlainSummary should return empty string when only headings/whitespace exist"
    )

    let cache = NoteSummaryCache()
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
    var computeCount = 0
    let first = cache.entry(noteKey: "note-1", modifiedAt: t0, contentLength: markdown.utf8.count) {
        computeCount += 1
        return markdown
    }
    let second = cache.entry(noteKey: "note-1", modifiedAt: t0, contentLength: markdown.utf8.count) {
        computeCount += 1
        return markdown
    }
    expect(computeCount == 1, "NoteSummaryCache must hit cache for identical note metadata")
    expect(first.plain == second.plain, "Cached summary must match original")

    let updated = cache.entry(
        noteKey: "note-1",
        modifiedAt: t0.addingTimeInterval(1),
        contentLength: markdown.utf8.count
    ) {
        computeCount += 1
        return "Updated paragraph"
    }
    expect(computeCount == 2, "NoteSummaryCache must invalidate when modifiedAt changes")
    expect(updated.plain == "Updated paragraph", "Updated summary should reflect new content")
}

@MainActor
private func runCryptoLegacyBackupTests() {
    let samplePayload = Data(#"{"version":"3.0","folders":[],"rootNotes":[]}"#.utf8)
    expect(!CryptoManager.shared.isEncrypted(data: samplePayload), "Plaintext JSON must not be flagged as encrypted")

    do {
        let encrypted = try CryptoManager.shared.encrypt(data: samplePayload, password: "correct-horse-battery")
        expect(CryptoManager.shared.isEncrypted(data: encrypted), "Encrypted legacy backup must carry MDWBK1ENC header")
        let decrypted = try CryptoManager.shared.decrypt(data: encrypted, password: "correct-horse-battery")
        expect(decrypted == samplePayload, "Legacy encrypted backup decryption must roundtrip identically")

        do {
            _ = try CryptoManager.shared.decrypt(data: encrypted, password: "wrong-password")
            expect(false, "Decryption with wrong password must throw")
        } catch let err as CryptoError {
            expect(err == .decryptionFailed, "Wrong password should throw .decryptionFailed, got \(err)")
        } catch {
            expect(false, "Unexpected error type for wrong password: \(error)")
        }

        do {
            _ = try CryptoManager.shared.decrypt(data: encrypted, password: "")
            expect(false, "Decryption with empty password must throw")
        } catch let err as CryptoError {
            expect(err == .missingPassword, "Empty password should throw .missingPassword, got \(err)")
        } catch {
            expect(false, "Unexpected error type for empty password: \(error)")
        }
    } catch {
        expect(false, "Legacy CryptoManager roundtrip threw unexpectedly: \(error)")
    }
}

@MainActor
private func runSyncProvidersAndSigV4Tests() async {
    expect(SyncProviderKind.allCases.count == 5, "Must expose 5 sync providers, got \(SyncProviderKind.allCases.count)")

    // 1. AWS SigV4 deterministic signing tests
    let emptyHash = AWSSigV4Signer.sha256Hex(Data())
    expect(
        emptyHash == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "SHA-256 of empty payload mismatch: \(emptyHash)"
    )
    expect(
        AWSSigV4Signer.awsPercentEncode("notes/中文 test.md", encodeSlash: false) == "notes/%E4%B8%AD%E6%96%87%20test.md",
        "awsPercentEncode(encodeSlash: false) must preserve slash and RFC3986-encode UTF-8/space"
    )

    if let s3URL = URL(string: "https://example.r2.cloudflarestorage.com/my-bucket/mdwriter/mdwriter_vault.mdwbk?list-type=2&max-keys=1") {
        var req = URLRequest(url: s3URL)
        req.httpMethod = "GET"
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14T22:13:20Z
        let signed = AWSSigV4Signer.sign(
            request: req,
            payload: Data(),
            accessKeyID: "AKIAIOSFODNN7EXAMPLE",
            secretAccessKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
            region: "auto",
            service: "s3",
            date: fixedDate
        )
        let auth = signed.value(forHTTPHeaderField: "Authorization") ?? ""
        let amzDate = signed.value(forHTTPHeaderField: "x-amz-date") ?? ""
        let payloadHash = signed.value(forHTTPHeaderField: "x-amz-content-sha256") ?? ""
        expect(amzDate == "20231114T221320Z", "x-amz-date mismatch: \(amzDate)")
        expect(payloadHash == emptyHash, "x-amz-content-sha256 mismatch: \(payloadHash)")
        expect(
            auth.hasPrefix("AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20231114/auto/s3/aws4_request, SignedHeaders="),
            "Authorization header format invalid: \(auth)"
        )
        expect(auth.contains(", Signature="), "Authorization header must include Signature")
    }

    // 2. CloudFolderSyncProvider real filesystem integration test
    let tempDir = URL(fileURLWithPath: "/tmp", isDirectory: true)
        .appendingPathComponent("mdwriter-sync-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let folderProvider = CloudFolderSyncProvider(folderURL: tempDir)
    do {
        let probeMessage = try await folderProvider.testConnection()
        expect(!probeMessage.isEmpty, "CloudFolderSyncProvider testConnection must return a message")

        let initialSnap = try await folderProvider.fetchRemoteVault()
        expect(initialSnap == nil, "Empty cloud folder must return nil remote vault")

        let vaultBytes = Data(#"{"version":"4.0","folders":[],"rootNotes":[]}"#.utf8)
        let rev = try await folderProvider.uploadVault(vaultBytes, expectedRevision: nil)
        expect(rev != nil && !(rev?.isEmpty ?? true), "uploadVault must return non-empty revision")

        let fetched = try await folderProvider.fetchRemoteVault()
        expect(fetched?.vaultData == vaultBytes, "fetchRemoteVault must roundtrip exact vault bytes")

        let imgBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try await folderProvider.uploadImage(imgBytes, named: "sample-test.png")
        let remoteImages = try await folderProvider.listRemoteImages()
        expect(remoteImages.contains("sample-test.png"), "listRemoteImages must include uploaded image")
        let downloadedImg = try await folderProvider.downloadImage(named: "sample-test.png")
        expect(downloadedImg == imgBytes, "downloadImage must roundtrip exact image bytes")
    } catch {
        expect(false, "CloudFolderSyncProvider integration test failed: \(error)")
    }

    // 3. ImageManager safe write traversal defense
    expect(
        !ImageManager.shared.saveImageData(Data([1, 2, 3]), preferredFilename: "../escape.png"),
        "saveImageData must reject path traversal filenames"
    )
    expect(
        !ImageManager.shared.saveImageData(Data([1, 2, 3]), preferredFilename: "sub/dir.png"),
        "saveImageData must reject nested path separators"
    )
}

@MainActor
private func runBackupSchemaAndGitSyncIntegrationTests() async {
    // 1. Legacy v3 .mdwbk JSON backward-compatibility decoding
    let v3JSON = """
    {
      "version": "3.0",
      "createdAt": "2026-05-01T10:00:00Z",
      "folders": [
        {
          "name": "Projects",
          "icon": "folder",
          "subfolders": [],
          "notes": [
            {
              "title": "Legacy Note",
              "content": "# Hello v3",
              "createdAt": "2026-05-01T09:00:00Z",
              "modifiedAt": "2026-05-01T09:30:00Z",
              "isTrashed": false,
              "order": 0,
              "snapshots": [{"content": "# Old", "createdAt": "2026-05-01T09:10:00Z"}]
            }
          ]
        }
      ],
      "rootNotes": []
    }
    """
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    do {
        let decoded = try decoder.decode(BackupRoot.self, from: Data(v3JSON.utf8))
        expect(decoded.version == "3.0", "Legacy v3 backup version should decode cleanly")
        expect(decoded.folders.count == 1 && decoded.folders[0].notes.count == 1, "Legacy v3 folder/note hierarchy must decode")
        expect(decoded.folders[0].syncID == nil && decoded.folders[0].notes[0].tags == nil, "Optional v4 fields must default to nil for v3 payloads")
    } catch {
        expect(false, "Legacy v3 BackupRoot decode failed: \(error)")
    }

    // 2. Real two-repo GitSyncProvider roundtrip + external .md edit & discovery test
    guard let gitPath = GitSyncProvider.findGitExecutable() else {
        print("[SKIP] Git executable unavailable; skipping GitSyncProvider integration test")
        return
    }

    let base = URL(fileURLWithPath: "/tmp", isDirectory: true)
        .appendingPathComponent("mdwriter-git-sync-test-\(UUID().uuidString)", isDirectory: true)
    let bareRemote = base.appendingPathComponent("remote.git", isDirectory: true)
    let repoA = base.appendingPathComponent("device-a", isDirectory: true)
    let repoB = base.appendingPathComponent("device-b", isDirectory: true)
    let imagesA = base.appendingPathComponent("images-a", isDirectory: true)
    let imagesB = base.appendingPathComponent("images-b", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: base) }

    do {
        let fm = FileManager.default
        try fm.createDirectory(at: bareRemote, withIntermediateDirectories: true)
        try fm.createDirectory(at: imagesA, withIntermediateDirectories: true)
        try fm.createDirectory(at: imagesB, withIntermediateDirectories: true)

        // Initialize real bare remote repository
        let initBare = Process()
        initBare.executableURL = URL(fileURLWithPath: gitPath)
        initBare.arguments = ["init", "--bare", bareRemote.path]
        initBare.standardOutput = Pipe()
        initBare.standardError = Pipe()
        try initBare.run()
        initBare.waitUntilExit()
        expect(initBare.terminationStatus == 0, "git init --bare must succeed")

        let noteSyncID = UUID()
        let folderSyncID = UUID()
        let sampleImageName = "diagram-test.png"
        let sampleImageData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02])
        try sampleImageData.write(to: imagesA.appendingPathComponent(sampleImageName))

        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let initialRoot = BackupRoot(
            version: "4.0",
            createdAt: now,
            folders: [
                BackupFolder(
                    syncID: folderSyncID,
                    name: "Engineering",
                    icon: "hammer",
                    createdAt: now,
                    subfolders: [],
                    notes: [
                        BackupNote(
                            syncID: noteSyncID,
                            title: "Architecture Spec",
                            content: "# Spec\n\n![diagram](\(sampleImageName))\n",
                            createdAt: now,
                            modifiedAt: now,
                            isTrashed: false,
                            isPinned: true,
                            order: 1,
                            tags: ["swift", "sync"],
                            snapshots: [BackupSnapshot(content: "# Draft", createdAt: now.addingTimeInterval(-60))],
                            memos: [BackupMemo(content: "Ship v4", createdAt: now)]
                        )
                    ]
                )
            ],
            rootNotes: []
        )

        // Device A tests connection, writes readable Markdown tree, commits & pushes to bare remote
        let providerA = GitSyncProvider(config: GitSyncConfiguration(
            localRepoPath: repoA.path,
            remoteURL: bareRemote.path,
            branch: "main",
            personalAccessToken: nil
        ))
        let connA = try await providerA.testConnection()
        expect(!connA.isEmpty, "GitSyncProvider.testConnection must succeed on bare remote")

        _ = try await providerA.pullAndReadRemote(imagesDirectory: imagesA)
        let pushResult = try await providerA.writeAndPush(mergedRoot: initialRoot, imagesDirectory: imagesA)
        expect(pushResult.pushed, "Device A must push initial commit to bare remote")
        expect(pushResult.commitHash != nil, "Device A must return commit hash")

        let expectedMDFile = repoA.appendingPathComponent("Engineering/Architecture Spec.md")
        expect(fm.fileExists(atPath: expectedMDFile.path), "GitSyncProvider must emit readable Markdown file at Engineering/Architecture Spec.md")

        // Device B pulls from bare remote and reconstructs full BackupRoot + images
        let providerB = GitSyncProvider(config: GitSyncConfiguration(
            localRepoPath: repoB.path,
            remoteURL: bareRemote.path,
            branch: "main",
            personalAccessToken: nil
        ))
        let (pulledRootB, imagesDownloadedB) = try await providerB.pullAndReadRemote(imagesDirectory: imagesB)
        expect(pulledRootB != nil, "Device B must reconstruct BackupRoot from remote Git repo")
        expect(imagesDownloadedB == 1, "Device B must download 1 image from Git repo, got \(imagesDownloadedB)")
        if let rootB = pulledRootB {
            let folderB = rootB.folders.first(where: { $0.syncID == folderSyncID })
            expect(folderB?.name == "Engineering", "Folder syncID & name must survive Git roundtrip")
            let noteB = folderB?.notes.first(where: { $0.syncID == noteSyncID })
            expect(noteB?.title == "Architecture Spec", "Note title must survive Git roundtrip")
            expect(noteB?.tags == ["swift", "sync"], "Note tags must survive Git roundtrip")
            expect(noteB?.isPinned == true, "Note isPinned must survive Git roundtrip")
            expect(noteB?.memos?.count == 1, "Note memos must survive Git roundtrip")
        }

        // Simulate external edit + new note directly on repoB (like editing on GitHub web UI), commit & push
        let editedPath = repoB.appendingPathComponent("Engineering/Architecture Spec.md")
        try "# Spec Updated Externally\n\nNew paragraph from GitHub web.".write(to: editedPath, atomically: true, encoding: .utf8)
        let externalNewFile = repoB.appendingPathComponent("External Note.md")
        try "# Brand New\n\nCreated outside MDWriter.".write(to: externalNewFile, atomically: true, encoding: .utf8)

        for args in [
            ["-C", repoB.path, "add", "-A"],
            ["-C", repoB.path, "commit", "--no-gpg-sign", "-m", "External GitHub edit"],
            ["-C", repoB.path, "push", "origin", "main"]
        ] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: gitPath)
            p.arguments = args
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            try p.run()
            p.waitUntilExit()
            expect(p.terminationStatus == 0, "External git command \(args.joined(separator: " ")) must succeed")
        }

        // Device A pulls and detects BOTH external edit and newly created .md file
        let (pulledRootA, _) = try await providerA.pullAndReadRemote(imagesDirectory: imagesA)
        let updatedNoteA = pulledRootA?.folders.first(where: { $0.syncID == folderSyncID })?.notes.first(where: { $0.syncID == noteSyncID })
        expect(
            updatedNoteA?.content.contains("New paragraph from GitHub web.") == true,
            "GitSyncProvider must detect external .md edits on pull"
        )
        let discoveredNew = pulledRootA?.rootNotes.first(where: { $0.title == "External Note" })
        expect(
            discoveredNew?.content.contains("Created outside MDWriter.") == true,
            "GitSyncProvider must discover brand-new untracked .md files committed externally"
        )
    } catch {
        expect(false, "GitSyncProvider integration test failed: \(error)")
    }
}

@main
@MainActor
struct MDWriterInvariantTestRunner {
    static func main() async {
        runAppThemeTests()
        runExportStyleTests()
        runLLMProviderTests()
        runImageManagerSecurityTests()
        runSSEParserDualProtocolTests()
        await runOpenAIResponsesRequestTests()
        runLocalModelManagerSecurityTests()
        runAppleIntelligenceAvailabilityTests()
        runNoteSummaryFormatterTests()
        runCryptoLegacyBackupTests()
        await runSyncProvidersAndSigV4Tests()
        await runBackupSchemaAndGitSyncIntegrationTests()

        if failures.isEmpty {
            print("[PASS] All MDWriter Swift 6 invariant unit tests passed.")
        } else {
            for failure in failures {
                fputs("[FAIL] \(failure)\n", stderr)
            }
            exit(1)
        }
    }
}
