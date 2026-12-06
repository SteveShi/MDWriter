//
//  BuiltInInferenceClient.swift
//  MDWriter
//
//  Main-app client bridge to the isolated MDWriterInferenceService.xpc process.
//  Enforces crash isolation, circuit-breaker recovery, and strict prediction timeouts.
//

import Combine
import Foundation

@MainActor
final class BuiltInInferenceClient: ObservableObject {
    static let shared = BuiltInInferenceClient()

    @Published var isModelLoaded: Bool = false
    @Published var residentMemoryBytes: Int64 = 0
    @Published var lastError: String? = nil
    @Published var isCircuitBroken: Bool = false

    private var connection: NSXPCConnection?
    private var crashTimestamps: [Date] = []
    private var circuitResetDate: Date?
    private var activeRequestID: String?

    private let maxCrashesPerWindow = 2
    private let crashWindowSeconds: TimeInterval = 60.0
    private let idleTimeoutSeconds: Double = 300.0

    var formattedMemoryUsage: String {
        guard residentMemoryBytes > 0 else { return "0 MB" }
        return ByteCountFormatter.string(fromByteCount: residentMemoryBytes, countStyle: .memory)
    }

    // MARK: - Public Inference API

    func ensureModelLoaded(atPath path: String) async throws {
        refreshCircuitState()
        guard !isCircuitBroken else {
            throw NSError(
                domain: "MDWriter.BuiltInInferenceClient",
                code: 503,
                userInfo: [NSLocalizedDescriptionKey: "Offline micro-model service paused after repeated crashes."]
            )
        }

        let proxy = try obtainProxy()
        let timeout = idleTimeoutSeconds

        let result: (Bool, String?) = try await withCheckedThrowingContinuation { continuation in
            let resumeOnce = ResumeOnceBox(continuation)
            proxy.loadModel(atPath: path, idleTimeoutSeconds: timeout) { success, errMsg in
                resumeOnce.resume(returning: (success, errMsg))
            }
        }

        if !result.0 {
            let msg = result.1 ?? "Failed to load offline model."
            lastError = msg
            throw NSError(
                domain: "MDWriter.BuiltInInferenceClient",
                code: 500,
                userInfo: [NSLocalizedDescriptionKey: msg]
            )
        }

        isModelLoaded = true
        lastError = nil
        await refreshStatus()
    }

    func predictCompletion(
        modelPath: String,
        prefix: String,
        suffix: String,
        maxTokens: Int = 28,
        temperature: Double = 0.25,
        timeoutSeconds: Double = 2.5
    ) async throws -> String? {
        try await ensureModelLoaded(atPath: modelPath)

        let requestID = UUID().uuidString
        activeRequestID = requestID

        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: String?.self) { group in
                group.addTask {
                    try await self.invokeXPCPredict(
                        prefix: prefix,
                        suffix: suffix,
                        maxTokens: maxTokens,
                        temperature: temperature,
                        requestID: requestID
                    )
                }

                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                    throw CancellationError()
                }

