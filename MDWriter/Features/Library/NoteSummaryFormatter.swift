//
//  NoteSummaryFormatter.swift
//  MDWriter
//
//  笔记列表摘要的 O(1) 早停提取与缓存，避免每次列表刷新对长文档全量切行及重复解析 Markdown。
//

import Foundation

enum NoteSummaryFormatter {
    static func extractPlainSummary(
        from text: String,
        maxLines: Int = 2,
        maxCharacters: Int = 240
    ) -> String {
        guard !text.isEmpty, maxLines > 0, maxCharacters > 0 else { return "" }

        var collected: [Substring] = []
        collected.reserveCapacity(maxLines)
        var collectedChars = 0

        var cursor = text.startIndex
        while cursor < text.endIndex && collected.count < maxLines && collectedChars < maxCharacters {
            let lineEnd = text[cursor...].firstIndex(where: { $0 == "\n" || $0 == "\r" }) ?? text.endIndex
            let line = text[cursor..<lineEnd]

            var trimmedStart = line.startIndex
            while trimmedStart < line.endIndex && (line[trimmedStart] == " " || line[trimmedStart] == "\t") {
                trimmedStart = line.index(after: trimmedStart)
            }

            if trimmedStart < line.endIndex && line[trimmedStart] != "#" {
                let remainingBudget = maxCharacters - collectedChars
                if remainingBudget > 0 {
                    let candidate = line[trimmedStart..<line.endIndex]
                    if candidate.count <= remainingBudget {
                        collected.append(candidate)
                        collectedChars += candidate.count
                    } else {
                        let endIdx = candidate.index(candidate.startIndex, offsetBy: remainingBudget)
                        collected.append(candidate[..<endIdx])
                        collectedChars = maxCharacters
                    }
                }
            }

            if lineEnd == text.endIndex {
                break
            }
            var next = text.index(after: lineEnd)
            if text[lineEnd] == "\r" && next < text.endIndex && text[next] == "\n" {
                next = text.index(after: next)
            }
            cursor = next
        }

        return collected.joined(separator: " ")
    }

    static func makeAttributedSummary(from plainSummary: String) -> AttributedString {
        guard !plainSummary.isEmpty else { return AttributedString() }
        do {
            return try AttributedString(
                markdown: plainSummary,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            )
        } catch {
            return AttributedString(plainSummary)
        }
    }
}

@MainActor
final class NoteSummaryCache {
    static let shared = NoteSummaryCache()

    struct Entry {
        let plain: String
        let attributed: AttributedString
    }

    private final class Box: NSObject {
        let entry: Entry
        init(_ entry: Entry) {
            self.entry = entry
        }
    }

    private let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 1000
        return cache
    }()

    func entry(
        noteKey: String,
        modifiedAt: Date,
        contentLength: Int,
        content: () -> String
    ) -> Entry {
        let cacheKey = "\(noteKey)|\(modifiedAt.timeIntervalSinceReferenceDate.bitPattern)|\(contentLength)" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached.entry
        }

        let plain = NoteSummaryFormatter.extractPlainSummary(from: content())
        let attributed = NoteSummaryFormatter.makeAttributedSummary(from: plain)
        let entry = Entry(plain: plain, attributed: attributed)
        cache.setObject(Box(entry), forKey: cacheKey)
        return entry
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}
