import Foundation

/// What the user called an entry, the colour they marked it with and the snippet it feeds.
struct ClipLabel: Equatable, Sendable {
    var name: String?
    var tint: ClipTint?
    /// The linked snippet's file name, which survives a moved snippets folder where a path wouldn't.
    var snippetFile: String?

    var isEmpty: Bool { name == nil && tint == nil && snippetFile == nil }

    /// Blank names are no name, so clearing the field in Rename removes it.
    init(name: String? = nil, tint: ClipTint? = nil, snippetFile: String? = nil) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmed?.isEmpty == false ? trimmed : nil
        self.tint = tint
        self.snippetFile = snippetFile
    }

    func matches(_ query: String) -> Bool {
        name?.localizedCaseInsensitiveContains(query) ?? false
    }
}

/// A fixed palette, stored by raw value, so a colour reads the same in light and dark.
enum ClipTint: String, CaseIterable, Sendable {
    case red, orange, yellow, green, teal, blue, purple, pink, gray

    var title: String {
        switch self {
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .teal: String(localized: "Teal")
        case .blue: String(localized: "Blue")
        case .purple: String(localized: "Purple")
        case .pink: String(localized: "Pink")
        case .gray: String(localized: "Gray")
        }
    }
}
