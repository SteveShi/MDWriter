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
    }
    expect(LLMProvider.ollama.healthCheckPath == "/", "Ollama healthCheckPath must be /")
    expect(LLMProvider.llamaCpp.healthCheckPath == "/health", "llama.cpp healthCheckPath must be /health")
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
private func runSSEParserTypeTests() {
    let parser = SSEParser()
    _ = parser
    let delta = ChatStreamDelta(content: "hello", reasoningContent: "think", toolCalls: nil, finishReason: "stop")
    expect(delta.content == "hello", "ChatStreamDelta.content mismatch")
    expect(delta.reasoningContent == "think", "ChatStreamDelta.reasoningContent mismatch")
    expect(delta.finishReason == "stop", "ChatStreamDelta.finishReason mismatch")
}

@main
@MainActor
struct MDWriterInvariantTestRunner {
    static func main() {
        runAppThemeTests()
        runExportStyleTests()
        runLLMProviderTests()
        runImageManagerSecurityTests()
        runSSEParserTypeTests()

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
