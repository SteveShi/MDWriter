//
//  MenuCommands.swift
//  MDWriter
//
//  Menu bar commands for MDWriter.
//

import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Focused Values
struct SelectedNoteKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var hasSelectedNote: Bool? {
        get { self[SelectedNoteKey.self] }
        set { self[SelectedNoteKey.self] = newValue }
    }
}

// MARK: - App Commands (Settings)
struct AppCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appSettings) {
            Button(LocalizedStringKey("Settings...")) {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
            .keyboardShortcut(",", modifiers: .command)
        }
    }
}

// MARK: - File Commands
struct FileCommands: Commands {
    @FocusedValue(\.hasSelectedNote) var hasSelectedNote: Bool?

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            // MARK: 1. Create — New Sheet / New Group / Quick Entry
            Button(LocalizedStringKey("New Sheet")) {
                NotificationCenter.default.post(name: .newNote, object: nil)
            }
            .keyboardShortcut("n", modifiers: .command)

            Button(LocalizedStringKey("New Group")) {
                NotificationCenter.default.post(name: .newFolder, object: nil)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button(LocalizedStringKey("Quick Entry")) {
                QuickEntryManager.shared.togglePopover()
            }
            .keyboardShortcut("n", modifiers: [.option, .shift])

            Divider()

            // MARK: 2. Versions (local snapshots of the selected document)
            Menu(LocalizedStringKey("Versions")) {
                Button(LocalizedStringKey("Save Version")) {
                    NotificationCenter.default.post(name: .createSnapshot, object: nil)
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(hasSelectedNote != true)

                Button(LocalizedStringKey("Browse Versions...")) {
                    NotificationCenter.default.post(name: .showSnapshotBrowser, object: nil)
                }
                .disabled(hasSelectedNote != true)
            }

            Divider()

            // MARK: 3. Import — ⌥⇧⌘I (keeps ⇧⌘I free for Format → Insert Image)
            Button(LocalizedStringKey("Import Files...")) {
                NotificationCenter.default.post(name: .importNote, object: nil)
            }
            .keyboardShortcut("i", modifiers: [.command, .option, .shift])

            // MARK: 4. Export — documents, groups and the whole library
            Menu(LocalizedStringKey("Export")) {
                Button(LocalizedStringKey("Export Preview (PDF / HTML / Image)...")) {
                    NotificationCenter.default.post(name: .exportPreview, object: nil)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(hasSelectedNote != true)

                Button(LocalizedStringKey("Export as Markdown...")) {
                    NotificationCenter.default.post(name: .exportMarkdown, object: nil)
                }
                .disabled(hasSelectedNote != true)

                Button(LocalizedStringKey("Export as Markdown with Images...")) {
                    NotificationCenter.default.post(name: .exportMarkdownWithImages, object: nil)
                }
                .disabled(hasSelectedNote != true)

                Button(LocalizedStringKey("Export as Rich Text (Word)...")) {
                    NotificationCenter.default.post(name: .exportRTF, object: nil)
                }
                .disabled(hasSelectedNote != true)

                Divider()

                Button(LocalizedStringKey("Export Current Group as Book (.md)...")) {
                    NotificationCenter.default.post(name: .exportGroupAsBook, object: nil)
                }

                Button(LocalizedStringKey("Export Library as Markdown Folder...")) {
                    NotificationCenter.default.post(name: .exportLibraryAsMarkdown, object: nil)
                }
            }

            Divider()

            // MARK: 5. Library Backup / Restore (unified BackupCoordinatorSheet)
            Menu(LocalizedStringKey("Library Backup")) {
                Button(LocalizedStringKey("Create Backup (.mdwbk)...")) {
                    NotificationCenter.default.post(name: .backupLibrary, object: nil)
                }

                Button(LocalizedStringKey("Restore Backup (.mdwbk)...")) {
                    NotificationCenter.default.post(name: .restoreLibrary, object: nil)
                }
            }

            Divider()

            // MARK: 6. Sync
            Button(LocalizedStringKey("Sync Now")) {
                NotificationCenter.default.post(name: .syncNow, object: nil)
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
        }

        CommandGroup(after: .importExport) {
            Button(LocalizedStringKey("Print...")) {
                NotificationCenter.default.post(name: .printDocument, object: nil)
            }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(hasSelectedNote != true)
        }
    }
}

// MARK: - Edit Commands (Find/Replace)
struct EditCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()

            Button(LocalizedStringKey("Open Quickly...")) {
                NotificationCenter.default.post(name: .showQuickOpen, object: nil)
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Button(LocalizedStringKey("Find...")) {
                NotificationCenter.default.post(name: .showFind, object: nil)
            }
            .keyboardShortcut("f", modifiers: .command)

            Button(LocalizedStringKey("Find & Replace...")) {
                NotificationCenter.default.post(name: .showFindReplace, object: nil)
            }
            .keyboardShortcut("f", modifiers: [.command, .option])

            Button(LocalizedStringKey("Find Next")) {
                NotificationCenter.default.post(name: .findNext, object: nil)
            }
            .keyboardShortcut("g", modifiers: .command)

            Button(LocalizedStringKey("Find Previous")) {
                NotificationCenter.default.post(name: .findPrevious, object: nil)
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
        }
    }
}

// MARK: - View Commands
struct ViewCommands: Commands {
    @Binding var showLibrary: Bool
    @Binding var showDashboard: Bool
    @Binding var showOutline: Bool
    @Binding var textZoom: CGFloat

