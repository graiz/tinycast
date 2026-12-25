import CryptoKit
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// A link's social card: the page title and a downscaled copy of its share image.
struct LinkPreview: Equatable, Sendable {
    var title: String?
    /// The cached image file, nil when the page has none or it couldn't be read.
    var imageURL: URL?
}

/// Social cards for copied links, fetched once when a card first needs one and cached on disk.
@MainActor
@Observable
final class LinkPreviewStore {
    private struct Entry: Codable, Sendable {
        var title: String?
        var hasImage: Bool
        var fetchedAt: Date
    }

    /// Fetched and failed alike: a page with no card is asked once, not on every scroll.
    private var entries: [String: Entry] = [:]
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private var waiting: [(key: String, url: URL)] = []
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    let directory: URL

    /// A grid scrolled fast would otherwise open a request per card at once.
    private static let concurrentFetches = 3
    nonisolated private static let maxPageBytes = 1_000_000
    nonisolated private static let maxImageBytes = 15_000_000
    nonisolated private static let imageEdge = 1080

    /// Caches, not Application Support: every byte can be fetched again, so the OS may reclaim it.
    init(directory: URL? = nil) {
        self.directory =
            directory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "com.abueammar.tinycast")
            .appending(path: "LinkPreviews", directoryHint: .isDirectory)
    }

    isolated deinit {
        for task in tasks.values { task.cancel() }
    }

    func preview(for url: URL) -> LinkPreview? {
        loadIndexIfNeeded()
        let key = Self.key(for: url)
        guard let entry = entries[key] else { return nil }
        return LinkPreview(title: entry.title, imageURL: entry.hasImage ? imageFile(for: key) : nil)
    }

    func isLoading(_ url: URL) -> Bool {
        let key = Self.key(for: url)
        return inFlight.contains(key) || waiting.contains { $0.key == key }
    }

    /// A card asking on its own only reaches links the policy trusts; Load Preview may force one.
    func request(_ url: URL, force: Bool = false) {
        loadIndexIfNeeded()
        let key = Self.key(for: url)
        guard force || (entries[key] == nil && LinkPreviewPolicy.allowsAutomaticFetch(url)) else { return }
        guard let host = url.host(), !LinkPreviewPolicy.isPrivate(host.lowercased()) else { return }
        guard !inFlight.contains(key), !waiting.contains(where: { $0.key == key }) else { return }
        waiting.append((key, url))
        startNext()
    }

    /// Everything goes; an emptied history should not leave its pages' pictures behind.
    func removeAll() {
        for task in tasks.values { task.cancel() }
        tasks = [:]
        inFlight = []
        waiting = []
        entries = [:]
        try? FileManager.default.removeItem(at: directory)
    }

    private func startNext() {
        while inFlight.count < Self.concurrentFetches, !waiting.isEmpty {
            let (key, url) = waiting.removeFirst()
            inFlight.insert(key)
            let directory = directory
            tasks[key] = Task { [weak self] in
                let entry = await Self.fetch(url, key: key, into: directory)
                guard let self, !Task.isCancelled else { return }
                self.inFlight.remove(key)
                self.tasks[key] = nil
                self.entries[key] = entry
                self.saveIndex()
                self.startNext()
            }
        }
    }

    // MARK: - Disk

    private var indexFile: URL { directory.appending(path: "index.json") }

    private func imageFile(for key: String) -> URL { directory.appending(path: key + ".png") }

    /// Small and read once, so the first card pays for it rather than a detached hop per card.
    private func loadIndexIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: indexFile),
            let decoded = try? JSONDecoder().decode([String: Entry].self, from: data)
        else { return }
        entries = decoded
    }

    private func saveIndex() {
        let entries = entries
        let directory = directory
        let file = indexFile
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(entries) { try? data.write(to: file, options: .atomic) }
        }
    }

    nonisolated private static func key(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Network

    /// Private and forgetful: no cookies, no cache, so a preview never signs in as the user.
    nonisolated private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.httpAdditionalHeaders = [
            // Many sites only serve their card tags to a browser-shaped agent.
            "User-Agent":
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            "Accept": "text/html,application/xhtml+xml;q=0.9,*/*;q=0.5"
        ]
        return URLSession(configuration: config)
    }()

    @concurrent
    private static func fetch(_ url: URL, key: String, into directory: URL) async -> Entry {
        let failed = Entry(title: nil, hasImage: false, fetchedAt: Date())
        guard let html = await page(at: url) else { return failed }
        let card = LinkPreviewPolicy.card(inHTML: html.text, baseURL: html.finalURL)
        var hasImage = false
        if let imageURL = card.imageURL, let host = imageURL.host()?.lowercased(),
            !LinkPreviewPolicy.isPrivate(host), let data = await imageData(at: imageURL)
        {
            hasImage = writeThumbnail(data, to: directory.appending(path: key + ".png"), in: directory)
        }
        return Entry(title: card.title, hasImage: hasImage, fetchedAt: Date())
    }

    /// The head is all a card needs, so reading stops there or at a megabyte.
    @concurrent
    private static func page(at url: URL) async -> (text: String, finalURL: URL)? {
        guard let (bytes, response) = try? await session.bytes(from: url),
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            http.mimeType?.contains("html") ?? true
        else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count >= maxPageBytes { break }
                if byte == UInt8(ascii: ">"), data.count > 7,
                    String(decoding: data.suffix(7), as: UTF8.self).lowercased() == "</head>"
                {
                    break
                }
            }
        } catch {
            guard !data.isEmpty else { return nil }
        }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return (text, http.url ?? url)
    }

    @concurrent
    private static func imageData(at url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            data.count <= maxImageBytes
        else { return nil }
        return data
    }

    /// Decoded down to the card's size here, so a 4K share image never reaches the grid.
    nonisolated private static func writeThumbnail(_ data: Data, to file: URL, in directory: URL) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: imageEdge
                ] as CFDictionary)
        else { return false }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard
            let destination = CGImageDestinationCreateWithURL(
                file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }
}
