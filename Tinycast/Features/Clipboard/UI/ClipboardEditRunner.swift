import AppKit

/// What the Edit Entry and Rename dialogs show and hand back.
struct ClipEntryDraft: Equatable, Sendable {
    var name: String
    /// Nil for an image or file, whose content isn't text to edit.
    var text: String?
    /// Nil where Snippets isn't offered, which is everything but text.
    var inSnippets: Bool?
}

/// The snippet an entry feeds, reached through closures so a suite needs no snippets folder.
struct ClipSnippetLinker {
    /// Whether a snippet file of this name still exists; a deleted one unlinks itself.
    let exists: @MainActor (String) -> Bool
    /// Creates, updates or, given no snippet, deletes the linked one; returns the link to keep.
    let apply: @MainActor (String?, Snippet?) async throws -> String?

    static let unavailable = ClipSnippetLinker(exists: { _ in false }, apply: { _, _ in nil })
}

@MainActor
final class ClipboardEditRunner {
    typealias EditEntry = @MainActor (ClipEntryDraft) async -> ClipEntryDraft?
    typealias EditName = @MainActor (String) async -> String?
    typealias ShowMessage = @MainActor (String, DialogTone) -> Void

    private let store: ClipboardStore
    private let palette: PaletteState
    private let pasteboard: NSPasteboard
    private let editEntry: EditEntry
    private let editName: EditName
    private let snippets: ClipSnippetLinker
    private let showMessage: ShowMessage

    init(
        store: ClipboardStore,
        palette: PaletteState,
        pasteboard: NSPasteboard = .general,
        editEntry: @escaping EditEntry,
        editName: @escaping EditName = { _ in nil },
        snippets: ClipSnippetLinker = .unavailable,
        showMessage: @escaping ShowMessage
    ) {
        self.store = store
        self.palette = palette
        self.pasteboard = pasteboard
        self.editEntry = editEntry
        self.editName = editName
        self.snippets = snippets
        self.showMessage = showMessage
    }

    /// ⌘E on a text entry: its name, its text and whether Snippets carries it, in one dialog.
    func edit(_ item: ClipboardItem) async {
        guard item.kind == .text else { return }
        let label = store.label(for: item) ?? ClipLabel()
        let linked = label.snippetFile.map(snippets.exists) ?? false
        let draft = ClipEntryDraft(name: label.name ?? "", text: item.text ?? "", inSnippets: linked)
        guard let result = await editEntry(draft), let text = result.text, !text.isEmpty else { return }
        var current = item
        if text != item.text {
            guard let edited = saveText(text, of: item) else { return }
            current = edited
        }
        var updated = ClipLabel(name: result.name, tint: label.tint, snippetFile: linked ? label.snippetFile : nil)
        let wanted = result.inSnippets == true ? snippet(named: updated.name, text: text) : nil
        updated.snippetFile = await link(updated.snippetFile, to: wanted)
        save(updated, for: current)
    }

    /// F2 and ⌘R: the name alone, for any kind; a linked snippet takes the new name too.
    func rename(_ item: ClipboardItem) async {
        let label = store.label(for: item) ?? ClipLabel()
        guard let name = await editName(label.name ?? "") else { return }
        var updated = ClipLabel(name: name, tint: label.tint, snippetFile: label.snippetFile)
        if let file = label.snippetFile, snippets.exists(file), let text = item.text {
            updated.snippetFile = await link(file, to: snippet(named: updated.name, text: text))
        }
        save(updated, for: item)
    }

    /// Nil when the text could not be saved, which the user has already been told.
    private func saveText(_ text: String, of item: ClipboardItem) -> ClipboardItem? {
        do {
            guard let edited = try store.updateText(text, of: item) else {
                Paster.copyPlainText(text, to: pasteboard)
                return nil
            }
            Paster.copy(edited, store: store, to: pasteboard)
            follow(edited)
            return edited
        } catch .tooLong {
            let limit = ClipboardStore.maxTextLength.formatted()
            showMessage(String(localized: "Too long to save. Keep it under \(limit) characters."), .danger)
        } catch {
            showMessage(String(localized: "Couldn’t save the clipboard entry"), .danger)
        }
        return nil
    }

    private func follow(_ edited: ClipboardItem) {
        guard palette.mode == .clipboard else { return }
        if !palette.clipboardFilter.matches(edited) { palette.clipboardFilter = .all }
        if store.rowIndex(of: edited, in: palette.query, filter: palette.clipboardFilter) == nil {
            palette.query = ""
        }
        palette.selectClip(edited, in: store)
        palette.preserveSelection()
        palette.followToken = UUID()
    }

    /// A snippet needs a name, so an unnamed entry lends its first line.
    private func snippet(named name: String?, text: String) -> Snippet {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let fallback = String(firstLine.trimmingCharacters(in: .whitespaces).prefix(60))
        return Snippet(name: name ?? fallback, text: text)
    }

    /// The link is kept as it was when Snippets refuses, so a retry finds the same file.
    private func link(_ file: String?, to snippet: Snippet?) async -> String? {
        guard file != nil || snippet != nil else { return nil }
        do {
            return try await snippets.apply(file, snippet)
        } catch {
            showMessage(String(localized: "Couldn’t update the snippet"), .danger)
            return file
        }
    }

    private func save(_ label: ClipLabel, for item: ClipboardItem) {
        guard label != store.label(for: item) ?? ClipLabel() else { return }
        if !store.setLabel(label, for: item) {
            showMessage(String(localized: "Couldn’t save the clipboard entry"), .danger)
        }
    }
}
