//
//  ImageManager.swift
//  MDWriter
//
//  Created for Image Persistence and Sandboxing
//

import AppKit
import Foundation

// 使用全局非隔离变量来避开 Swift 6 对类实例属性的自动隔离推断
nonisolated(unsafe) private let imageCache = NSCache<NSString, NSImage>()

final class ImageManager: @unchecked Sendable {
    nonisolated static let shared = ImageManager()

    private let imagesDirectoryName = "Images"

    nonisolated init() {}

    // 获取（或创建）图片存储目录
    nonisolated var imagesDirectoryURL: URL? {
        let fm = FileManager.default
        guard
            let documentsURL = fm.urls(for: .documentDirectory, in: .userDomainMask).first
        else {
            return nil
        }
        let url = documentsURL.appendingPathComponent(imagesDirectoryName)

        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        }

        return url
    }

    /// 将外部 URL 的图片复制到沙盒，并返回新的文件名
    func saveImage(from url: URL) -> String? {
        guard let imagesDir = imagesDirectoryURL else { return nil }
        let fm = FileManager.default

        // 生成唯一文件名，保留原始扩展名
        let fileExtension = url.pathExtension.isEmpty ? "png" : url.pathExtension
        let filename = UUID().uuidString + "." + fileExtension
        let destinationURL = imagesDir.appendingPathComponent(filename)

        do {
            // 如果是安全范围外的文件，需要 startAccessingSecurityScopedResource
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }

            try fm.copyItem(at: url, to: destinationURL)
            return filename
        } catch {
            print("Error saving image: \(error)")
            return nil
        }
    }

    /// 保存 NSImage 对象（例如来自粘贴板的图片数据）
    func saveImage(_ image: NSImage) -> String? {
        guard let imagesDir = imagesDirectoryURL else { return nil }
        guard let tiffData = image.tiffRepresentation,
            let bitmapImage = NSBitmapImageRep(data: tiffData),
            let pngData = bitmapImage.representation(using: .png, properties: [:])
        else {
            return nil
        }

        let filename = UUID().uuidString + ".png"
        let destinationURL = imagesDir.appendingPathComponent(filename)

        do {
            try pngData.write(to: destinationURL)
            return filename
        } catch {
            print("Error saving image data: \(error)")
            return nil
        }
    }

    /// 解析外部传入的字符串路径：剥离 file:// 前缀、URL 解码、解析绝对/家目录/相对到沙盒图片目录的 URL
    nonisolated private func resolve(_ pathOrFilename: String) -> (decoded: String, url: URL)? {
        var cleanPath = pathOrFilename
        if cleanPath.hasPrefix("file://") {
            cleanPath = String(cleanPath.dropFirst(7))
        }
        let decodedPath = cleanPath.removingPercentEncoding ?? cleanPath

        // 安全检查：拒绝包含路径遍历的路径
        if decodedPath.contains("..") {
            print("[ImageManager] Security: Rejected path with '..' traversal: \(decodedPath)")
            return nil
        }

        var resolvedURL: URL?
        if decodedPath.hasPrefix("/") {
            resolvedURL = URL(fileURLWithPath: decodedPath)
        } else if decodedPath.hasPrefix("~") {
            resolvedURL = URL(fileURLWithPath: (decodedPath as NSString).expandingTildeInPath)
        } else {
            guard let imagesDir = imagesDirectoryURL else { return nil }
            resolvedURL = imagesDir.appendingPathComponent(decodedPath)
        }

        guard let url = resolvedURL else { return nil }

        // 规范化路径并验证安全性
        let canonicalURL = url.resolvingSymlinksInPath()

        // 定义允许的目录白名单
        let fm = FileManager.default
        guard let documentsURL = fm.urls(for: .documentDirectory, in: .userDomainMask).first,
              let imagesDir = imagesDirectoryURL else {
            return nil
        }

        let allowedPaths = [
            imagesDir.resolvingSymlinksInPath().path,
            documentsURL.resolvingSymlinksInPath().path
        ]

        let canonicalPath = canonicalURL.path
        let isAllowed = allowedPaths.contains { canonicalPath.hasPrefix($0) }

        if !isAllowed {
            print("[ImageManager] Security: Rejected path outside allowed directories: \(canonicalPath)")
            return nil
        }

        return (decodedPath, canonicalURL)
    }

    /// 根据文件名或路径读取图片
    nonisolated func loadImage(named pathOrFilename: String) -> NSImage? {
        print("[ImageManager] Loading: \(pathOrFilename)")

        guard let resolved = resolve(pathOrFilename) else {
            print("[ImageManager] Error: Could not resolve images directory")
            return nil
        }

        if let cached = imageCache.object(forKey: resolved.decoded as NSString) {
            return cached
        }

        print("[ImageManager] Resolved URL: \(resolved.url.path)")

        if let image = NSImage(contentsOf: resolved.url) {
            print("[ImageManager] Success: Loaded \(resolved.decoded)")
            imageCache.setObject(image, forKey: resolved.decoded as NSString)
            return image
        } else {
            print("[ImageManager] Failure: Could not load image at \(resolved.url.path)")
            return nil
        }
    }

    /// 获取图片的完整路径（用于 QuickLook 或其他用途）
    nonisolated func fileURL(for pathOrFilename: String) -> URL? {
        return resolve(pathOrFilename)?.url
    }

    // MARK: - Binary Data Persistence (Backup Restore / Folder Export)

    /// 以指定文件名原子写入图片二进制（用于备份恢复、同步与导入）。
    /// - 文件名必须为纯文件名：非空、不含 `/`、`\`、`..`，且解析后必须落在沙盒白名单目录内。
    /// - 目标文件已存在且内容完全一致时直接返回成功，避免无意义的重复写入。
    nonisolated func saveImageData(_ data: Data, preferredFilename: String) -> Bool {
        let filename = preferredFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !filename.isEmpty,
              !filename.contains("/"),
              !filename.contains("\\"),
              !filename.contains(".."),
              filename != "." else {
            print("[ImageManager] Security: Rejected invalid image filename: \(preferredFilename)")
            return false
        }

        guard let resolved = resolve(filename) else {
            return false
        }
        let destinationURL = resolved.url
        let fm = FileManager.default

        // 内容相同则跳过写入
        if fm.fileExists(atPath: destinationURL.path),
           let existing = try? Data(contentsOf: destinationURL),
           existing == data {
            return true
        }

        do {
            let parentURL = destinationURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: parentURL.path) {
                try fm.createDirectory(at: parentURL, withIntermediateDirectories: true)
            }
            try data.write(to: destinationURL, options: .atomic)
            imageCache.removeObject(forKey: resolved.decoded as NSString)
            return true
        } catch {
            print("Error saving image data: \(error)")
            return false
        }
    }

    /// 通过 resolve(filename) 安全读取沙盒内图片二进制。
    nonisolated func readImageData(named filename: String) -> Data? {
        guard !filename.isEmpty, let resolved = resolve(filename) else {
            return nil
        }
        return try? Data(contentsOf: resolved.url)
    }

    /// 解析 Markdown 中引用的本地图片文件名集合（`![alt](target)` 与 `<img src="target">`）。
    /// 忽略外链（http/https/data）与包含 `..` 的路径，只返回本地实际存在的图片文件名。
    nonisolated func referencedImageFilenames(in markdown: String) -> Set<String> {
        var candidates = Set<String>()

        func consider(_ rawTarget: String) {
            var target = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
            // 去除 Markdown 可选标题：![alt](path "title")
            if let spaceIndex = target.firstIndex(where: { $0 == " " || $0 == "\t" }) {
                target = String(target[target.startIndex..<spaceIndex])
            }
            // 去除尖括号包裹：![](<path>)
            if target.hasPrefix("<") && target.hasSuffix(">") {
                target = String(target.dropFirst().dropLast())
            }
            guard !target.isEmpty else { return }

            let lowered = target.lowercased()
            guard !lowered.hasPrefix("http://"),
                  !lowered.hasPrefix("https://"),
                  !lowered.hasPrefix("data:"),
                  !lowered.hasPrefix("mailto:"),
                  !lowered.hasPrefix("//") else { return }

            // 去掉可选查询串后取最后一个路径分量
            if let queryIndex = target.firstIndex(of: "?") {
                target = String(target[target.startIndex..<queryIndex])
            }
            let decoded = target.removingPercentEncoding ?? target
            guard !decoded.contains("..") else { return }

            let filename = (decoded as NSString).lastPathComponent
            guard !filename.isEmpty else { return }
            candidates.insert(filename)
        }

        // 1. ![alt](target)
        if let imageRegex = try? NSRegularExpression(pattern: #"!\[[^\]]*\]\(([^)]*)\)"#) {
            let ns = markdown as NSString
            let matches = imageRegex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
            for match in matches where match.numberOfRanges > 1 {
                consider(ns.substring(with: match.range(at: 1)))
            }
        }

        // 2. <img ... src="target">
        if let htmlRegex = try? NSRegularExpression(
            pattern: #"<img\b[^>]*\bsrc\s*=\s*[\"']([^\"']+)[\"']"#,
            options: [.caseInsensitive]
        ) {
            let ns = markdown as NSString
            let matches = htmlRegex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
            for match in matches where match.numberOfRanges > 1 {
                consider(ns.substring(with: match.range(at: 1)))
            }
        }

        var existing = Set<String>()
        for filename in candidates where readImageData(named: filename) != nil {
            existing.insert(filename)
        }
        return existing
    }
}
