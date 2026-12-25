import AppKit
import SwiftUI

/// The app an entry was copied from, as an icon path; looked up once per bundle ID.
@MainActor
enum ClipSourceApp {
    /// A stored nil is an app no longer installed, so it isn't asked for again.
    private static var paths: [String: String?] = [:]

    static func path(for bundleID: String?) -> String? {
        guard let bundleID else { return nil }
        if let hit = paths[bundleID] { return hit }
        let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
        paths[bundleID] = path
        return path
    }
}

extension ClipTint {
    /// System colours, so a marker adapts to light, dark and increased contrast.
    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .teal: .teal
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .gray: .gray
        }
    }
}