                let first = try await group.next() ?? nil
                group.cancelAll()
                return first
            }
        } onCancel: {
            Task { @MainActor in
                self.cancelActivePrediction(requestID: requestID)
            }
        }
    }

    private func invokeXPCPredict(
        prefix: String,
        suffix: String,
        maxTokens: Int,
        temperature: Double,
        requestID: String
    ) async throws -> String? {
        let proxy = try obtainProxy()
        return try await withCheckedThrowingContinuation { continuation in
            let resumeOnce = ResumeOnceBox(continuation)
            proxy.predictCompletion(
                prefix: prefix,
                suffix: suffix,
                maxTokens: maxTokens,
                temperature: temperature,
                requestID: requestID
            ) { text, errMsg in
                if let errMsg, !errMsg.isEmpty {
                    resumeOnce.resume(throwing: NSError(
                        domain: "MDWriter.BuiltInInferenceClient",
                        code: 500,
                        userInfo: [NSLocalizedDescriptionKey: errMsg]
                    ))
                } else {
                    resumeOnce.resume(returning: text)
                }
            }
        }
    }

    func cancelActivePrediction(requestID: String? = nil) {
        let targetID = requestID ?? activeRequestID
        guard let targetID else { return }
        if activeRequestID == targetID {
            activeRequestID = nil
        }
        if let proxy = connection?.remoteObjectProxy as? MDWriterInferenceXPCProtocol {
            proxy.cancelPrediction(requestID: targetID)
        }
    }

    func unloadModel() async {
        guard let conn = connection,
              let proxy = conn.remoteObjectProxy as? MDWriterInferenceXPCProtocol
        else {
            isModelLoaded = false
            residentMemoryBytes = 0
            return
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeOnce = VoidResumeOnceBox(continuation)
            proxy.unloadModel {
                resumeOnce.resume()
            }
        }
        isModelLoaded = false
        await refreshStatus()
    }

    func refreshStatus() async {
        guard let conn = connection,
              let proxy = conn.remoteObjectProxy as? MDWriterInferenceXPCProtocol
        else {
            isModelLoaded = false
            residentMemoryBytes = 0
            return
        }

        let snapshot: (Bool, Int64) = await withCheckedContinuation { continuation in
            let resumeOnce = NonThrowingResumeOnceBox(continuation)
            proxy.healthStatus { loaded, bytes, _ in
                resumeOnce.resume(returning: (loaded, bytes))
            }
        }
        isModelLoaded = snapshot.0
        residentMemoryBytes = snapshot.1
    }

    func resetCircuitBreaker() {
        crashTimestamps.removeAll()
        circuitResetDate = nil
        isCircuitBroken = false
        lastError = nil
    }

    // MARK: - XPC Connection Management

    private func obtainProxy() throws -> MDWriterInferenceXPCProtocol {
        if connection == nil {
            let conn = NSXPCConnection(serviceName: MDWriterInferenceServiceConstants.serviceName)
            conn.remoteObjectInterface = NSXPCInterface(with: MDWriterInferenceXPCProtocol.self)
            conn.interruptionHandler = { [weak self] in
                Task { @MainActor in
                    self?.handleServiceInterruption(reason: "XPC inference worker interrupted.")
                }
            }
            conn.invalidationHandler = { [weak self] in
                Task { @MainActor in
                    self?.handleServiceInvalidation(reason: "XPC inference worker invalidated.")
                }
            }
            conn.resume()
            connection = conn
        }

        guard let proxy = connection?.remoteObjectProxyWithErrorHandler({ [weak self] error in
            Task { @MainActor in
                self?.lastError = error.localizedDescription
            }
        }) as? MDWriterInferenceXPCProtocol else {
            throw NSError(
                domain: "MDWriter.BuiltInInferenceClient",
                code: 500,
                userInfo: [NSLocalizedDescriptionKey: "Unable to create XPC proxy for MDWriterInferenceService."]
            )
        }
        return proxy
    }

    private func handleServiceInterruption(reason: String) {
        isModelLoaded = false
        residentMemoryBytes = 0
        lastError = reason
        recordCrashEvent()
    }

    private func handleServiceInvalidation(reason: String) {
        connection = nil
        isModelLoaded = false
        residentMemoryBytes = 0
        lastError = reason
        recordCrashEvent()
    }

    private func recordCrashEvent() {
        let now = Date()
        crashTimestamps.append(now)
        crashTimestamps.removeAll { now.timeIntervalSince($0) > crashWindowSeconds }
        if crashTimestamps.count >= maxCrashesPerWindow {
            isCircuitBroken = true
            circuitResetDate = now.addingTimeInterval(crashWindowSeconds)
        }
    }

    private func refreshCircuitState() {
        if let resetDate = circuitResetDate, Date() >= resetDate {
            resetCircuitBreaker()
        }
    }
}

// MARK: - Thread-Safe Continuation Guards

private final class ResumeOnceBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(throwing: error)
    }
}

private final class NonThrowingResumeOnceBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }
}

private final class VoidResumeOnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    func resume() {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume()
    }
}
