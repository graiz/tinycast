import Foundation

#if DEBUG || TINYCAST_DEV_EXTENSIONS
    nonisolated struct ExtensionDeveloperLog: Codable, Equatable, Sendable {
        let commandTitle: String
        let output: String
    }
#endif