    @Binding var currentTheme: AppTheme

    var body: some Commands {
        CommandGroup(replacing: .sidebar) {
            Button(
                showLibrary
                    ? LocalizedStringKey("Hide Library") : LocalizedStringKey("Show Library")
            ) {
                withAnimation { showLibrary.toggle() }
            }
            .keyboardShortcut("1", modifiers: .command)

            Button(
                showDashboard
                    ? LocalizedStringKey("Hide Dashboard") : LocalizedStringKey("Show Dashboard")
            ) {
                withAnimation { showDashboard.toggle() }
            }
            .keyboardShortcut("4", modifiers: .command)

            Divider()

            Button(
                showOutline
                    ? LocalizedStringKey("Hide Outline") : LocalizedStringKey("Show Outline")
            ) {
                withAnimation { showOutline.toggle() }
            }
            .keyboardShortcut("o", modifiers: [.command, .option])

            Button(LocalizedStringKey("AI Chat")) {
                NotificationCenter.default.post(name: .toggleAIChat, object: nil)
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])

            Button(LocalizedStringKey("Inline AI Assistant")) {
                NotificationCenter.default.post(name: .toggleInlineAI, object: nil)
            }
            .keyboardShortcut("k", modifiers: .command)

            Divider()

            Button(LocalizedStringKey("Show All Markup")) {
                NotificationCenter.default.post(name: .showAllMarkup, object: nil)
            }
            .keyboardShortcut("\\", modifiers: .command)
        }

        CommandGroup(replacing: .toolbar) {
            Menu(LocalizedStringKey("Theme")) {
                Button(action: { currentTheme = .system }) {
                    Label(LocalizedStringKey("System"), systemImage: "circle.lefthalf.filled")
                }
                Button(action: { currentTheme = .light }) {
                    Label(LocalizedStringKey("Light"), systemImage: "sun.max")
                }
                Button(action: { currentTheme = .dark }) {
                    Label(LocalizedStringKey("Dark"), systemImage: "moon")
                }
            }

            Menu(LocalizedStringKey("Focus Mode")) {
                Button(LocalizedStringKey("Off")) {
                    EditorSettings.shared.focusMode = .off
                }
                Button(LocalizedStringKey("Sentence")) {
                    EditorSettings.shared.focusMode = .sentence
                }
                Button(LocalizedStringKey("Paragraph")) {
                    EditorSettings.shared.focusMode = .paragraph
                }
            }
        }

        CommandGroup(after: .toolbar) {
            Divider()

            Button(LocalizedStringKey("Zoom In")) {
                textZoom = min(textZoom + 0.1, 2.0)
            }
            .keyboardShortcut("+", modifiers: .command)

            Button(LocalizedStringKey("Zoom Out")) {
                textZoom = max(textZoom - 0.1, 0.5)
            }
            .keyboardShortcut("-", modifiers: .command)

            Button(LocalizedStringKey("Actual Size")) {
                textZoom = 1.0
            }
            .keyboardShortcut("0", modifiers: .command)
        }
    }
}

