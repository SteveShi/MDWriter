//
//  QuickOpenSearchView.swift
//  MDWriter
//
//  Floating Spotlight-style Quick Open / Library Search panel inspired by Ulysses.
//

import AppKit
import SwiftData
import SwiftUI

enum QuickOpenScope: Equatable {
    case library
    case currentGroup
}

@MainActor
private final class QuickOpenKeyMonitor: ObservableObject {
    private var monitor: Any?
    var handler: ((UInt16, Bool) -> Bool)?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let isCommand = event.modifierFlags.contains(.command)
            let handled = MainActor.assumeIsolated {
                guard let self, let handler = self.handler else { return false }
                return handler(keyCode, isCommand)
            }
            return handled ? nil : event
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

struct QuickOpenSearchView: View {
    let notes: [Note]
    let selectionMode: LibraryView.SelectionMode
    @Binding var isPresented: Bool
    var onOpen: (Note) -> Void
    var onReveal: (Note) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isSearchFocused: Bool
    @StateObject private var keyMonitor = QuickOpenKeyMonitor()

    @State private var query: String = ""
    @State private var selectedNoteID: PersistentIdentifier?
    @State private var hoveredNoteID: PersistentIdentifier?
    @State private var scope: QuickOpenScope = .library

    private var canScopeToCurrentGroup: Bool {
        switch selectionMode {
        case .all, .trash:
            return false
        case .inbox, .folder, .tag, .externalFolder:
            return true
        }
    }

    private var scopeLabel: String {
        if scope == .currentGroup, canScopeToCurrentGroup {
            switch selectionMode {
            case .inbox:
                return String(localized: "Inbox")
            case .folder(let folder):
                return folder.name
            case .tag(let tag):
                return "#\(tag)"
            case .externalFolder(let folder):
                return folder.name
            case .all, .trash:
                return String(localized: "Library")
            }
        }
        return String(localized: "Library")
    }

    private var scopedNotes: [Note] {
        guard scope == .currentGroup, canScopeToCurrentGroup else {
            return notes
        }
        switch selectionMode {
        case .all, .trash:
            return notes
        case .inbox:
            return notes.filter { $0.folder == nil && $0.externalFilePath == nil }
        case .folder(let folder):
            let folderID = folder.persistentModelID
            return notes.filter { note in
                isNote(note, insideFolderID: folderID)
            }
        case .tag(let tag):
            return notes.filter { $0.tags.contains(tag) }
        case .externalFolder(let external):
            let prefix = external.resolveURL()?.path ?? ""
            return notes.filter { note in
                guard let path = note.externalFilePath else { return false }
                return prefix.isEmpty || path.hasPrefix(prefix)
            }
        }
    }

    private var filteredNotes: [Note] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return Array(scopedNotes.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(80))
        }

        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else {
            return Array(scopedNotes.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(80))
        }

        var scored: [(note: Note, score: Int)] = []
        scored.reserveCapacity(scopedNotes.count)

