//
//  AppleIntelligenceAvailability.swift
//  MDWriter
//
//  Pure-Swift description of Apple Intelligence (Foundation Models) availability.
//  Keeps availability probing isolated from UI code so it can be unit-tested.
//

import Foundation

#if canImport(FoundationModels)
    import FoundationModels
#endif

enum AppleIntelligenceAvailability: Equatable, Sendable {
    case available
    case deviceNotEligible
    case notEnabledInSettings
    case modelNotReady
    case unsupportedOS

    /// Standard Apple Intelligence SF Symbol name.
    static let standardIconName: String = "apple.intelligence"

    var isAvailable: Bool { self == .available }

    var statusTitle: String {
        switch self {
        case .available:
            return String(localized: "AI Ready")
        case .deviceNotEligible:
            return String(localized: "Apple Intelligence Unavailable")
        case .notEnabledInSettings:
            return String(localized: "Apple Intelligence Disabled")
        case .modelNotReady:
            return String(localized: "Apple Intelligence Preparing")
        case .unsupportedOS:
            return String(localized: "Requires macOS 26 or Later")
        }
    }

    var unavailableDetail: String {
        switch self {
        case .available:
            return ""
        case .deviceNotEligible:
            return String(
                localized: "Apple Intelligence is not available for third-party apps on this device or region."
            )
        case .notEnabledInSettings:
            return String(localized: "Enable Apple Intelligence in System Settings > Apple Intelligence & Siri.")
        case .modelNotReady:
            return String(localized: "On-device Apple Intelligence model is downloading or preparing.")
        case .unsupportedOS:
            return String(localized: "Requires macOS 26 or later on Apple Silicon.")
        }
    }

    /// Probes the current system availability of the on-device Foundation Models runtime.
    static var current: AppleIntelligenceAvailability {
        #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                switch SystemLanguageModel.default.availability {
                case .available:
                    return .available
                case .unavailable(.deviceNotEligible):
                    return .deviceNotEligible
                case .unavailable(.appleIntelligenceNotEnabled):
                    return .notEnabledInSettings
                case .unavailable(.modelNotReady):
                    return .modelNotReady
                @unknown default:
                    return .deviceNotEligible
                }
            }
        #endif
        return .unsupportedOS
    }
}
