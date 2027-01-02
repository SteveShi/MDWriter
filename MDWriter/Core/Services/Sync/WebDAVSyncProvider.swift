//
//  WebDAVSyncProvider.swift
//  MDWriter
//
//  Sync transport backed by any RFC 4918 WebDAV server
//  (Nextcloud, Jianguoyun, Synology NAS, Alist, ...).
//

import Foundation

// MARK: - Configuration

public struct WebDAVConfiguration: Sendable {
    public let serverURL: String
    public let remotePath: String
    public let username: String
    public let password: String

    public init(serverURL: String, remotePath: String, username: String, password: String) {
        self.serverURL = serverURL
        self.remotePath = remotePath
        self.username = username
        self.password = password
    }
}

// MARK: - WebDAV Sync Provider

public struct WebDAVSyncProvider: SyncTransportProvider {
    public let kind: SyncProviderKind = .webDAV

    public static let vaultFileName = "mdwriter_vault.mdwbk"
    public static let imagesDirectoryName = "images"

    private let config: WebDAVConfiguration

    public init(config: WebDAVConfiguration) {
        self.config = config
    }

    // MARK: SyncTransportProvider

    public func testConnection() async throws -> String {
        let endpoint = try makeEndpoint()
        let baseURL = try makeURL(from: endpoint, segments: endpoint.segments, isDirectory: true)

        let (body, response) = try await send(
            method: "PROPFIND",
            url: baseURL,
            headers: [
                "Depth": "0",
                "Content-Type": "application/xml; charset=utf-8"
            ],
            body: Data(Self.propfindBody.utf8)
        )

        switch response.statusCode {
        case 200, 207:
            break
        case 404:
            // Authenticated but the collection does not exist yet; it is created below.
            break
        case 401, 403:
            throw SyncError.httpError(response.statusCode, Self.describe(body))
        default:
            throw SyncError.httpError(response.statusCode, Self.describe(body))
        }

        try await ensureRemoteDirectory(endpoint: endpoint)
        return String(localized: "Connected to WebDAV server successfully.")
    }

    public func fetchRemoteVault() async throws -> SyncRemoteSnapshot? {
        let endpoint = try makeEndpoint()
        let vaultURL = try makeURL(
            from: endpoint,
            segments: endpoint.segments + [Self.vaultFileName]
        )

        let (body, response) = try await send(method: "GET", url: vaultURL)

        switch response.statusCode {
        case 200:
            let etag = Self.headerValue("ETag", in: response)
            let lastModifiedRaw = Self.headerValue("Last-Modified", in: response)
            let lastModified = lastModifiedRaw.flatMap(Self.parseHTTPDate(_:))
            let revision = etag ?? lastModifiedRaw
            return SyncRemoteSnapshot(
                vaultData: body,
                revision: revision,
                modifiedAt: lastModified
            )
        case 404:
            return nil
        default:
            throw SyncError.httpError(response.statusCode, Self.describe(body))
        }
    }

    public func uploadVault(_ data: Data, expectedRevision: String?) async throws -> String? {
        // `expectedRevision` is intentionally not sent as a conditional header: several
        // WebDAV servers reject If-Match with ETags they rewrite themselves.
        let endpoint = try makeEndpoint()
        try await ensureRemoteDirectory(endpoint: endpoint)

        let vaultURL = try makeURL(
            from: endpoint,
            segments: endpoint.segments + [Self.vaultFileName]
        )

        let (body, response) = try await send(
            method: "PUT",
            url: vaultURL,
            headers: ["Content-Type": "application/octet-stream"],
            body: data
        )

        switch response.statusCode {
        case 200, 201, 204:
            return Self.headerValue("ETag", in: response)
        default:
            throw SyncError.httpError(response.statusCode, Self.describe(body))
        }
    }

