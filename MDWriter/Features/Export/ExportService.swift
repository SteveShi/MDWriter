import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import WebKit

@MainActor
class ExportService: NSObject {
    static let shared = ExportService()
    private let renderer = MDWMarkdownRenderer()

    /// Markdown 导出时图片子目录名称。
    nonisolated static let imagesFolderName = "images"

    private var savedTheme: MarkdownTheme {
        MarkdownTheme.fromStorage(UserDefaults.standard.string(forKey: "markdownTheme"))
    }

    private var savedExportStyle: ExportStyle {
        let raw = UserDefaults.standard.string(forKey: "exportStyle")
        return raw.flatMap(ExportStyle.init(rawValue:)) ?? .swiss
    }

    private var savedPaperSize: ExportPaperSize {
        let raw = UserDefaults.standard.string(forKey: "exportPaperSize")
        return raw.flatMap(ExportPaperSize.init(rawValue:)) ?? .a4
    }

    /// 本地图片目录（沙盒 `Documents/Images`），作为 WKWebView 加载 HTML 的 baseURL，
    /// 保证 `![](filename)` 相对引用的图片能在 PDF / 长图 / 打印中正确解析。
    nonisolated static var imagesBaseURL: URL? {
        guard let directory = ImageManager.shared.imagesDirectoryURL else { return nil }
        return directory.hasDirectoryPath
            ? directory
            : URL(fileURLWithPath: directory.path, isDirectory: true)
    }

