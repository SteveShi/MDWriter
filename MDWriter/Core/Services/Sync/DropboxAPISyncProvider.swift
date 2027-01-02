//
//  DropboxAPISyncProvider.swift
//  MDWriter
//
//  Direct bidirectional sync via Dropbox REST API v2
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Configuration

public struct DropboxAPIConfiguration: Sendable {
    public let accessToken: String
    public let remoteFolder: String

    public init(accessToken: String, remoteFolder: String = "/MDWriter") {
        self.accessToken = accessToken
        self.remoteFolder = Self.normalizeFolder(remoteFolder)
    }

    /// "" or "/" becomes ""; otherwise guarantees a leading "/" and no trailing "/".
    static func normalizeFolder(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "/" { return "" }
        var value = trimmed
        while value.hasPrefix("/") {
            value = String(value.dropFirst())
        }
        while value.hasSuffix("/") {
            value = String(value.dropLast())
        }
        if value.isEmpty { return "" }
        return "/" + value
    }
}

// MARK: - Dropbox-API-Arg JSON Encoding

/// Serializes a JSON object into an ASCII-only string, escaping every scalar above 0x7F
/// as `\uXXXX` (with surrogate pairs for scalars outside the BMP), per Dropbox-API-Arg rules.
public func dropboxHeaderJSON(_ object: [String: Any]) throws -> String {
    let data: Data
    do {
        data = try JSONSerialization.data(withJSONObject: object, options: [])
    } catch {
        throw SyncError.networkError("\(String(localized: "Failed to encode Dropbox request arguments")): \(error.localizedDescription)")
    }
    guard let json = String(data: data, encoding: .utf8) else {
        throw SyncError.networkError(String(localized: "Failed to encode Dropbox request arguments"))
    }
    return escapeNonASCII(json)
}

/// Escapes all scalars > 0x7F into `\uXXXX` sequences (double sequence for surrogate pairs).
func escapeNonASCII(_ input: String) -> String {
    var out = String.UnicodeScalarView()
    out.reserveCapacity(input.unicodeScalars.count)
    for scalar in input.unicodeScalars {
        if scalar.value <= 0x7F {
            out.append(scalar)
        } else if scalar.value <= 0xFFFF {
            appendUnicodeEscape(scalar.value, to: &out)
        } else {
            let adjusted = scalar.value - 0x10000
            let high = 0xD800 + (adjusted >> 10)
            let low = 0xDC00 + (adjusted & 0x3FF)
            appendUnicodeEscape(high, to: &out)
            appendUnicodeEscape(low, to: &out)
        }
    }
    return String(out)
}

private func appendUnicodeEscape(_ value: UInt32, to out: inout String.UnicodeScalarView) {
    let digits: [UInt8] = Array("0123456789abcdef".utf8)
    var bytes: [UInt8] = [0x5C, 0x75] // \u
    bytes.append(digits[Int((value >> 12) & 0xF)])
    bytes.append(digits[Int((value >> 8) & 0xF)])
    bytes.append(digits[Int((value >> 4) & 0xF)])
    bytes.append(digits[Int(value & 0xF)])
    out.append(contentsOf: String(decoding: bytes, as: UTF8.self).unicodeScalars)
}

// MARK: - Provider

public struct DropboxAPISyncProvider: SyncTransportProvider {
    public let kind: SyncProviderKind = .dropboxAPI

    private static let apiBase = "https://api.dropboxapi.com/2"
    private static let contentBase = "https://content.dropboxapi.com/2"
    private static let vaultFileName = "mdwriter_vault.mdwbk"
    private static let imagesFolderName = "images"

    private let config: DropboxAPIConfiguration

    public init(config: DropboxAPIConfiguration) {
        self.config = config
    }

    // MARK: SyncTransportProvider

    public func testConnection() async throws -> String {
        try validateConfiguration()
        let request = try makeRPCRequest(path: "users/get_current_account", arguments: nil, body: Data("null".utf8))
        let (data, http) = try await send(request)
        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        let json = Self.parseJSONObject(data)
        if let displayName = json?["display_name"] as? String, !displayName.isEmpty {
            if let email = json?["email"] as? String, !email.isEmpty {
                return "\(displayName) (\(email))"
            }
            return displayName
        }
        if let email = json?["email"] as? String, !email.isEmpty {
            return email
        }
        return String(localized: "Connected to Dropbox")
    }

    public func fetchRemoteVault() async throws -> SyncRemoteSnapshot? {
        try validateConfiguration()
        let request = try makeContentRequest(
            path: "files/download",
            arguments: ["path": remotePath(Self.vaultFileName)],
            payload: Data(),
            contentType: nil
        )
        let (data, http) = try await send(request)
        if http.statusCode == 409, Self.isNotFoundResponse(data) { return nil }
        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        var revision: String?
        var modifiedAt: Date?
        if let raw = http.value(forHTTPHeaderField: "Dropbox-API-Result"),
           let metaData = raw.data(using: .utf8),
           let meta = Self.parseJSONObject(metaData) {
            revision = meta["rev"] as? String
            if let serverModified = meta["server_modified"] as? String {
                modifiedAt = Self.parseDropboxDate(serverModified)
            }
        }
        return SyncRemoteSnapshot(vaultData: data, revision: revision, modifiedAt: modifiedAt)
    }