// MARK: - Format Commands
struct FormatCommands: Commands {
    var body: some Commands {
        CommandMenu(LocalizedStringKey("Format")) {
            // Headings
            Menu(LocalizedStringKey("Heading")) {
                Button(LocalizedStringKey("Heading 1")) {
                    NotificationCenter.default.post(name: .formatHeading, object: 1)
                }
                .keyboardShortcut("1", modifiers: [.command, .control])

                Button(LocalizedStringKey("Heading 2")) {
                    NotificationCenter.default.post(name: .formatHeading, object: 2)
                }
                .keyboardShortcut("2", modifiers: [.command, .control])

                Button(LocalizedStringKey("Heading 3")) {
                    NotificationCenter.default.post(name: .formatHeading, object: 3)
                }
                .keyboardShortcut("3", modifiers: [.command, .control])

                Button(LocalizedStringKey("Heading 4")) {
                    NotificationCenter.default.post(name: .formatHeading, object: 4)
                }
                .keyboardShortcut("4", modifiers: [.command, .control])
            }

            Divider()

            // Text Styling
            Button(LocalizedStringKey("Bold")) {
                NotificationCenter.default.post(name: .formatBold, object: nil)
            }
            .keyboardShortcut("b", modifiers: .command)

            Button(LocalizedStringKey("Italic")) {
                NotificationCenter.default.post(name: .formatItalic, object: nil)
            }
            .keyboardShortcut("i", modifiers: .command)

            Button(LocalizedStringKey("Strikethrough")) {
                NotificationCenter.default.post(name: .formatStrikethrough, object: nil)
            }
            .keyboardShortcut("u", modifiers: [.command, .control])

            Button(LocalizedStringKey("Highlight")) {
                NotificationCenter.default.post(name: .formatHighlight, object: nil)
            }
            .keyboardShortcut("h", modifiers: [.command, .control])

            Divider()

            // Lists
            Menu(LocalizedStringKey("List")) {
                Button(LocalizedStringKey("Bulleted List")) {
                    NotificationCenter.default.post(name: .formatBulletList, object: nil)
                }
                .keyboardShortcut("l", modifiers: .command)

                Button(LocalizedStringKey("Numbered List")) {
                    NotificationCenter.default.post(name: .formatNumberedList, object: nil)
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button(LocalizedStringKey("Task List")) {
                    NotificationCenter.default.post(name: .formatTaskList, object: nil)
                }
                .keyboardShortcut("l", modifiers: [.command, .option])
            }

            Divider()

            // Block Elements
            Button(LocalizedStringKey("Blockquote")) {
                NotificationCenter.default.post(name: .formatBlockquote, object: nil)
            }
            .keyboardShortcut("'", modifiers: .command)

            Button(LocalizedStringKey("Code Block")) {
                NotificationCenter.default.post(name: .formatCodeBlock, object: nil)
            }
            .keyboardShortcut("k", modifiers: .command)

            Button(LocalizedStringKey("Inline Code")) {
                NotificationCenter.default.post(name: .formatInlineCode, object: nil)
            }
            .keyboardShortcut("k", modifiers: [.command, .shift])

            Divider()

            // Links, Math & Media
            Button(LocalizedStringKey("Link...")) {
                NotificationCenter.default.post(name: .insertLink, object: nil)
            }
            .keyboardShortcut("k", modifiers: [.command, .option])

            Button(LocalizedStringKey("Image...")) {
                NotificationCenter.default.post(name: .insertImage, object: nil)
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])

            Button(LocalizedStringKey("Inline Math")) {
                NotificationCenter.default.post(name: .insertInlineMath, object: nil)
            }
            .keyboardShortcut("m", modifiers: [.command, .control])

            Button(LocalizedStringKey("Display Math")) {
                NotificationCenter.default.post(name: .insertDisplayMath, object: nil)
            }
            .keyboardShortcut("m", modifiers: [.command, .control, .shift])

            Button(LocalizedStringKey("Edit Link or Formula")) {
                NotificationCenter.default.post(name: .editEntityAtCaret, object: nil)
            }
            .keyboardShortcut("e", modifiers: .command)

            Divider()

            Button(LocalizedStringKey("Move Paragraph Up")) {
                NotificationCenter.default.post(name: .moveParagraphUp, object: nil)
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])

            Button(LocalizedStringKey("Move Paragraph Down")) {
                NotificationCenter.default.post(name: .moveParagraphDown, object: nil)
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])

