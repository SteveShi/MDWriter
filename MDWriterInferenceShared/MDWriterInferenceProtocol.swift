//
//  MDWriterInferenceProtocol.swift
//  MDWriterInferenceShared
//
//  Shared XPC IPC protocol between MDWriter.app and the isolated MDWriterInferenceService.xpc child process.
//

import Foundation

public enum MDWriterInferenceServiceConstants {
    public static let serviceName = "listentotherain.MDWriter.InferenceService"
}

@objc public protocol MDWriterInferenceXPCProtocol {
    /// Load a local MLX model directory inside the isolated XPC process.
    func loadModel(
        atPath path: String,
        idleTimeoutSeconds: Double,
        reply: @escaping (Bool, String?) -> Void
    )

    /// Predict a short single-sentence continuation at the current cursor position.
    func predictCompletion(
        prefix: String,
        suffix: String,
        maxTokens: Int,
        temperature: Double,
        requestID: String,
        reply: @escaping (String?, String?) -> Void
    )

    /// Cancel an in-flight prediction request.
    func cancelPrediction(requestID: String)

    /// Explicitly unload model weights and release MLX GPU cache.
    func unloadModel(reply: @escaping () -> Void)

    /// Report current model readiness, resident memory (bytes), and loaded model path.
    func healthStatus(reply: @escaping (Bool, Int64, String?) -> Void)
}