    public func uploadVault(_ data: Data, expectedRevision: String?) async throws -> String? {
        try validateConfiguration()
        let arguments: [String: Any] = [
            "path": remotePath(Self.vaultFileName),
            "mode": "overwrite",
            "autorename": false,
            "mute": true
        ]
        let request = try makeContentRequest(
            path: "files/upload",
            arguments: arguments,
            payload: data,
            contentType: "application/octet-stream"
        )
        let (body, http) = try await send(request)
        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpError(http.statusCode, String(decoding: body, as: UTF8.self))
        }
        let json = Self.parseJSONObject(body)
        return json?["rev"] as? String
    }

    public func listRemoteImages() async throws -> Set<String> {
        try validateConfiguration()
        let folderPath = remotePath(Self.imagesFolderName)
        let arguments: [String: Any] = [
            "path": folderPath,
            "recursive": false,
            "include_deleted": false
        ]
        let initialRequest = try makeRPCRequest(path: "files/list_folder", arguments: arguments, body: nil)
        let (firstBody, firstHTTP) = try await send(initialRequest)
        if firstHTTP.statusCode == 409, Self.isNotFoundResponse(firstBody) { return [] }
        guard (200...299).contains(firstHTTP.statusCode) else {
            throw SyncError.httpError(firstHTTP.statusCode, String(decoding: firstBody, as: UTF8.self))
        }

        var names = Set<String>()
        Self.collectImageNames(from: firstBody, into: &names)
        var cursor = Self.parseJSONObject(firstBody)?["cursor"] as? String
        var hasMore = (Self.parseJSONObject(firstBody)?["has_more"] as? Bool) ?? false
        var page = 0

        while hasMore, let currentCursor = cursor, !currentCursor.isEmpty, page < 1000 {
            page += 1
            let continueArguments: [String: Any] = ["cursor": currentCursor]
            let continueRequest = try makeRPCRequest(
                path: "files/list_folder/continue",
                arguments: continueArguments,
                body: nil
            )
            let (body, http) = try await send(continueRequest)
            guard (200...299).contains(http.statusCode) else {
                throw SyncError.httpError(http.statusCode, String(decoding: body, as: UTF8.self))
            }
            Self.collectImageNames(from: body, into: &names)
            let json = Self.parseJSONObject(body)
            cursor = json?["cursor"] as? String
            hasMore = (json?["has_more"] as? Bool) ?? false
        }

        return names
    }

    public func downloadImage(named filename: String) async throws -> Data {
        try validateConfiguration()
        let request = try makeContentRequest(
            path: "files/download",
            arguments: ["path": imagePath(filename)],
            payload: Data(),
            contentType: nil
        )
        let (data, http) = try await send(request)
        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return data
    }

    public func uploadImage(_ data: Data, named filename: String) async throws {
        try validateConfiguration()
        let arguments: [String: Any] = [
            "path": try imagePath(filename),
            "mode": "overwrite",
            "autorename": false,
            "mute": true
        ]
        let request = try makeContentRequest(
            path: "files/upload",
            arguments: arguments,
            payload: data,
            contentType: "application/octet-stream"
        )
        let (body, http) = try await send(request)
        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpError(http.statusCode, String(decoding: body, as: UTF8.self))
        }
    }

    // MARK: Paths & Validation

    private func validateConfiguration() throws {
        if config.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SyncError.missingCredentials(String(localized: "Dropbox access token is required"))
        }
    }

    private func remotePath(_ component: String) -> String {
        "\(config.remoteFolder)/\(component)"
    }

    private func imagePath(_ filename: String) throws -> String {
        let name = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            throw SyncError.notConfigured("\(String(localized: "Invalid image file name")): \(filename)")
        }
        return remotePath("\(Self.imagesFolderName)/\(name)")
    }

    // MARK: Request Building

    /// RPC-style Dropbox endpoints take their arguments as a JSON request body.
    private func makeRPCRequest(path: String, arguments: [String: Any]?, body: Data?) throws -> URLRequest {
        guard let url = URL(string: "\(Self.apiBase)/\(path)") else {
            throw SyncError.invalidURL("\(Self.apiBase)/\(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(config.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let arguments {
            let json = try dropboxHeaderJSON(arguments)
            request.httpBody = Data(json.utf8)
        } else {
            request.httpBody = body ?? Data("null".utf8)
        }
        return request
    }

    private func makeContentRequest(
        path: String,
        arguments: [String: Any],
        payload: Data,
        contentType: String?
    ) throws -> URLRequest {
        guard let url = URL(string: "\(Self.contentBase)/\(path)") else {
            throw SyncError.invalidURL("\(Self.contentBase)/\(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(config.accessToken)", forHTTPHeaderField: "Authorization")
        let json = try dropboxHeaderJSON(arguments)
        request.setValue(json, forHTTPHeaderField: "Dropbox-API-Arg")
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = payload
        }
        return request
    }

    // MARK: Networking

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw SyncError.networkError(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw SyncError.networkError(String(localized: "Invalid server response"))
        }
        return (data, http)
    }

    // MARK: Parsing Helpers

    static func parseJSONObject(_ data: Data) -> [String: Any]? {
        guard !data.isEmpty else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: []),
              let dictionary = object as? [String: Any] else {
            return nil
        }
        return dictionary
    }

    static func isNotFoundResponse(_ data: Data) -> Bool {
        let text = String(decoding: data, as: UTF8.self).lowercased()
        return text.contains("not_found")
    }

    static func collectImageNames(from data: Data, into names: inout Set<String>) {
        guard let entries = parseJSONObject(data)?["entries"] as? [[String: Any]] else { return }
        for entry in entries {
            guard (entry[".tag"] as? String) == "file" else { continue }
            guard let name = entry["name"] as? String, !name.isEmpty, !name.contains("/") else { continue }
            names.insert(name)
        }
    }

    static func parseDropboxDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone(identifier: "UTC") ?? .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        if let date = formatter.date(from: value) { return date }
        // Tolerate fractional seconds.
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        return formatter.date(from: value)
    }
}