    public func listRemoteImages() async throws -> Set<String> {
        let endpoint = try makeEndpoint()
        let imagesSegments = endpoint.segments + [Self.imagesDirectoryName]
        let imagesURL = try makeURL(from: endpoint, segments: imagesSegments, isDirectory: true)

        let (body, response) = try await send(
            method: "PROPFIND",
            url: imagesURL,
            headers: [
                "Depth": "1",
                "Content-Type": "application/xml; charset=utf-8"
            ],
            body: Data(Self.propfindBody.utf8)
        )

        switch response.statusCode {
        case 200, 207:
            let xml = String(decoding: body, as: UTF8.self)
            return Self.directChildNames(in: xml, collectionSegments: imagesSegments)
        case 404:
            return []
        default:
            throw SyncError.httpError(response.statusCode, Self.describe(body))
        }
    }

    public func downloadImage(named filename: String) async throws -> Data {
        let name = try validatedImageName(filename)
        let endpoint = try makeEndpoint()
        let imageURL = try makeURL(
            from: endpoint,
            segments: endpoint.segments + [Self.imagesDirectoryName, name]
        )

        let (body, response) = try await send(method: "GET", url: imageURL)
        switch response.statusCode {
        case 200:
            return body
        default:
            throw SyncError.httpError(response.statusCode, Self.describe(body))
        }
    }

    public func uploadImage(_ data: Data, named filename: String) async throws {
        let name = try validatedImageName(filename)
        let endpoint = try makeEndpoint()
        try await ensureRemoteDirectory(endpoint: endpoint)

        let imageURL = try makeURL(
            from: endpoint,
            segments: endpoint.segments + [Self.imagesDirectoryName, name]
        )

        let (body, response) = try await send(
            method: "PUT",
            url: imageURL,
            headers: ["Content-Type": "application/octet-stream"],
            body: data
        )

        switch response.statusCode {
        case 200, 201, 204:
            return
        default:
            throw SyncError.httpError(response.statusCode, Self.describe(body))
        }
    }

    // MARK: - Endpoint / URL Building

    /// Decoded path segments of the WebDAV target collection.
    private struct Endpoint {
        let scheme: String
        let host: String
        let port: Int?
        let segments: [String]
    }

    private func makeEndpoint() throws -> Endpoint {
        let rawServer = config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawServer.isEmpty else {
            throw SyncError.notConfigured(String(localized: "WebDAV server URL is not configured."))
        }
        guard let components = URLComponents(string: rawServer),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            throw SyncError.invalidURL(rawServer)
        }

        var segments: [String] = []
        let serverPath = components.percentEncodedPath
        for piece in serverPath.split(separator: "/", omittingEmptySubsequences: true) {
            let raw = String(piece)
            segments.append(raw.removingPercentEncoding ?? raw)
        }

        let remote = config.remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        for piece in remote.split(separator: "/", omittingEmptySubsequences: true) {
            let raw = String(piece)
            segments.append(raw.removingPercentEncoding ?? raw)
        }

