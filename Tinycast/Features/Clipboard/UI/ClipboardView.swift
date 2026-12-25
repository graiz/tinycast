import AppKit
import SwiftUI

/// The history as big cards, three across; `ClipboardScreen.move` walks it by visual row.
struct ClipboardGallery: View {

    @Environment(\.metrics) private var metrics
    let results: [ClipboardItem]
    let linkPreviews: LinkPreviewStore
    let selectedID: ClipboardItem.ID?
    /// Changes only when the grid should scroll, so mouse selection never yanks it.
    let scroll: ScrollIntent
    let onSelect: (ClipboardItem) -> Void
    let onActivate: () -> Void
    let onActions: (ClipboardItem) -> Void
    /// Nil when the entry has nothing left to hand over, which is reported rather than dragged.
    let onDragPayload: (ClipboardItem) -> ClipDragPayload?
    let onDropped: () -> Void
    @Environment(ClipboardStore.self) private var store

    /// The top row snaps to the origin, so the grid's leading inset never scrolls away under it.
    private var firstRowSelected: Bool {
        guard let selectedID else { return false }
        return results.prefix(Theme.Size.clipboardGalleryColumns).contains { $0.id == selectedID }
    }

    /// ⌘-digits go to the first ten pins in grid order, which is the store's order.
    private var slots: [ClipboardItem.ID: Character] {
        var slots: [ClipboardItem.ID: Character] = [:]
        for (index, item) in results.lazy.filter(\.isPinned).enumerated() {
            guard let digit = FavoriteSlots.digit(at: index) else { break }
            slots[item.id] = digit
        }
        return slots
    }

    private func linkURL(of item: ClipboardItem) -> URL? {
        guard item.textForm == .link else { return nil }
        return item.text.flatMap(LinkPreviewPolicy.url(for:))
    }

    var body: some View {
        let slots = slots
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: metrics.spacing.md),
            count: Theme.Size.clipboardGalleryColumns)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: metrics.spacing.md) {
                    ForEach(results, id: \.id.uuidString) { item in
                        ClipboardCard(
                            item: item, label: store.labels[item.id],
                            link: linkURL(of: item).map { url in
                                LinkState(url: url, preview: linkPreviews.preview(for: url)) {
                                    linkPreviews.request(url)
                                }
                            },
                            selected: item.id == selectedID,
                            imageURL: store.imageURL(for: item),
                            ownsImage: store.ownsImage(of: item), slot: slots[item.id]
                        )
                        .selectionFrame(item.id == selectedID)
                        .contentShape(
                            RoundedRectangle(cornerRadius: metrics.radius.clipboardCard, style: .continuous))
                        // The light catcher: `.contextMenu` stalls.
                        .onRightClick { onActions(item) }
                        .onRowClick(
                            select: { onSelect(item) },
                            activate: {
                                onSelect(item)
                                onActivate()
                            },
                            drag: RowDrag(item: { onDragPayload(item)?.dragItem }, dropped: onDropped)
                        )
                    }
                }
                .padding(.horizontal, metrics.spacing.lg)
                .padding(.top, metrics.spacing.sm)
                .padding(.bottom, metrics.spacing.lg)
                .hideNativeScrollers()
                .scrollOriginAnchor()
            }
            .edgeDissolve()
            .thinScrollbar()
            .scrollFollowsSelection(
                scroll, row: selectedID?.uuidString, atOrigin: firstRowSelected, proxy: proxy)
        }
    }
}

enum DateBucket: Int {
    case today, yesterday, thisWeek, thisMonth, earlier

    var title: String {
        switch self {
        case .today: return String(localized: "Today")
        case .yesterday: return String(localized: "Yesterday")
        case .thisWeek: return String(localized: "This Week")
        case .thisMonth: return String(localized: "This Month")
        case .earlier: return String(localized: "Earlier")
        }
    }

    init(for date: Date, now: Date = Date(), calendar: Calendar = .current) {
        if calendar.isDateInToday(date) {
            self = .today
        } else if calendar.isDateInYesterday(date) {
            self = .yesterday
        } else if calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear) {
            self = .thisWeek
        } else if calendar.isDate(date, equalTo: now, toGranularity: .month) {
            self = .thisMonth
        } else {
            self = .earlier
        }
    }
}

/// One entry as a card: its content framed large, then its name, source and age beneath.
private struct ClipboardCard: View {

    @Environment(\.metrics) private var metrics
    let item: ClipboardItem
    /// What the user named and coloured it; nil for most entries.
    let label: ClipLabel?
    /// A link's address and social card; nil for everything that isn't a web link.
    let link: LinkState?
    let selected: Bool
    let imageURL: URL?
    let ownsImage: Bool
    /// This card's ⌘-digit, or nil when it is not among the first ten visible pins.
    let slot: Character?
    @State private var hovered = false
    @State private var details = Details()

    private struct Details: Equatable, Sendable {
        var characters: Int?
        var pixelSize: CGSize?
    }