    func export(
        text: String,
        to url: URL,
        format: UTType,
        style: ExportStyle? = nil,
        paperSize: ExportPaperSize? = nil
    ) throws {
        if format.conforms(to: .plainText) || format == .markdownDocument {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return
        }

        let theme = savedTheme
        let resolvedStyle = style ?? savedExportStyle
        let resolvedPaper = paperSize ?? savedPaperSize

        switch format {
        case .pdf:
            createPDF(from: text, style: resolvedStyle, theme: theme, paperSize: resolvedPaper) { result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let data):
                        do {
                            try data.write(to: url)
                        } catch {
                            print("PDF Write Error: \(error)")
                        }
                    case .failure(let error):
                        print("PDF Creation Error: \(error)")
                    }
                }
            }
        case .html:
            let html = renderHTML(from: text, style: resolvedStyle, theme: theme, paperSize: resolvedPaper)
            try html.write(to: url, atomically: true, encoding: .utf8)
        case .rtf, .rtfd:
            try createRTF(from: text, to: url, style: resolvedStyle, theme: theme)
        default:
            break
        }
    }

    func renderHTML(
        from markdown: String,
        style: ExportStyle? = nil,
        theme: MarkdownTheme? = nil,
        paperSize: ExportPaperSize? = nil
    ) -> String {
        renderer.renderHTML(
            from: markdown,
            style: style ?? savedExportStyle,
            theme: theme ?? savedTheme,
            paperSize: paperSize ?? savedPaperSize
        )
    }

    func renderCardHTML(
        from markdown: String,
        title: String,
        style: ExportStyle? = nil,
        theme: MarkdownTheme? = nil
    ) -> String {
        renderer.renderCardHTML(
            from: markdown,
            title: title,
            style: style ?? savedExportStyle,
            theme: theme ?? savedTheme
        )
    }

    // MARK: - Paginated Vector PDF Generation (NSPrintOperation on WKWebView)

    func createPDF(
        from text: String,
        style: ExportStyle? = nil,
        theme: MarkdownTheme? = nil,
        paperSize: ExportPaperSize? = nil,
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        let resolvedStyle = style ?? savedExportStyle
        let resolvedTheme = theme ?? savedTheme
        let resolvedPaper = paperSize ?? savedPaperSize
        let html = renderer.renderHTML(
            from: text,
            style: resolvedStyle,
            theme: resolvedTheme,
            paperSize: resolvedPaper
        )
        let generator = PaginatedPDFGenerator()
        generator.generate(html: html, paperSize: resolvedPaper, completion: completion)
    }

    func createPDFAsync(
        from text: String,
        style: ExportStyle? = nil,
        theme: MarkdownTheme? = nil,
        paperSize: ExportPaperSize? = nil
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            createPDF(from: text, style: style, theme: theme, paperSize: paperSize) { result in
                switch result {
                case .success(let data):
                    continuation.resume(returning: data)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Image Generation (Social Card)

    func createImage(
        from text: String,
        title: String,
        style: ExportStyle? = nil,
        theme: MarkdownTheme? = nil,
        completion: @escaping (Result<NSImage, Error>) -> Void
    ) {
        let html = renderCardHTML(from: text, title: title, style: style, theme: theme)
        let generator = ImageGenerator()
        generator.generate(html: html, completion: completion)
    }

    func createImageAsync(
        from text: String,
        title: String,
        style: ExportStyle? = nil,
        theme: MarkdownTheme? = nil
    ) async throws -> NSImage {
        try await withCheckedThrowingContinuation { continuation in
            createImage(from: text, title: title, style: style, theme: theme) { result in
                switch result {
                case .success(let image):
                    continuation.resume(returning: image)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Native Printing

    /// 渲染 Markdown 为 HTML，加载到离屏 `WKWebView`，待字体与图片就绪后弹出原生打印面板。
    func printDocument(text: String, title: String) {
        let html = renderer.renderHTML(
            from: text,
            style: savedExportStyle,
            theme: savedTheme,
            paperSize: savedPaperSize
        )
        let coordinator = DocumentPrintCoordinator()
        coordinator.start(html: html, baseURL: Self.imagesBaseURL, title: title)
    }

    // MARK: - RTF Generation

    private func createRTF(from text: String, to url: URL, style: ExportStyle, theme: MarkdownTheme) throws {
        let html = renderer.renderHTML(
            from: text,
            style: style,
            theme: theme,
            paperSize: savedPaperSize,
            includeScripts: false
        )
        guard let data = html.data(using: .utf8) else {
            throw NSError(
                domain: "ExportService", code: 400,
                userInfo: [NSLocalizedDescriptionKey: "Failed to encode HTML for RTF export"]
            )
        }

        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue,
        ]
        let attributedString = try NSAttributedString(data: data, options: options, documentAttributes: nil)
        let rtfData = try attributedString.data(
            from: NSRange(location: 0, length: attributedString.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        try rtfData.write(to: url, options: .atomic)
    }

    // MARK: - Combined Book Mode Assembly

    func assembleBookMarkdown(notes: [Note], bookTitle: String) -> String {
        let sortedNotes = notes.sorted { n1, n2 in
            if n1.order != n2.order { return n1.order < n2.order }
            return n1.createdAt < n2.createdAt
        }

        let mainTitle = bookTitle.isEmpty ? String(localized: "Compiled Book") : bookTitle
        var sb = "# \(mainTitle)\n\n"
        sb += "> \(String(localized: "Generated with MDWriter Book Mode")) · \(sortedNotes.count) \(String(localized: "chapters"))\n\n"
        sb += "## \(String(localized: "Table of Contents"))\n\n"

        for (idx, note) in sortedNotes.enumerated() {
            let title = note.title.isEmpty ? "\(String(localized: "Chapter")) \(idx + 1)" : note.title
            sb += "\(idx + 1). [\(title)](#chapter-\(idx + 1))\n"
        }
        sb += "\n---\n\n"

        for (idx, note) in sortedNotes.enumerated() {
            let title = note.title.isEmpty ? "\(String(localized: "Chapter")) \(idx + 1)" : note.title
            sb += "<a name=\"chapter-\(idx + 1)\"></a>\n\n"
            sb += "## \(idx + 1). \(title)\n\n"
            sb += note.content.trimmingCharacters(in: .whitespacesAndNewlines)
            sb += "\n\n---\n\n"
        }

        return sb
    }

    // MARK: - Universal Document Export Helper

    func exportDocument(
        text: String,
        title: String,
        formatString: String,
        destinationPath: String? = nil
    ) async throws -> String {
        let fmt = formatString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let theme = savedTheme
        let style = savedExportStyle
        let paper = savedPaperSize

        let sanitizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Untitled"
            : title.replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")

        let ext: String
        switch fmt {
        case "pdf": ext = "pdf"
        case "html": ext = "html"
        case "rtf": ext = "rtf"
        case "image", "png", "card": ext = "png"
        default: ext = "md"
        }

        let targetURL: URL
        if let dest = destinationPath?.trimmingCharacters(in: .whitespacesAndNewlines), !dest.isEmpty {
            let expanded = (dest as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                targetURL = URL(fileURLWithPath: expanded).appendingPathComponent("\(sanitizedTitle).\(ext)")
            } else {
                targetURL = URL(fileURLWithPath: expanded)
            }
        } else {
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
            targetURL = downloads.appendingPathComponent("\(sanitizedTitle).\(ext)")
        }

        switch fmt {
        case "pdf":
            let pdfData = try await createPDFAsync(from: text, style: style, theme: theme, paperSize: paper)
            try pdfData.write(to: targetURL, options: .atomic)
        case "html":
            let html = renderHTML(from: text, style: style, theme: theme, paperSize: paper)
            try html.write(to: targetURL, atomically: true, encoding: .utf8)
        case "rtf":
            try createRTF(from: text, to: targetURL, style: style, theme: theme)
        case "image", "png", "card":
            let image = try await createImageAsync(from: text, title: title, style: style, theme: theme)
            guard let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let pngData = bitmap.representation(using: .png, properties: [:])
            else {
                throw NSError(
                    domain: "ExportService", code: 500,
                    userInfo: [NSLocalizedDescriptionKey: "Failed to convert image to PNG"]
                )
            }
            try pngData.write(to: targetURL, options: .atomic)
        default:
            try text.write(to: targetURL, atomically: true, encoding: .utf8)
        }

        return "Successfully exported document '\(title)' as \(ext.uppercased()) to: \(targetURL.path)"
    }

    // MARK: - Markdown + Images Export (Single Note / Folder Tree / Full Library)

    /// 导出单篇笔记为 Markdown，并把正文引用的本地图片拷贝到 `directoryURL/images/`，
    /// 同时把 `![](filename)` 改写为 `![](images/filename)`（不改动 `note.content`）。
    @MainActor
    func exportNoteWithImages(note: Note, to directoryURL: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let exporter = MarkdownTreeExporter(
            imagesDirectory: directoryURL.appendingPathComponent(Self.imagesFolderName, isDirectory: true)
        )
        try exporter.writeNote(note, into: directoryURL, depth: 0, skipTrashed: false)
    }

    /// 递归导出一个分组（及其子分组）为目录树，跳过回收站笔记。
    /// 结构：`directoryURL/<分组名>/**.md`，图片统一落在 `<root>/images/` 并按层级改写相对路径。
    /// - Returns: 导出的笔记数量。
    @MainActor
    @discardableResult
    func exportFolderAsMarkdownTree(folder: Folder, to directoryURL: URL) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let folderName = Self.sanitizedFilename(folder.name, fallback: String(localized: "Group"))
        let rootDirectory = directoryURL.appendingPathComponent(folderName, isDirectory: true)
        try fm.createDirectory(at: rootDirectory, withIntermediateDirectories: true)

        let exporter = MarkdownTreeExporter(
            imagesDirectory: rootDirectory.appendingPathComponent(Self.imagesFolderName, isDirectory: true)
        )
        try exporter.writeNotes(folder.notes, into: rootDirectory, depth: 0)
        try exporter.writeSubfolders(folder.subfolders, into: rootDirectory, depth: 1)

        return exporter.exportedNoteCount
    }

    /// 导出整个内部库（跳过回收站与外部挂载笔记）为 Markdown 目录树。
    /// 结构：根笔记落在 `directoryURL/*.md`，根分组落在 `directoryURL/<分组名>/**.md`，
    /// 图片统一落在 `directoryURL/images/`。
    /// - Returns: 导出的笔记数量。
    @MainActor
    @discardableResult
    func exportLibraryAsMarkdownTree(context: ModelContext, to directoryURL: URL) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let exporter = MarkdownTreeExporter(
            imagesDirectory: directoryURL.appendingPathComponent(Self.imagesFolderName, isDirectory: true)
        )

        // 1. 根目录笔记（非回收站、非外部挂载）
        let noteDescriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.folder == nil })
        let rootNotes = try context.fetch(noteDescriptor)
            .filter { !$0.isTrashed && $0.externalFilePath == nil }
            .sorted { ($0.order, $0.createdAt) < ($1.order, $1.createdAt) }
        try exporter.writeNotes(rootNotes, into: directoryURL, depth: 0)

        // 2. 根分组及其子分组
        let folderDescriptor = FetchDescriptor<Folder>(predicate: #Predicate { $0.parent == nil })
        let rootFolders = try context.fetch(folderDescriptor)
            .sorted { ($0.createdAt, $0.name) < ($1.createdAt, $1.name) }
        try exporter.writeSubfolders(rootFolders, into: directoryURL, depth: 1)

        return exporter.exportedNoteCount
    }

    // MARK: - Filename Sanitizing

    /// 将任意标题转换为安全的文件名 / 目录名（去除路径分隔符、控制字符与隐藏文件前缀）。
    func sanitizeFilename(_ raw: String, fallback: String = "Untitled") -> String {
        Self.sanitizedFilename(raw, fallback: fallback)
    }

    nonisolated static func sanitizedFilename(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }

        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
            .union(.newlines)
            .union(.controlCharacters)

        var cleaned = trimmed
            .components(separatedBy: illegal)
            .joined(separator: "-")

        // 合并连续空白，避免生成难以阅读的名字
        while cleaned.contains("--") {
            cleaned = cleaned.replacingOccurrences(of: "--", with: "-")
        }

        // 去除隐藏文件前缀与结尾点号
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix(".") {
            cleaned.removeLast()
        }

        // 限制长度，避免超出文件系统单分量上限
        if cleaned.count > 120 {
            cleaned = String(cleaned.prefix(120))
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        return cleaned.isEmpty ? fallback : cleaned
    }
}

// MARK: - Export Name Allocator (重名自动追加 -2 / -3)

/// 同一次导出内为同名笔记 / 目录分配唯一名称（大小写不敏感去重）。
private struct ExportNameAllocator {
    private var used: [String: Set<String>] = [:]

    mutating func allocate(
        directoryPath: String,
        baseName: String,
        fileExtension: String?
    ) -> String {
        let key = directoryPath.lowercased()
        var taken = used[key] ?? []
        let suffix = fileExtension.map { "." + $0 } ?? ""
        let comparableExtension = suffix.lowercased()

        var candidate = baseName
        var index = 2
        while taken.contains(candidate.lowercased() + comparableExtension) {
            candidate = "\(baseName)-\(index)"
            index += 1
        }
        taken.insert(candidate.lowercased() + comparableExtension)
        used[key] = taken
        return candidate + suffix
    }
}

// MARK: - Markdown Tree Exporter

/// 将笔记写为 Markdown 文件并同步拷贝其引用的本地图片。
@MainActor
private final class MarkdownTreeExporter {
    private let fileManager = FileManager.default
    private let imagesDirectory: URL
    private var allocator = ExportNameAllocator()
    private(set) var exportedNoteCount = 0

    init(imagesDirectory: URL) {
        self.imagesDirectory = imagesDirectory
    }

    // MARK: Notes

    func writeNotes(_ notes: [Note], into directory: URL, depth: Int) throws {
        let sorted = notes
            .filter { !$0.isTrashed && $0.externalFilePath == nil }
            .sorted { ($0.order, $0.createdAt) < ($1.order, $1.createdAt) }
        for note in sorted {
            try writeNote(note, into: directory, depth: depth, skipTrashed: true)
        }
    }

    func writeNote(_ note: Note, into directory: URL, depth: Int, skipTrashed: Bool = true) throws {
        if skipTrashed, note.isTrashed { return }

        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        var markdown = note.content
        let filenames = ImageManager.shared.referencedImageFilenames(in: markdown)
        if !filenames.isEmpty {
            try copyImages(named: filenames)
            markdown = rewriteImageReferences(in: markdown, depth: depth, filenames: filenames)
        }

        let baseName = ExportService.sanitizedFilename(
            note.title,
            fallback: String(localized: "Untitled")
        )
        let filename = allocator.allocate(
            directoryPath: directory.path,
            baseName: baseName,
            fileExtension: "md"
        )
        let destination = directory.appendingPathComponent(filename)
        try markdown.write(to: destination, atomically: true, encoding: .utf8)
        exportedNoteCount += 1
    }

    // MARK: Folders

    func writeSubfolders(_ folders: [Folder], into directory: URL, depth: Int) throws {
        let sorted = folders.sorted { ($0.createdAt, $0.name) < ($1.createdAt, $1.name) }
        for folder in sorted {
            try writeFolderTree(folder, into: directory, depth: depth)
        }
    }

    private func writeFolderTree(_ folder: Folder, into directory: URL, depth: Int) throws {
        let folderName = allocator.allocate(
            directoryPath: directory.path,
            baseName: ExportService.sanitizedFilename(folder.name, fallback: String(localized: "Group")),
            fileExtension: nil
        )
        let folderDirectory = directory.appendingPathComponent(folderName, isDirectory: true)
        try fileManager.createDirectory(at: folderDirectory, withIntermediateDirectories: true)

        try writeNotes(folder.notes, into: folderDirectory, depth: depth)
        try writeSubfolders(folder.subfolders, into: folderDirectory, depth: depth + 1)
    }

    // MARK: Images

    private func copyImages(named filenames: Set<String>) throws {
        try fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)

        for filename in filenames.sorted() {
            let destination = imagesDirectory.appendingPathComponent(filename)
            if fileManager.fileExists(atPath: destination.path) { continue }
            guard let data = ImageManager.shared.readImageData(named: filename) else { continue }
            try data.write(to: destination, options: .atomic)
        }
    }

    /// `depth` 为笔记相对导出根目录的层级：0 → `images/x.png`，1 → `../images/x.png`。
    private func relativeImagesPath(depth: Int) -> String {
        depth <= 0
            ? ExportService.imagesFolderName
            : String(repeating: "../", count: depth) + ExportService.imagesFolderName
    }

    private func rewriteImageReferences(
        in markdown: String,
        depth: Int,
        filenames: Set<String>
    ) -> String {
        let relative = relativeImagesPath(depth: depth)
        var result = markdown

        // 1. ![alt](target "optional title")
        if let mdRegex = try? NSRegularExpression(pattern: #"(!\[[^\]]*\]\()([^)]*)(\))"#) {
            result = replaceTargets(in: result, regex: mdRegex, filenames: filenames, relative: relative)
        }
        // 2. <img ... src="target">
        if let htmlRegex = try? NSRegularExpression(
            pattern: #"(<img\b[^>]*\bsrc\s*=\s*[\"'])([^\"']+)([\"'])"#,
            options: [.caseInsensitive]
        ) {
            result = replaceTargets(in: result, regex: htmlRegex, filenames: filenames, relative: relative)
        }

        return result
    }

    private func replaceTargets(
        in text: String,
        regex: NSRegularExpression,
        filenames: Set<String>,
        relative: String
    ) -> String {
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        var output = text
        // 逆序遍历，保证较早的 range 在被替换后依然有效
        for match in matches.reversed() where match.numberOfRanges >= 3 {
            let prefix = ns.substring(with: match.range(at: 1))
            let rawTarget = ns.substring(with: match.range(at: 2))
            let suffix = ns.substring(with: match.range(at: 3))

            guard let newTarget = rewrittenTarget(rawTarget, filenames: filenames, relative: relative) else {
                continue
            }
            if let replaceRange = Range(match.range, in: output) {
                output.replaceSubrange(replaceRange, with: prefix + newTarget + suffix)
            }
        }
        return output
    }

    private func rewrittenTarget(
        _ rawTarget: String,
        filenames: Set<String>,
        relative: String
    ) -> String? {
        var target = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }

        // 保留 Markdown 可选标题：![alt](path "title")
        var titleSuffix = ""
        if let spaceIndex = target.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == "\n" }) {
            titleSuffix = " " + String(target[spaceIndex...]).trimmingCharacters(in: .whitespacesAndNewlines)
            target = String(target[target.startIndex..<spaceIndex])
        }

        // 保留尖括号包裹：![](<path>)
        var wrapped = false
        if target.hasPrefix("<") && target.hasSuffix(">") {
            target = String(target.dropFirst().dropLast())
            wrapped = true
        }

        let decoded = target.removingPercentEncoding ?? target
        guard !decoded.contains("..") else { return nil }
        let lowered = decoded.lowercased()
        guard !lowered.hasPrefix("http://"), !lowered.hasPrefix("https://"), !lowered.hasPrefix("data:") else {
            return nil
        }

        let filename = (decoded as NSString).lastPathComponent
        guard filenames.contains(filename) else { return nil }

        let newPath = relative + "/" + filename
        guard decoded != newPath else { return nil }
        return (wrapped ? "<\(newPath)>" : newPath) + titleSuffix
    }
}

