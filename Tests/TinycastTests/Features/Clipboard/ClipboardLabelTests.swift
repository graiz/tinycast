import Foundation
import Testing

@testable import Tinycast

extension ClipboardSuite {
    @MainActor
    @Suite("Labels")
    struct ClipboardLabelTests {
        @MainActor
        private final class History {
            private let scratch: ScratchDirectory
            let directory: URL
            let store: ClipboardStore
            private var reopened: [ClipboardStore] = []

            init() throws {
                scratch = try ScratchDirectory("clipboard-labels")
                directory = scratch.url.appending(path: "history")
                store = ClipboardStore(directory: directory)
            }

            isolated deinit {
                for store in reopened { store.close() }
                store.close()
            }

            func reopen() -> ClipboardStore {
                let store = ClipboardStore(directory: directory)
                store.load()
                reopened.append(store)
                return store
            }

            func add(_ strings: String...) {
                for text in strings { store.addText(text, sourceBundleID: nil) }
            }

            func row(_ text: String) throws -> ClipboardItem {
                try #require(store.items.first { $0.text == text })
            }
        }

        @Test func aNameAndColourPersistAcrossReopen() throws {
            let history = try History()
            history.add("https://example.com/logo.png")
            let item = try history.row("https://example.com/logo.png")

            #expect(history.store.setLabel(ClipLabel(name: "  Main logo  ", tint: .purple), for: item))

            #expect(history.store.label(for: item) == ClipLabel(name: "Main logo", tint: .purple))
            #expect(history.reopen().labels[item.id] == ClipLabel(name: "Main logo", tint: .purple))
        }

        @Test func searchFindsAnEntryByItsNameAsWellAsItsText() throws {
            let history = try History()
            history.add("alpha body", "beta body", "gamma body")
            let beta = try history.row("beta body")
            history.store.setLabel(ClipLabel(name: "Main Logo"), for: beta)

            // Trigram FTS and the short in-memory path both reach the name.
            #expect(history.store.search("main logo", filter: .all).map(\.id) == [beta.id])
            #expect(history.store.search("lo", filter: .all).map(\.id) == [beta.id])
            #expect(history.store.search("body", filter: .all).count == 3)
        }

        @Test func aBlankNameWithNoColourRemovesTheLabel() throws {
            let history = try History()
            history.add("entry")
            let item = try history.row("entry")
            history.store.setLabel(ClipLabel(name: "Named"), for: item)

            history.store.setLabel(ClipLabel(name: "   "), for: item)

            #expect(history.store.label(for: item) == nil)
            #expect(history.reopen().labels.isEmpty)
            #expect(history.store.search("Named", filter: .all).isEmpty)
        }

        @Test func deletingAnEntryTakesItsLabelWithIt() throws {
            let history = try History()
            history.add("keep", "drop")
            let keep = try history.row("keep")
            let drop = try history.row("drop")
            history.store.setLabel(ClipLabel(tint: .red), for: keep)
            history.store.setLabel(ClipLabel(name: "Gone"), for: drop)

            history.store.remove(drop)

            #expect(history.store.labels.keys.sorted { $0.uuidString < $1.uuidString } == [keep.id])
            #expect(history.reopen().labels[drop.id] == nil)
        }

        @Test func clearingHistoryKeepsOnlyThePinnedEntriesLabels() throws {
            let history = try History()
            history.add("pinned", "loose")
            let pinned = try history.row("pinned")
            let loose = try history.row("loose")
            history.store.togglePinned(pinned)
            history.store.setLabel(ClipLabel(name: "Pinned name"), for: pinned)
            history.store.setLabel(ClipLabel(name: "Loose name"), for: loose)

            history.store.clearAll()

            #expect(history.store.labels[pinned.id]?.name == "Pinned name")
            #expect(history.store.labels[loose.id] == nil)
        }
    }
}