    /// Selection wins over hover when a card is both; otherwise hover shows its fainter layer.
    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    private var tint: Color? { label?.tint?.color }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: metrics.radius.clipboardCard, style: .continuous)
    }

    /// Concentric with the card, so the inset frame reads as cut from it.
    private var previewShape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: max(metrics.radius.clipboardCard - metrics.size.clipboardCardInset, 2),
            style: .continuous)
    }

    var body: some View {
        IconCache.observeStyle()
        let form = item.textForm
        return VStack(spacing: 0) {
            // An overlay is offered the slot and reports nothing back, so a filled image can't widen it.
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay { preview(form: form) }
                .background(Theme.Colors.controlSurface)
                .clipShape(previewShape)
                .overlay { previewShape.strokeBorder(Theme.Colors.cardStroke, lineWidth: 1) }
                .padding([.horizontal, .top], metrics.size.clipboardCardInset)
            caption(form: form)
        }
        .frame(maxWidth: .infinity)
        .frame(height: metrics.size.clipboardCardHeight)
        .background(fill)
        .background(tint.map { $0.opacity(0.14) } ?? .clear)
        .background(Theme.Colors.cardFill)
        .clipShape(shape)
        .overlay { shape.strokeBorder(strokeColor, lineWidth: strokeWidth) }
        .armedHover($hovered)
        .task(id: item.id) {
            link?.request()
            await loadDetails()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var strokeColor: Color {
        if selected { return .accentColor }
        return tint.map { $0.opacity(0.7) } ?? Theme.Colors.cardStroke
    }

    private var strokeWidth: CGFloat {
        if selected { return metrics.size.clipboardCardSelectionStroke }
        return tint == nil ? 1 : 1.5
    }

    // MARK: Caption

    /// Source icon, then the name over its age and detail; the ⌘-digit trades in while ⌘ is held.
    private func caption(form: ClipboardItem.TextForm?) -> some View {
        HStack(spacing: metrics.spacing.sm) {
            sourceIcon
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: metrics.spacing.xs) {
                    if let tint {
                        Circle().fill(tint)
                            .frame(width: metrics.spacing.sm, height: metrics.spacing.sm)
                            .accessibilityHidden(true)
                    }
                    Text(label?.name ?? link?.preview?.title ?? fallbackTitle(form: form))
                        .font(metrics.typography.rowTitle.weight(.semibold))
                        .truncationMode(.tail)
                }
                Text(meta(form: form))
                    .font(metrics.typography.keyCap)
                    .foregroundStyle(.secondary)
                    .truncationMode(.middle)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            SlotChordReveal(slot: slot) {
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(metrics.typography.keyCap)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text("Pinned"))
                }
            }
        }
        .padding(.horizontal, metrics.spacing.md)
        .padding(.vertical, metrics.spacing.sm)
    }

    @ViewBuilder
    private var sourceIcon: some View {
        let size = metrics.size.clipboardCardIcon
        if let path = ClipSourceApp.path(for: item.sourceBundleID) {
            Image(nsImage: IconCache.icon(forFile: path))
                .resizable()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: kindSymbol(form: item.textForm))
                .font(metrics.typography.rowTrailing)
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    /// What a card is called until the user names it: the thing you would recognise it by.
    private func fallbackTitle(form: ClipboardItem.TextForm?) -> String {
        let text = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch item.kind {
        case .image: return String(localized: "Image")
        case .file: return fileURL?.lastPathComponent ?? String(localized: "File")
        case .text:
            switch form {
            case .color:
                return item.colorValue.map { ColorFormat.primary(for: $0).string(for: $0) } ?? text
            case .link: return LinkCaption(text).host
            case .email: return text
            case .plain, nil: return String(localized: "Text")
            }
        }
    }

    /// Age first, then the one fact that tells this entry apart from its neighbours.
    private func meta(form: ClipboardItem.TextForm?) -> String {
        let age = item.createdAt.formatted(.relative(presentation: .named))
        let detail: String? =
            switch item.kind {
            case .image: details.pixelSize.map { "\(Int($0.width)) × \(Int($0.height))" }
            case .file: folderPath
            case .text:
                switch form {
                case .link:
                    link?.preview?.title == nil
                        ? LinkCaption(item.text ?? "").path : LinkCaption(item.text ?? "").host
                case .plain, nil: details.characters.map { String(localized: "\($0) characters") }
                case .color, .email: nil
                }
            }
        return [age, detail].compactMap { $0 }.joined(separator: " · ")
    }

    private func kindSymbol(form: ClipboardItem.TextForm?) -> String {
        switch item.kind {
        case .image: return "photo"
        case .file: return fileKind.systemImage
        case .text:
            switch form {
            case .color: return "eyedropper"
            case .link: return "link"
            case .email: return "at"
            case .plain, nil: return "text.alignleft"
            }
        }
    }

    // MARK: Preview

    @ViewBuilder
    private func preview(form: ClipboardItem.TextForm?) -> some View {
        switch item.kind {
        case .image:
            AsyncThumbnail(
                url: imageURL, maxPixel: metrics.size.clipboardPreviewPixel,
                source: .image(derived: ownsImage)
            ) { image in
                Color.clear
                    .overlay { image.resizable().scaledToFill() }
                    .clipped()
            } placeholder: {
                glyph("photo")
            }
        case .file:
            AsyncThumbnail(url: fileURL, maxPixel: metrics.size.clipboardPreviewPixel, source: .file) {
                image in
                image
                    .resizable()
                    .scaledToFit()
                    .padding(metrics.spacing.md)
            } placeholder: {
                glyph(fileKind.systemImage)
            }
        case .text:
            let text = item.text ?? ""
            switch form {
            case .color:
                if let color = item.colorValue { ColorSwatch(color: color, cornerRadius: 0) }
            case .link:
                if let image = link?.preview?.imageURL {
                    AsyncThumbnail(
                        url: image, maxPixel: metrics.size.clipboardPreviewPixel, source: .image(derived: false)
                    ) { image in
                        Color.clear
                            .overlay { image.resizable().scaledToFill() }
                            .clipped()
                    } placeholder: {
                        stamp(symbol: "globe", text: LinkCaption(text).host)
                    }
                } else {
                    stamp(symbol: "globe", text: LinkCaption(text).host)
                }
            case .email:
                stamp(symbol: "envelope", text: text.trimmingCharacters(in: .whitespacesAndNewlines))
            case .plain, nil:
                // Cap before trimming: never lay out a multi-MB clipboard string per card.
                Text(String(text.prefix(600)).trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(metrics.typography.rowTrailing)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(metrics.spacing.md)
                    .mask(
                        LinearGradient(
                            stops: [.init(color: .black, location: 0.75), .init(color: .clear, location: 1)],
                            startPoint: .top, endPoint: .bottom))
            }
        }
    }

    /// A link or an address has no picture, so it is set large like a label on a box.
    private func stamp(symbol: String, text: String) -> some View {
        VStack(spacing: metrics.spacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: metrics.size.clipboardCardGlyph * 0.7, weight: .regular))
                .foregroundStyle(.tertiary)
            Text(text)
                .font(metrics.typography.markdownHeading3)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
        .padding(metrics.spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: metrics.size.clipboardCardGlyph, weight: .light))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }

    // Not `fileURLWithPath:`, which stats the path: on a network mount that stalls the render.
    private var fileURL: URL? {
        item.filePath.map { URL(filePath: $0, directoryHint: .inferFromPath) }
    }

    private var folderPath: String? {
        fileURL.map { ($0.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
    }

    private var fileKind: ClipboardFileKind {
        item.filePath.map { ClipboardFileKind.of(path: $0) } ?? .other
    }

    /// Disk and full-text work, off the main actor: a count walks the whole copy.
    private func loadDetails() async {
        let text = item.kind == .text ? item.text : nil
        let url = item.kind == .image ? imageURL : nil
        details = await Task.detached(priority: .userInitiated) {
            var details = Details()
            details.characters = text?.count
            details.pixelSize = url.flatMap { ImageThumbnail.pixelSize(of: $0) }
            return details
        }.value
    }
}

/// A link card's address, its cached social card, and how it asks for one.
private struct LinkState {
    let url: URL
    let preview: LinkPreview?
    let request: @MainActor () -> Void
}

/// A copied link split for a card: the host to recognise it by, the path to tell it apart.
private struct LinkCaption {
    let host: String
    let path: String?

    init(_ text: String) {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = URL(string: token.contains("://") ? token : "https://" + token)
        let host = parsed?.host() ?? token
        self.host = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let rest = parsed.map { $0.path() + ($0.query().map { "?" + $0 } ?? "") } ?? ""
        path = rest.isEmpty || rest == "/" ? nil : rest
    }
}

/// ImageIO for a blob we hold; QuickLook for a referenced file, which may be any type.
private enum ThumbnailSource {
    /// `derived` only for a blob we hold, so no copy is ever written beside someone else's file.
    case image(derived: Bool)
    case file

    func cached(_ url: URL, maxPixel: CGFloat) -> NSImage? {
        switch self {
        case .image: return ImageThumbnail.cached(url, maxPixel: maxPixel)
        case .file: return FilePreviewThumbnail.cached(url, maxPixel: maxPixel)
        }
    }

    func loadAsync(_ url: URL, maxPixel: CGFloat) async -> NSImage? {
        switch self {
        case .image(let derived):
            return await ImageThumbnail.loadAsync(
                url, maxPixel: maxPixel, copyingWith: derived ? HelperExecutable.clipboard : nil)
        case .file: return await FilePreviewThumbnail.loadAsync(url, maxPixel: maxPixel)
        }
    }
}

/// A downsampled thumbnail, decoding misses off the main thread.
private struct AsyncThumbnail<Content: View, Placeholder: View>: View {
    let url: URL?
    let maxPixel: CGFloat
    /// Not nested here: the off-main decode would carry this view's isolated `View` conformances.
    var source: ThumbnailSource = .image(derived: false)
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                content(Image(nsImage: image))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            if let hit = source.cached(url, maxPixel: maxPixel) {
                image = hit
                return
            }
            image = nil  // show the placeholder while a new image decodes
            image = await source.loadAsync(url, maxPixel: maxPixel)
        }
    }
}
