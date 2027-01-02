//
//  S3SyncProvider.swift
//  MDWriter
//
//  S3-Compatible Object Storage Sync Provider (AWS Signature Version 4)
//

import Foundation
import CryptoKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

// MARK: - AWS Signature Version 4

public struct AWSSigV4Signer: Sendable {
    public init() {}

    // MARK: Primitives

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return hexString(Array(digest))
    }

    public static func hmacSHA256(key: Data, message: Data) -> Data {
        let symmetricKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: symmetricKey)
        return Data(mac)
    }

    /// RFC 3986 unreserved characters only: `A-Za-z0-9-_.~`
    public static func awsPercentEncode(_ string: String, encodeSlash: Bool = true) -> String {
        let hexDigits: [UInt8] = Array("0123456789ABCDEF".utf8)
        var out: [UInt8] = []
        let utf8 = Array(string.utf8)
        out.reserveCapacity(utf8.count)
        for byte in utf8 {
            switch byte {
            case 0x41...0x5A, // A-Z
                 0x61...0x7A, // a-z
                 0x30...0x39, // 0-9
                 0x2D,        // -
                 0x5F,        // _
                 0x2E,        // .
                 0x7E:        // ~
                out.append(byte)
            case 0x2F where !encodeSlash: // /
                out.append(byte)
            default:
                out.append(0x25) // %
                out.append(hexDigits[Int(byte >> 4)])
                out.append(hexDigits[Int(byte & 0x0F)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: Signing

    public static func sign(
        request: URLRequest,
        payload: Data,
        accessKeyID: String,
        secretAccessKey: String,
        region: String,
        service: String = "s3",
        date: Date = Date()
    ) -> URLRequest {
        guard let url = request.url else { return request }

        let amzDate = utcDateFormatter("yyyyMMdd'T'HHmmss'Z'").string(from: date)
        let dateStamp = String(amzDate.prefix(8))
        let payloadHash = sha256Hex(payload)
        let method = (request.httpMethod ?? "GET").uppercased()

        let host = hostHeaderValue(for: url)
        let canonicalPath = canonicalURI(for: url)
        let canonicalQuery = canonicalQueryString(for: url)

        // Collect headers to sign (lowercased), excluding ones we recompute.
        var headers: [String: String] = [:]
        for (name, value) in request.allHTTPHeaderFields ?? [:] {
            let lowered = name.lowercased()
            if lowered == "authorization"
                || lowered == "host"
                || lowered == "x-amz-date"
                || lowered == "x-amz-content-sha256" {
                continue
            }
            headers[lowered] = normalizedHeaderValue(value)
        }
        headers["host"] = host
        headers["x-amz-date"] = amzDate
        headers["x-amz-content-sha256"] = payloadHash

        let sortedNames = headers.keys.sorted()
        let canonicalHeaders = sortedNames
            .map { "\($0):\(headers[$0] ?? "")\n" }
            .joined()
        let signedHeaders = sortedNames.joined(separator: ";")

        let canonicalRequest = [
            method,
            canonicalPath,
            canonicalQuery,
            canonicalHeaders,
            signedHeaders,
            payloadHash
        ].joined(separator: "\n")

        let credentialScope = "\(dateStamp)/\(region)/\(service)/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            amzDate,
            credentialScope,
            sha256Hex(Data(canonicalRequest.utf8))
        ].joined(separator: "\n")

        let kDate = hmacSHA256(key: Data(("AWS4" + secretAccessKey).utf8), message: Data(dateStamp.utf8))
        let kRegion = hmacSHA256(key: kDate, message: Data(region.utf8))
        let kService = hmacSHA256(key: kRegion, message: Data(service.utf8))
        let kSigning = hmacSHA256(key: kService, message: Data("aws4_request".utf8))
        let signature = hexString(Array(hmacSHA256(key: kSigning, message: Data(stringToSign.utf8))))

        let authorization = "AWS4-HMAC-SHA256 Credential=\(accessKeyID)/\(credentialScope), "
            + "SignedHeaders=\(signedHeaders), Signature=\(signature)"

        var signed = request
        signed.setValue(host, forHTTPHeaderField: "Host")
        signed.setValue(amzDate, forHTTPHeaderField: "X-Amz-Date")
        signed.setValue(payloadHash, forHTTPHeaderField: "X-Amz-Content-Sha256")
        signed.setValue(authorization, forHTTPHeaderField: "Authorization")
        return signed
    }

    // MARK: Helpers

    static func hexString(_ bytes: [UInt8]) -> String {
        let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            out.append(hexDigits[Int(byte >> 4)])
            out.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func utcDateFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone(identifier: "UTC") ?? .current
        formatter.dateFormat = format
        return formatter
    }

    static func hostHeaderValue(for url: URL) -> String {
        var host = url.host ?? ""
        if host.contains(":") && !host.hasPrefix("[") {
            host = "[\(host)]"
        }
        guard let port = url.port else { return host }
        let scheme = (url.scheme ?? "https").lowercased()
        if (scheme == "https" && port == 443) || (scheme == "http" && port == 80) {
            return host
        }
        return "\(host):\(port)"
    }

    static func canonicalURI(for url: URL) -> String {
        let path = url.path
        if path.isEmpty { return "/" }
        let withLeadingSlash = path.hasPrefix("/") ? path : "/" + path
        return awsPercentEncode(withLeadingSlash, encodeSlash: false)
    }

    static func canonicalQueryString(for url: URL) -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems,
              !items.isEmpty else {
            return ""
        }
        let encoded: [(name: String, value: String)] = items.map {
            (name: awsPercentEncode($0.name), value: awsPercentEncode($0.value ?? ""))
        }
        let sorted = encoded.sorted { lhs, rhs in
            if lhs.name == rhs.name { return lhs.value < rhs.value }
            return lhs.name < rhs.name
        }
        return sorted.map { "\($0.name)=\($0.value)" }.joined(separator: "&")
    }

    static func normalizedHeaderValue(_ value: String) -> String {
        value
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
            .joined(separator: " ")
    }
}

// MARK: - Configuration

public struct S3Configuration: Sendable {
    public let endpointURL: String
    public let region: String
    public let bucket: String
    public let prefix: String
    public let accessKeyID: String
    public let secretAccessKey: String
    public let usePathStyle: Bool

    public init(
        endpointURL: String,
        region: String,
        bucket: String,
        prefix: String,
        accessKeyID: String,
        secretAccessKey: String,
        usePathStyle: Bool
    ) {
        self.endpointURL = endpointURL
        self.region = region
        self.bucket = bucket
        self.prefix = prefix
        self.accessKeyID = accessKeyID
        self.secretAccessKey = secretAccessKey
        self.usePathStyle = usePathStyle
    }
}

// MARK: - Provider

public struct S3SyncProvider: SyncTransportProvider {
    public let kind: SyncProviderKind = .s3

    private static let vaultFileName = "mdwriter_vault.mdwbk"
    private static let imagesFolderName = "images"

    private let config: S3Configuration
    private let normalizedPrefix: String

    public init(config: S3Configuration) {
        self.config = config
        self.normalizedPrefix = Self.normalizePrefix(config.prefix)
    }

    /// Normalizes a key prefix: no leading "/", and (when non-empty) a trailing "/".
    static func normalizePrefix(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix("/") {
            value = String(value.dropFirst())
        }
        if value.isEmpty { return "" }
        while value.hasSuffix("/") {
            value = String(value.dropLast())
        }
        if value.isEmpty { return "" }
        return value + "/"
    }

    // MARK: SyncTransportProvider

    public func testConnection() async throws -> String {
        try validateConfiguration()
        var items = [
            URLQueryItem(name: "list-type", value: "2"),
            URLQueryItem(name: "max-keys", value: "1")
        ]
        if !normalizedPrefix.isEmpty {
            items.append(URLQueryItem(name: "prefix", value: normalizedPrefix))
        }
        let request = try makeSignedRequest(method: "GET", key: "", queryItems: items, payload: Data())
        let (data, http) = try await send(request)
        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return "\(String(localized: "Connected to S3 bucket")): \(config.bucket)"
    }

    public func fetchRemoteVault() async throws -> SyncRemoteSnapshot? {
        try validateConfiguration()
        let key = normalizedPrefix + Self.vaultFileName
        let request = try makeSignedRequest(method: "GET", key: key, payload: Data())
        let (data, http) = try await send(request)
        if http.statusCode == 404 { return nil }
        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        let revision = headerValue("ETag", in: http)
        let modifiedAt = headerValue("Last-Modified", in: http).flatMap { Self.parseHTTPDate($0) }
        return SyncRemoteSnapshot(vaultData: data, revision: revision, modifiedAt: modifiedAt)
    }

    public func uploadVault(_ data: Data, expectedRevision: String?) async throws -> String? {
        try validateConfiguration()
        let key = normalizedPrefix + Self.vaultFileName
        let request = try makeSignedRequest(
            method: "PUT",
            key: key,
            payload: data,
            extraHeaders: ["Content-Type": "application/octet-stream"]
        )
        let (body, http) = try await send(request)
        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpError(http.statusCode, String(decoding: body, as: UTF8.self))
        }
        return headerValue("ETag", in: http)
    }

    public func listRemoteImages() async throws -> Set<String> {
        try validateConfiguration()
        let imagesPrefix = normalizedPrefix + Self.imagesFolderName + "/"
        var names = Set<String>()
        var continuationToken: String?
        var page = 0

        repeat {
            page += 1
            var items = [
                URLQueryItem(name: "list-type", value: "2"),
                URLQueryItem(name: "prefix", value: imagesPrefix),
                URLQueryItem(name: "max-keys", value: "1000")
            ]
            if let token = continuationToken, !token.isEmpty {
                items.append(URLQueryItem(name: "continuation-token", value: token))
            }
            let request = try makeSignedRequest(method: "GET", key: "", queryItems: items, payload: Data())
            let (data, http) = try await send(request)
            guard (200...299).contains(http.statusCode) else {
                throw SyncError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
            }
            let parsed = Self.parseListObjectsResponse(data)
            for key in parsed.keys {
                guard key.hasPrefix(imagesPrefix) else { continue }
                let relative = String(key.dropFirst(imagesPrefix.count))
                guard !relative.isEmpty, !relative.contains("/") else { continue }
                names.insert(relative)
            }
            if parsed.isTruncated, let next = parsed.nextContinuationToken, !next.isEmpty, page < 1000 {
                continuationToken = next
            } else {
                continuationToken = nil
            }
        } while continuationToken != nil

        return names
    }

    public func downloadImage(named filename: String) async throws -> Data {
        try validateConfiguration()
        let key = try imageKey(for: filename)
        let request = try makeSignedRequest(method: "GET", key: key, payload: Data())
        let (data, http) = try await send(request)
        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return data
    }

    public func uploadImage(_ data: Data, named filename: String) async throws {
        try validateConfiguration()
        let key = try imageKey(for: filename)
        let request = try makeSignedRequest(
            method: "PUT",
            key: key,
            payload: data,
            extraHeaders: ["Content-Type": "application/octet-stream"]
        )
        let (body, http) = try await send(request)
        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpError(http.statusCode, String(decoding: body, as: UTF8.self))
        }
    }

    // MARK: Request Building

    private func validateConfiguration() throws {
        if config.bucket.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SyncError.notConfigured(String(localized: "S3 bucket name is required"))
        }
        if config.accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || config.secretAccessKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SyncError.missingCredentials(String(localized: "S3 access key ID and secret access key are required"))
        }
    }

    private func imageKey(for filename: String) throws -> String {
        let name = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            throw SyncError.notConfigured("\(String(localized: "Invalid image file name")): \(filename)")
        }
        return normalizedPrefix + Self.imagesFolderName + "/" + name
    }

    private func makeSignedRequest(
        method: String,
        key: String,
        queryItems: [URLQueryItem] = [],
        payload: Data = Data(),
        extraHeaders: [String: String] = [:]
    ) throws -> URLRequest {
        let url = try buildURL(key: key, queryItems: queryItems)
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (name, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if !payload.isEmpty || method == "PUT" || method == "POST" {
            request.httpBody = payload
        }
        return AWSSigV4Signer.sign(
            request: request,
            payload: payload,
            accessKeyID: config.accessKeyID,
            secretAccessKey: config.secretAccessKey,
            region: config.region,
            service: "s3"
        )
    }

    private func buildURL(key: String, queryItems: [URLQueryItem]) throws -> URL {
        var rawEndpoint = config.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawEndpoint.isEmpty {
            throw SyncError.invalidURL(config.endpointURL)
        }
        if !rawEndpoint.contains("://") {
            rawEndpoint = "https://" + rawEndpoint
        }
        guard var components = URLComponents(string: rawEndpoint),
              let host = components.host,
              !host.isEmpty else {
            throw SyncError.invalidURL(config.endpointURL)
        }
        if components.scheme?.isEmpty ?? true {
            components.scheme = "https"
        }

        let basePath: String
        if components.percentEncodedPath.isEmpty || components.percentEncodedPath == "/" {
            basePath = ""
        } else {
            basePath = components.percentEncodedPath.hasSuffix("/")
                ? String(components.percentEncodedPath.dropLast())
                : components.percentEncodedPath
        }

        let encodedKey = AWSSigV4Signer.awsPercentEncode(key, encodeSlash: false)
        let encodedBucket = AWSSigV4Signer.awsPercentEncode(
            config.bucket.trimmingCharacters(in: .whitespacesAndNewlines),
            encodeSlash: false
        )

        if config.usePathStyle {
            var path = basePath + "/" + encodedBucket
            if !key.isEmpty {
                path += "/" + encodedKey
            }
            components.percentEncodedPath = path
        } else {
            let hostWithoutBrackets = host.hasPrefix("[") && host.hasSuffix("]")
                ? String(host.dropFirst().dropLast())
                : host
            components.host = "\(config.bucket.trimmingCharacters(in: .whitespacesAndNewlines)).\(hostWithoutBrackets)"
            components.percentEncodedPath = basePath + (key.isEmpty ? "/" : "/" + encodedKey)
        }

        components.queryItems = queryItems.isEmpty ? nil : queryItems

        guard let url = components.url else {
            throw SyncError.invalidURL(config.endpointURL)
        }
        return url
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

    private func headerValue(_ name: String, in response: HTTPURLResponse) -> String? {
        guard let raw = response.value(forHTTPHeaderField: name) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: Parsing

    static func parseHTTPDate(_ value: String) -> Date? {
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy"
        ]
        for format in formats {
            let formatter = AWSSigV4Signer.utcDateFormatter(format)
            if let date = formatter.date(from: value) {
                return date
            }
        }
        return nil
    }

    static func parseListObjectsResponse(_ data: Data) -> (keys: [String], nextContinuationToken: String?, isTruncated: Bool) {
        let delegate = S3ListObjectsXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        _ = parser.parse()
        return (delegate.keys, delegate.nextContinuationToken, delegate.isTruncated)
    }
}

// MARK: - ListObjectsV2 XML Delegate

private final class S3ListObjectsXMLDelegate: NSObject, XMLParserDelegate {
    var keys: [String] = []
    var nextContinuationToken: String?
    var isTruncated = false

    private var buffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        buffer = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) {
            buffer += text
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "Key":
            if !value.isEmpty { keys.append(value) }
        case "NextContinuationToken":
            nextContinuationToken = value.isEmpty ? nil : value
        case "IsTruncated":
            isTruncated = value.lowercased() == "true"
        default:
            break
        }
        buffer = ""
    }
}