            Divider()

            Button(LocalizedStringKey("Horizontal Rule")) {
                NotificationCenter.default.post(name: .insertHorizontalRule, object: nil)
            }
            .keyboardShortcut("-", modifiers: [.command, .shift])
        }
    }
}

// MARK: - Help Commands
struct HelpCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button(LocalizedStringKey("MDWriter Help")) {
                if let url = URL(string: "https://github.com/SteveShi/MDWriter") {
                    NSWorkspace.shared.open(url)
                }
            }

            Button(LocalizedStringKey("Keyboard Shortcuts")) {
                NotificationCenter.default.post(name: .showKeyboardShortcuts, object: nil)
            }
            .keyboardShortcut("/", modifiers: .command)

            Divider()

            Button(LocalizedStringKey("What's New")) {
                NotificationCenter.default.post(name: .showWhatsNew, object: nil)
            }
        }
    }
}

// MARK: - Notification Names
extension Notification.Name {
    // Edit
    static let showQuickOpen = Notification.Name("showQuickOpen")
    static let showFind = Notification.Name("showFind")
    static let showFindReplace = Notification.Name("showFindReplace")
    static let findNext = Notification.Name("findNext")
    static let findPrevious = Notification.Name("findPrevious")

    // Format - Headings
    static let formatHeading = Notification.Name("formatHeading")

    // Format - Text
    static let formatBold = Notification.Name("formatBold")
    static let formatItalic = Notification.Name("formatItalic")
    static let formatStrikethrough = Notification.Name("formatStrikethrough")
    static let formatHighlight = Notification.Name("formatHighlight")

    // Format - Lists
    static let formatBulletList = Notification.Name("formatBulletList")
    static let formatNumberedList = Notification.Name("formatNumberedList")
    static let formatTaskList = Notification.Name("formatTaskList")

    // Format - Blocks
    static let formatBlockquote = Notification.Name("formatBlockquote")
    static let formatCodeBlock = Notification.Name("formatCodeBlock")
    static let formatInlineCode = Notification.Name("formatInlineCode")

    // Insert
    static let insertLink = Notification.Name("insertLink")
    static let insertImage = Notification.Name("insertImage")
    static let insertHorizontalRule = Notification.Name("insertHorizontalRule")
    static let insertInlineMath = Notification.Name("insertInlineMath")
    static let insertDisplayMath = Notification.Name("insertDisplayMath")
    static let editEntityAtCaret = Notification.Name("editEntityAtCaret")
    static let moveParagraphUp = Notification.Name("moveParagraphUp")
    static let moveParagraphDown = Notification.Name("moveParagraphDown")
    static let showAllMarkup = Notification.Name("showAllMarkup")

    // Other
    static let printDocument = Notification.Name("printDocument")
    static let showKeyboardShortcuts = Notification.Name("showKeyboardShortcuts")
    static let showWhatsNew = Notification.Name("showWhatsNew")
    static let toggleAIChat = Notification.Name("toggleAIChat")
    static let toggleInlineAI = Notification.Name("toggleInlineAI")

    // File
    static let newNote = Notification.Name("newNote")
    static let newFolder = Notification.Name("newFolder")
    static let importNote = Notification.Name("importNote")
    static let createSnapshot = Notification.Name("createSnapshot")
    static let showSnapshotBrowser = Notification.Name("showSnapshotBrowser")
    static let backupLibrary = Notification.Name("backupLibrary")
    static let restoreLibrary = Notification.Name("restoreLibrary")

    // Export
    static let exportPreview = Notification.Name("exportPreview")
    static let exportMarkdown = Notification.Name("exportMarkdown")
    static let exportMarkdownWithImages = Notification.Name("exportMarkdownWithImages")
    static let exportRTF = Notification.Name("exportRTF")
    static let exportGroupAsBook = Notification.Name("exportGroupAsBook")
    static let exportLibraryAsMarkdown = Notification.Name("exportLibraryAsMarkdown")

    // Sync
    static let syncNow = Notification.Name("syncNow")
    static let openDataSyncSettings = Notification.Name("openDataSyncSettings")
}