        return Endpoint(scheme: scheme, host: host, port: components.port, segments: segments)
    }

    private func makeURL(from endpoint: Endpoint, segments: [String], isDirectory: Bool = false) throws -> URL {
        var components = URLComponents()
        components.scheme = endpoint.scheme
        components.host = endpoint.host
        components.port = endpoint.port

        let encoded = segments.map(Self.encodeSegment)
        var path = "/" + encoded.joined(separator: "/")
        if isDirectory && !path.hasSuffix("/") {
            path += "/"
        }
        components.percentEncodedPath = path

        guard let url = components.url else {
            throw SyncError.invalidURL(config.serverURL)
        }
        return url
    }

    private static func encodeSegment(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#;%\\")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    // MARK: - Directory Creation

    private func ensureRemoteDirectory(endpoint: Endpoint) async throws {
        try await createCollection(endpoint: endpoint, segments: endpoint.segments)
        try await createCollection(
            endpoint: endpoint,
            segments: endpoint.segments + [Self.imagesDirectoryName]
        )
    }

    private func createCollection(endpoint: Endpoint, segments: [String]) async throws {
        let url = try makeURL(from: endpoint, segments: segments, isDirectory: true)
        let (body, response) = try await send(method: "MKCOL", url: url)
        switch response.statusCode {
        case 200, 201, 204, 301, 302, 405:
            // 405 means the collection already exists.
            return
        default:
            throw SyncError.httpError(response.statusCode, Self.describe(body))
        }
    }

    // MARK: - Request Plumbing

    private func send(
        method: String,
        url: URL,
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 60
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        if let authorization = authorizationHeader {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            request.httpBody = body
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let urlError as URLError {
            throw SyncError.networkError(urlError.localizedDescription)
        } catch {
            throw SyncError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw SyncError.networkError(String(localized: "The server returned an unexpected response."))
        }
        return (data, httpResponse)
    }

    private var authorizationHeader: String? {
        let user = config.username
        guard !user.isEmpty else { return nil }
        let raw = "\(user):\(config.password)"
        let encoded = Data(raw.utf8).base64EncodedString()
        return "Basic \(encoded)"
    }

    // MARK: - Response Helpers

    private static let propfindBody = """
    <?xml version="1.0" encoding="utf-8"?>
    <d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>
    """

    private static func describe(_ data: Data) -> String {
        String(decoding: data.prefix(512), as: UTF8.self)
    }

    private static func headerValue(_ name: String, in response: HTTPURLResponse) -> String? {
        let target = name.lowercased()
        for (key, value) in response.allHeaderFields {
            guard let keyString = key as? String else { continue }
            if keyString.lowercased() == target {
                let trimmed = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        }
        return nil
    }

    private static func parseHTTPDate(_ raw: String) -> Date? {
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy"
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) {
                return date
            }
        }
        return nil
    }

    private func validatedImageName(_ filename: String) throws -> String {
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (trimmed as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !trimmed.contains("/") else {
            throw SyncError.notConfigured(String(localized: "Invalid image file name."))
        }
        return name
    }

    // MARK: - PROPFIND Parsing

    /// Extracts the direct children file names from a `Depth: 1` PROPFIND response.
    private static func directChildNames(in xml: String, collectionSegments: [String]) -> Set<String> {
        var names = Set<String>()
        for href in extractHrefs(from: xml) {
            guard let components = normalizedHrefComponents(href) else { continue }
            guard !components.isEmpty else { continue }

            let isDirectChild: Bool
            if components == collectionSegments {
                // The collection itself.
                isDirectChild = false
            } else if components.count == 1 {
                // Relative href (file name only).
                isDirectChild = true
            } else if components.count == collectionSegments.count + 1,
                      Array(components.dropLast()) == collectionSegments {
                isDirectChild = true
            } else {
                let parent = Array(components.dropLast())
                if parent.count <= collectionSegments.count,
                   !parent.isEmpty,
                   Array(collectionSegments.suffix(parent.count)) == parent {
                    isDirectChild = true
                } else {
                    isDirectChild = false
                }
            }

            guard isDirectChild, let name = components.last, !name.isEmpty else { continue }
            names.insert(name)
        }
        return names
    }

    /// Percent-decodes an `href` value and returns its path segments.
    /// Returns `nil` for collections (trailing slash) and root references.
    private static func normalizedHrefComponents(_ href: String) -> [String]? {
        var value = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        if let queryIndex = value.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            value = String(value[value.startIndex..<queryIndex])
        }

        let lowered = value.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
            guard let url = URL(string: value) else { return nil }
            value = url.path
        } else if let decoded = value.removingPercentEncoding {
            value = decoded
        }

        guard !value.isEmpty else { return nil }
        if value.hasSuffix("/") { return nil }

        let pieces = value.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        return pieces.isEmpty ? nil : pieces
    }

    private static func extractHrefs(from xml: String) -> [String] {
        let pattern = "<(?:[A-Za-z0-9_.\\-]+:)?href\\b[^>]*>([^<]*)</(?:[A-Za-z0-9_.\\-]+:)?href>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsXML = xml as NSString
        let matches = regex.matches(in: xml, options: [], range: NSRange(location: 0, length: nsXML.length))
        return matches.compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            let range = match.range(at: 1)
            guard range.location != NSNotFound else { return nil }
            return unescapeXML(nsXML.substring(with: range))
        }
    }

    private static func unescapeXML(_ value: String) -> String {
        var result = value
        let replacements = [
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&apos;", "'"),
            ("&#39;", "'")
        ]
        for (entity, replacement) in replacements {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result
    }
}