        for note in scopedNotes {
            let score = matchScore(for: note, tokens: tokens, fullQuery: trimmed)
            if score > 0 {
                scored.append((note, score))
            }
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score {
                    return lhs.score > rhs.score
                }
                return lhs.note.modifiedAt > rhs.note.modifiedAt
            }
            .prefix(80)
            .map(\.note)
    }

    private var activeSelectedID: PersistentIdentifier? {
        if let selectedNoteID, filteredNotes.contains(where: { $0.persistentModelID == selectedNoteID }) {
            return selectedNoteID
        }
        return filteredNotes.first?.persistentModelID
    }

    private var panelBackgroundColor: Color {
        colorScheme == .dark
            ? Color(red: 0.145, green: 0.145, blue: 0.153).opacity(0.94)
            : Color(red: 0.975, green: 0.975, blue: 0.980).opacity(0.96)
    }

    private var panelBorderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.12)
    }

    var body: some View {
        let results = filteredNotes
        let currentSelectedID = activeSelectedID

        ZStack(alignment: .top) {
            // Transparent backdrop to dismiss on click outside
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture {
                    dismiss()
                }

            VStack(spacing: 0) {
                // MARK: - Search Input Bar
                HStack(spacing: 12) {
                    TextField("", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 20, weight: .regular))
                        .focused($isSearchFocused)
                        .onSubmit {
                            openCurrentSelection(in: results, selectedID: currentSelectedID)
                        }

                    Button {
                        toggleScope()
                    } label: {
                        Text(scopeLabel)
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canScopeToCurrentGroup)
                    .help(canScopeToCurrentGroup ? LocalizedStringKey("Selected Group") : LocalizedStringKey("Library"))
                }
                .padding(.horizontal, 20)
                .frame(height: 62)

                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08))
                    .frame(height: 0.5)
                    .padding(.horizontal, 20)

                // MARK: - Results List
                if results.isEmpty {
                    VStack(spacing: 6) {
                        Text(LocalizedStringKey("No Matching Notes"))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 84)
                } else if results.count <= 5 {
                    VStack(spacing: 2) {
                        ForEach(results, id: \.persistentModelID) { note in
                            rowView(for: note, currentSelectedID: currentSelectedID)
                        }
                    }
                    .padding(.vertical, 8)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(results, id: \.persistentModelID) { note in
                                    rowView(for: note, currentSelectedID: currentSelectedID)
                                        .id(note.persistentModelID)
                                }
                            }
                            .padding(.vertical, 8)
                        }
                        .frame(height: 360)
                        .onChange(of: currentSelectedID) { _, newID in
                            if let newID {
                                withAnimation(.easeOut(duration: 0.12)) {
                                    proxy.scrollTo(newID, anchor: .center)
                                }
                            }
                        }
                    }
                }
            }
            .frame(width: 556)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.regularMaterial)
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(panelBackgroundColor)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(panelBorderColor, lineWidth: 0.75)
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.55 : 0.22),
                radius: 28,
                x: 0,
                y: 12
            )
            .padding(.top, 92)
            .padding(.horizontal, 24)
        }
        .onAppear {
            selectedNoteID = results.first?.persistentModelID
            isSearchFocused = true
            updateKeyHandler(results: results, currentSelectedID: currentSelectedID)
            keyMonitor.start()
        }
        .onDisappear {
            keyMonitor.stop()
        }
        .onChange(of: query) { _, _ in
            let updated = filteredNotes
            selectedNoteID = updated.first?.persistentModelID
            updateKeyHandler(results: updated, currentSelectedID: selectedNoteID)
        }
        .onChange(of: scope) { _, _ in
            let updated = filteredNotes
            selectedNoteID = updated.first?.persistentModelID
            updateKeyHandler(results: updated, currentSelectedID: selectedNoteID)
        }
        .onChange(of: selectedNoteID) { _, newID in
            updateKeyHandler(results: filteredNotes, currentSelectedID: newID ?? filteredNotes.first?.persistentModelID)
        }
    }

    @ViewBuilder
    private func rowView(for note: Note, currentSelectedID: PersistentIdentifier?) -> some View {
        let noteID = note.persistentModelID
        let isSelected = (currentSelectedID == noteID)
        let isHovered = (hoveredNoteID == noteID)

        QuickOpenRowView(
            titleLine: displayTitleLine(for: note),
            excerpt: excerptText(for: note, query: query),
            isSelected: isSelected,
            isHovered: isHovered,
            onSelect: {
                open(note)
            },
            onReveal: {
                reveal(note)
            }
        )
        .onHover { hovering in
            hoveredNoteID = hovering ? noteID : (hoveredNoteID == noteID ? nil : hoveredNoteID)
        }
    }

    // MARK: - Actions & Keyboard Handling

    private func updateKeyHandler(results: [Note], currentSelectedID: PersistentIdentifier?) {
        keyMonitor.handler = { keyCode, isCommand in
            // Avoid intercepting keys while IME composition is active
            if let textView = NSApp.keyWindow?.firstResponder as? NSTextView, textView.hasMarkedText() {
                return false
            }

            switch keyCode {
            case 53: // Escape
                dismiss()
                return true
            case 125: // Down arrow
                moveSelection(offset: 1, in: results, currentSelectedID: currentSelectedID)
                return true
            case 126: // Up arrow
                moveSelection(offset: -1, in: results, currentSelectedID: currentSelectedID)
                return true
            case 36, 76: // Return / Enter
                if isCommand {
                    revealCurrentSelection(in: results, selectedID: currentSelectedID)
                } else {
                    openCurrentSelection(in: results, selectedID: currentSelectedID)
                }
                return true
            case 48: // Tab toggles scope when available
                if canScopeToCurrentGroup {
                    toggleScope()
                    return true
                }
                return false
            default:
                return false
            }
        }
    }

    private func moveSelection(offset: Int, in results: [Note], currentSelectedID: PersistentIdentifier?) {
        guard !results.isEmpty else { return }
        guard let currentSelectedID,
              let idx = results.firstIndex(where: { $0.persistentModelID == currentSelectedID })
        else {
            selectedNoteID = results.first?.persistentModelID
            return
        }
        let nextIndex = max(0, min(results.count - 1, idx + offset))
        selectedNoteID = results[nextIndex].persistentModelID
    }

    private func openCurrentSelection(in results: [Note], selectedID: PersistentIdentifier?) {
        guard let target = resolveTarget(in: results, selectedID: selectedID) else { return }
        open(target)
    }

    private func revealCurrentSelection(in results: [Note], selectedID: PersistentIdentifier?) {
        guard let target = resolveTarget(in: results, selectedID: selectedID) else { return }
        reveal(target)
    }

    private func resolveTarget(in results: [Note], selectedID: PersistentIdentifier?) -> Note? {
        if let selectedID, let found = results.first(where: { $0.persistentModelID == selectedID }) {
            return found
        }
        return results.first
    }

    private func open(_ note: Note) {
        dismiss()
        onOpen(note)
    }

    private func reveal(_ note: Note) {
        dismiss()
        onReveal(note)
    }

    private func toggleScope() {
        guard canScopeToCurrentGroup else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            scope = (scope == .library) ? .currentGroup : .library
        }
    }

    private func dismiss() {
        withAnimation(.easeOut(duration: 0.14)) {
            isPresented = false
        }
    }

    // MARK: - Search & Formatting Helpers

    private func isNote(_ note: Note, insideFolderID targetID: PersistentIdentifier) -> Bool {
        var current = note.folder
        var visited = Set<PersistentIdentifier>()
        while let folder = current {
            let folderID = folder.persistentModelID
            if folderID == targetID { return true }
            if !visited.insert(folderID).inserted { break }
            current = folder.parent
        }
        return false
    }

    private func folderPathComponents(for note: Note) -> [String] {
        var names: [String] = []
        var visited = Set<PersistentIdentifier>()
        var current = note.folder
        while let folder = current {
            let folderID = folder.persistentModelID
            if !visited.insert(folderID).inserted { break }
            if !folder.name.isEmpty {
                names.append(folder.name)
            }
            current = folder.parent
        }
        return names.reversed()
    }

    private func displayTitleLine(for note: Note) -> String {
        let trimmedTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleText = trimmedTitle.isEmpty ? String(localized: "Empty Sheet") : trimmedTitle
        let pathParts = folderPathComponents(for: note)
        if pathParts.isEmpty {
            return titleText
        }
        return (pathParts + [titleText]).joined(separator: " › ")
    }

    private func matchScore(for note: Note, tokens: [String], fullQuery: String) -> Int {
        let title = note.title
        let path = folderPathComponents(for: note).joined(separator: " › ")
        let tagsJoined = note.tags.joined(separator: " ")
        let content = note.content

        var score = 0
        for token in tokens {
            var tokenScore = 0
            if title.localizedCaseInsensitiveContains(token) {
                tokenScore += title.lowercased().hasPrefix(token.lowercased()) ? 60 : 40
            }
            if !path.isEmpty, path.localizedCaseInsensitiveContains(token) {
                tokenScore += 20
            }
            if !tagsJoined.isEmpty, tagsJoined.localizedCaseInsensitiveContains(token) {
                tokenScore += 25
            }
            if content.localizedCaseInsensitiveContains(token) {
                tokenScore += 10
            }
            if tokenScore == 0 {
                return 0
            }
            score += tokenScore
        }

        if title.caseInsensitiveCompare(fullQuery) == .orderedSame {
            score += 100
        } else if title.localizedCaseInsensitiveContains(fullQuery) {
            score += 35
        }
        return score
    }

    private func excerptText(for note: Note, query: String) -> String {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawLines = note.content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard !rawLines.isEmpty else { return "" }

        if !trimmedQuery.isEmpty {
            let tokens = trimmedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
            if let matchingLine = rawLines.first(where: { line in
                tokens.contains { line.localizedCaseInsensitiveContains($0) }
            }) {
                let cleaned = cleanMarkdownSnippet(matchingLine)
                if let token = tokens.first,
                   let range = cleaned.range(of: token, options: [.caseInsensitive, .diacriticInsensitive])
                {
                    let distance = cleaned.distance(from: cleaned.startIndex, to: range.lowerBound)
                    if distance > 28 {
                        let startIdx = cleaned.index(range.lowerBound, offsetBy: -22, limitedBy: cleaned.startIndex) ?? cleaned.startIndex
                        return "…" + String(cleaned[startIdx...])
                    }
                }
                return cleaned
            }
        }

        // Default excerpt: skip leading heading line if it duplicates the title
        let bodyLines = rawLines.filter { !$0.hasPrefix("#") }
        let previewLines = bodyLines.isEmpty ? rawLines : bodyLines
        return previewLines.prefix(2).map(cleanMarkdownSnippet).joined(separator: " ")
    }

    private func cleanMarkdownSnippet(_ line: String) -> String {
        var result = line
        while result.hasPrefix("#") || result.hasPrefix(">") || result.hasPrefix("-") || result.hasPrefix("*") {
            let next = result.dropFirst()
            if next.first == " " || next.first == "#" || next.first == "*" {
                result = String(next).trimmingCharacters(in: .whitespaces)
            } else {
                break
            }
        }
        if let parsed = try? AttributedString(
            markdown: result,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return String(parsed.characters)
        }
        return result.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
    }
}

// MARK: - Row Subview

private struct QuickOpenRowView: View {
    let titleLine: String
    let excerpt: String
    let isSelected: Bool
    let isHovered: Bool
    let onSelect: () -> Void
    let onReveal: () -> Void

    @State private var isRevealHovered: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(titleLine)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if !excerpt.isEmpty {
                    Text(excerpt)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                        .lineLimit(2)
                        .lineSpacing(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isSelected {
                Button(action: onReveal) {
                    VStack(spacing: 2) {
                        Text("⌘↩")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(LocalizedStringKey("Reveal"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(isRevealHovered ? 1.0 : 0.90))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(isRevealHovered ? 0.18 : 0.0))
                    )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isRevealHovered = hovering
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 54)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(rowBackground)
        )
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
    }

    private var rowBackground: Color {
        if isSelected {
            return Color.accentColor
        }
        if isHovered {
            return Color.primary.opacity(0.06)
        }
        return Color.clear
    }
}