// MARK: - Native Print Panel Coordinator

/// 承载离屏 `WKWebView` 并弹出原生打印面板；通过 `selfRetain` 保持自身存活直到打印结束。
@MainActor
private final class DocumentPrintCoordinator: NSObject, WKNavigationDelegate {
    private var offscreenWindow: NSWindow?
    private var webView: WKWebView?
    private var selfRetain: DocumentPrintCoordinator?

    func start(html: String, baseURL: URL?, title: String) {
        selfRetain = self

        let pageSize = ExportPaperSize.a4.sizeInPoints
        let rect = NSRect(origin: .zero, size: pageSize)

        let window = NSWindow(
            contentRect: rect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = title
        window.orderOut(nil)

        let config = WKWebViewConfiguration()
        let webView = WKWebView(frame: rect, configuration: config)
        webView.navigationDelegate = self
        window.contentView = webView

        self.offscreenWindow = window
        self.webView = webView
        webView.loadHTMLString(html, baseURL: baseURL)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let readyJS = """
            (async () => {
                if (document.fonts && document.fonts.ready) {
                    await document.fonts.ready;
                }
                const imgs = Array.from(document.images || []);
                await Promise.all(imgs.map(img => img.complete ? Promise.resolve() : new Promise(r => { img.onload = r; img.onerror = r; })));
                return true;
            })();
            """
        webView.evaluateJavaScript(readyJS) { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                self?.presentPrintPanel()
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        print("[ExportService] Print document failed to load: \(error)")
        finish()
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        print("[ExportService] Print document provisional load failed: \(error)")
        finish()
    }

    private func presentPrintPanel() {
        guard let webView = webView else {
            finish()
            return
        }

        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        printInfo.jobDisposition = .spool
        printInfo.horizontalPagination = .automatic
        printInfo.verticalPagination = .automatic

        let printOp = webView.printOperation(with: printInfo)
        printOp.showsPrintPanel = true
        printOp.showsProgressPanel = true

        if let targetWindow = NSApp.keyWindow ?? NSApp.mainWindow {
            printOp.runModal(
                for: targetWindow,
                delegate: self,
                didRun: #selector(printOperationDidRun(_:success:contextInfo:)),
                contextInfo: nil
            )
        } else {
            _ = printOp.run()
            finish()
        }
    }

    @objc private func printOperationDidRun(
        _ printOperation: NSPrintOperation,
        success: Bool,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        if !success {
            print("[ExportService] Print operation was cancelled or failed.")
        }
        finish()
    }

    private func finish() {
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        offscreenWindow?.close()
        offscreenWindow = nil
        selfRetain = nil
    }
}

// MARK: - True Paginated Vector PDF Generator (NSPrintOperation + @page CSS)

@MainActor
private final class PaginatedPDFGenerator: NSObject, WKNavigationDelegate {
    private var offscreenWindow: NSWindow?
    private var webView: WKWebView?
    private var paperSize: ExportPaperSize = .a4
    private var outputURL: URL?
    private var completion: ((Result<Data, Error>) -> Void)?
    private var selfRetain: PaginatedPDFGenerator?

    func generate(
        html: String,
        paperSize: ExportPaperSize,
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        self.paperSize = paperSize
        self.completion = completion
        self.selfRetain = self

        let pagePt = paperSize.sizeInPoints
        let rect = NSRect(origin: .zero, size: pagePt)

        // WKWebView.printOperation 需要宿主窗口上下文以正确触发布局与分页管线
        let window = NSWindow(
            contentRect: rect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.orderOut(nil)

        let config = WKWebViewConfiguration()
        let webView = WKWebView(frame: rect, configuration: config)
        webView.navigationDelegate = self
        window.contentView = webView

        self.offscreenWindow = window
        self.webView = webView
        webView.loadHTMLString(html, baseURL: ExportService.imagesBaseURL)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 等待所有字体和内嵌图片解码完毕，再触发分页打印
        let readyJS = """
            (async () => {
                if (document.fonts && document.fonts.ready) {
                    await document.fonts.ready;
                }
                const imgs = Array.from(document.images || []);
                await Promise.all(imgs.map(img => img.complete ? Promise.resolve() : new Promise(r => { img.onload = r; img.onerror = r; })));
                return true;
            })();
            """
        webView.evaluateJavaScript(readyJS) { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                self?.runPaginatedPrint()
            }
        }
    }

    private func runPaginatedPrint() {
        guard let webView = webView, let window = offscreenWindow else {
            finish(with: .failure(NSError(domain: "ExportService", code: -1, userInfo: [NSLocalizedDescriptionKey: "WebView unavailable"])))
            return
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("MDWriter-Export-\(UUID().uuidString).pdf")
        self.outputURL = tempURL

        let printInfo = NSPrintInfo()
        printInfo.paperSize = paperSize.sizeInPoints
        // 页边距交由 CSS @page 精确控制，避免双层边距叠加导致裁切
        printInfo.topMargin = 0
        printInfo.bottomMargin = 0
        printInfo.leftMargin = 0
        printInfo.rightMargin = 0
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .automatic
        printInfo.isHorizontallyCentered = false
        printInfo.isVerticallyCentered = false
        printInfo.jobDisposition = .save
        printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = tempURL

        let printOp = webView.printOperation(with: printInfo)
        printOp.showsPrintPanel = false
        printOp.showsProgressPanel = false
        printOp.runModal(
            for: window,
            delegate: self,
            didRun: #selector(printOperationDidRun(_:success:contextInfo:)),
            contextInfo: nil
        )
    }

    @objc private func printOperationDidRun(
        _ printOperation: NSPrintOperation,
        success: Bool,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        defer {
            if let url = outputURL {
                try? FileManager.default.removeItem(at: url)
            }
        }

        guard success, let url = outputURL, let data = try? Data(contentsOf: url), !data.isEmpty else {
            // 若打印通道异常，兜底尝试 WKWebView.createPDF
            fallbackCreatePDF()
            return
        }
        finish(with: .success(data))
    }

    private func fallbackCreatePDF() {
        guard let webView = webView else {
            finish(with: .failure(NSError(domain: "ExportService", code: -2, userInfo: [NSLocalizedDescriptionKey: "Failed to generate PDF"])))
            return
        }
        let pdfConfig = WKPDFConfiguration()
        webView.createPDF(configuration: pdfConfig) { [weak self] result in
            self?.finish(with: result)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(error))
    }

    private func finish(with result: Result<Data, Error>) {
        completion?(result)
        webView?.navigationDelegate = nil
        webView = nil
        offscreenWindow?.close()
        offscreenWindow = nil
        outputURL = nil
        completion = nil
        selfRetain = nil
    }
}

// MARK: - Social Card / Image Generator

@MainActor
private final class ImageGenerator: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var completion: ((Result<NSImage, Error>) -> Void)?
    private var selfRetain: ImageGenerator?

    func generate(html: String, completion: @escaping (Result<NSImage, Error>) -> Void) {
        self.completion = completion
        self.selfRetain = self

        let config = WKWebViewConfiguration()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 1000), configuration: config)
        webView.navigationDelegate = self
        self.webView = webView
        webView.loadHTMLString(html, baseURL: ExportService.imagesBaseURL)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let readyJS = """
            (async () => {
                if (document.fonts && document.fonts.ready) { await document.fonts.ready; }
                const imgs = Array.from(document.images || []);
                await Promise.all(imgs.map(img => img.complete ? Promise.resolve() : new Promise(r => { img.onload = r; img.onerror = r; })));
                return document.body.scrollHeight;
            })();
            """
        webView.evaluateJavaScript(readyJS) { [weak self] result, _ in
            guard let self = self, let wv = self.webView else { return }
            let height: CGFloat = (result as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1000
            wv.frame = CGRect(x: 0, y: 0, width: 720, height: max(height + 20, 320))

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                let snapshotConfig = WKSnapshotConfiguration()
                wv.takeSnapshot(with: snapshotConfig) { image, error in
                    if let image = image {
                        self.completion?(.success(image))
                    } else if let error = error {
                        self.completion?(.failure(error))
                    } else {
                        self.completion?(.failure(
                            NSError(
                                domain: "ExportService", code: -1,
                                userInfo: [NSLocalizedDescriptionKey: "Failed to snapshot card image"]
                            )
                        ))
                    }
                    self.cleanup()
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        completion?(.failure(error))
        cleanup()
    }

    private func cleanup() {
        webView?.navigationDelegate = nil
        webView = nil
        completion = nil
        selfRetain = nil
    }
}
