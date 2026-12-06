//
//  main.swift
//  MDWriterInferenceService
//
//  Entry point for the out-of-process MLX 0.5B inference XPC Service.
//

import Foundation

final class InferenceServiceDelegate: NSObject, NSXPCListenerDelegate {
    private let exportedObject = MLXInferenceServiceHandler()

    func listener(
        _ listener: NSXPCListener,
        shouldAcceptNewConnection newConnection: NSXPCConnection
    ) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: MDWriterInferenceXPCProtocol.self)
        newConnection.exportedObject = exportedObject
        newConnection.resume()
        return true
    }
}

let delegate = InferenceServiceDelegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
