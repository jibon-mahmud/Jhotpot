import ClipFlowCore
import SwiftUI

struct ClipListView: View {
    @ObservedObject var model: PanelViewModel
    @ObservedObject var settings: AppSettings
    let history: HistoryController

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(model.results.enumerated()), id: \.element.id) { index, item in
                        ClipRowView(
                            item: item,
                            number: settings.quickPasteNumbers && index < 9 ? index + 1 : nil,
                            numberModifier: settings.quickPasteModifier,
                            isSelected: item.id == model.selectedID,
                            query: model.searchQuery,
                            showAppIcon: settings.showSourceAppIcons,
                            showPin: settings.pinnedEnabled,
                            masked: settings.maskPreviews && item.id != model.selectedID,
                            snippet: model.snippet(forRow: item.id),
                            checkState: model.isSelecting ? model.isChecked(item.id) : nil,
                            history: history
                        )
                        .id(item.id)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            let flags = NSEvent.modifierFlags
                            // In select mode, or with ⌘-click, a click checks the row instead of pasting.
                            if model.isSelecting || (flags.contains(.command) && model.canSelect) {
                                model.select(item.id)
                                model.toggleCheck(item.id)
                                return
                            }
                            let shift = flags.contains(.shift)
                            let option = flags.contains(.option)
                            model.activate(item, option ? .copyOnly : shift ? .pastePlainText : .paste)
                        }
                        .onContinuousHover { phase in
                            if case .active = phase { model.hoverSelect(item.id) }
                        }
                        .contextMenu { RowContextMenu(model: model, item: item) }
                        .onDrag { ClipDragProvider.provider(for: item, history: history) }
                        .accessibilityAction(named: String(localized: "Paste as plain text")) {
                            model.activate(item, .pastePlainText)
                        }
                        .accessibilityAction(named: String(localized: "Copy")) {
                            model.activate(item, .copyOnly)
                        }
                        .accessibilityAction(named: item.metadata.isPinned ? String(localized: "Unpin") : String(localized: "Pin")) {
                            model.togglePin(item)
                        }
                        .accessibilityAction(named: String(localized: "Delete")) {
                            model.delete(item)
                        }
                        .accessibilityAction(named: String(localized: "Save as snippet")) {
                            model.saveAsSnippet(item)
                        }
                        .accessibilityAction(named: model.isChecked(item.id) ? String(localized: "Uncheck") : String(localized: "Check for bulk delete")) {
                            model.toggleCheck(item.id)
                        }
                    }
                }
                .padding(6)
            }
            .onChange(of: model.scrollTarget) { _, target in
                guard let target else { return }
                proxy.scrollTo(target)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Clipboard items"))
    }
}

private struct RowContextMenu: View {
    let model: PanelViewModel
    let item: ClipItem

    var body: some View {
        Button(String(localized: "Paste")) { model.activate(item, .paste) }
        Button(String(localized: "Paste as Plain Text")) { model.activate(item, .pastePlainText) }
        Button(String(localized: "Copy")) { model.activate(item, .copyOnly) }
        Divider()
        if model.snippet(forRow: item.id) != nil {
            Button(String(localized: "Edit Snippets…")) { model.onRequestSnippetSettings?() }
        } else {
            if model.settings.pinnedEnabled {
                Button(item.metadata.isPinned ? String(localized: "Unpin") : String(localized: "Pin")) { model.togglePin(item) }
            }
            Button(model.isChecked(item.id) ? String(localized: "Uncheck") : String(localized: "Select for Bulk Delete")) {
                model.select(item.id)
                model.toggleCheck(item.id)
            }
            if model.settings.snippetsEnabled, item.kind == .text || item.kind == .link {
                Button(String(localized: "Save as Snippet")) { model.saveAsSnippet(item) }
            }
            Divider()
            Button(String(localized: "Delete"), role: .destructive) { model.delete(item) }
        }
    }
}

struct ClipRowView: View {
    let item: ClipItem
    let number: Int?
    let numberModifier: QuickPasteModifier
    let isSelected: Bool
    let query: SearchQuery
    let showAppIcon: Bool
    let showPin: Bool
    let masked: Bool
    var snippet: Snippet?
    /// nil outside select mode; otherwise whether the row is checked for bulk delete.
    var checkState: Bool?
    let history: HistoryController

    var body: some View {
        HStack(spacing: 8) {
            if let checkState {
                // Filled check vs. empty circle: a shape change, not just color.
                Image(systemName: checkState ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(isSelected ? Color.white : (checkState ? Color.accentColor : Color.secondaryText))
                    .accessibilityHidden(true)
            }
            if showAppIcon && snippet == nil {
                AppIconView(bundleIdentifier: item.metadata.source?.bundleIdentifier)
                    .frame(width: 16, height: 16)
            }
            if let snippet {
                Image(systemName: "text.badge.plus")
                    .foregroundStyle(isSelected ? Color.white : Color.secondaryText)
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
                HStack(spacing: 6) {
                    Text(snippet.title).fontWeight(.semibold)
                    Text(ClipItem.singleLine(snippet.content, limit: 120))
                        .foregroundStyle(isSelected ? Color.white : Color.secondaryText)
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let abbreviation = snippet.validAbbreviation {
                    Text(abbreviation)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).strokeBorder(isSelected ? Color.white.opacity(0.7) : Color.secondaryText.opacity(0.6)))
                }
            } else {
                KindBadge(item: item, history: history, isSelected: isSelected)
                Text(previewText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if snippet == nil && showPin && item.metadata.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .rotationEffect(.degrees(45))
            }
            if snippet == nil {
                Text(RelativeTime.short(item.metadata.lastUsedAt))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.white : Color.secondaryText)
            }
            if let number {
                Text("\(numberModifier.symbol)\(number)")
                    .font(.caption.monospaced())
                    .foregroundStyle(isSelected ? Color.white : Color.secondaryText)
                    .frame(width: 26, alignment: .trailing)
            }
        }
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        // Grows with larger system text instead of clipping.
        .frame(minHeight: 32)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(String(localized: "Press Return to paste."))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    private var previewText: AttributedString {
        if masked { return AttributedString(maskedDescription) }
        return Highlighter.attributed(item.previewLine, query: query, tint: !isSelected, maxMatches: 20)
    }

    private var maskedDescription: String {
        switch item.kind {
        case .text: String(localized: "Text · \(ByteFormat.string(Int64(item.metadata.byteCount)))")
        case .link: String(localized: "Link")
        case .image: String(localized: "Image")
        case .file: String(localized: "\(item.content.files.count) file(s)")
        }
    }

    private var accessibilityLabel: String {
        if let snippet {
            var parts = [String(localized: "Snippet"), snippet.title]
            if let abbreviation = snippet.validAbbreviation {
                parts.append(String(localized: "abbreviation \(abbreviation)"))
            }
            if !masked { parts.append(ClipItem.singleLine(snippet.content, limit: 200)) }
            if let number { parts.append("\(numberModifier.spokenName) \(number)") }
            return parts.joined(separator: ", ")
        }
        var parts = [item.kind.spokenName]
        if let checkState { parts.insert(checkState ? String(localized: "checked") : String(localized: "not checked"), at: 0) }
        if !masked { parts.append(item.previewLine) }
        let time = RelativeTime.spoken(item.metadata.lastUsedAt)
        if let app = item.metadata.source?.name {
            parts.append(String(localized: "copied \(time) from \(app)"))
        } else {
            parts.append(String(localized: "copied \(time)"))
        }
        if item.metadata.isPinned { parts.append(String(localized: "pinned")) }
        if item.kind == .file, item.content.files.contains(where: { !FileIconCache.shared.exists($0.path) }) {
            parts.append(String(localized: "file no longer exists"))
        }
        if let number { parts.append("\(numberModifier.spokenName) \(number)") }
        return parts.joined(separator: ", ")
    }
}

extension ClipKind {
    var spokenName: String {
        switch self {
        case .text: String(localized: "Text")
        case .link: String(localized: "Link")
        case .image: String(localized: "Image")
        case .file: String(localized: "File")
        }
    }

    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        }
    }
}

struct AppIconView: View {
    let bundleIdentifier: String?

    var body: some View {
        if let icon = AppIconCache.shared.icon(for: bundleIdentifier) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "app.dashed")
                .foregroundStyle(Color.secondaryText)
                .accessibilityHidden(true)
        }
    }
}

/// Type icon, or a lazily decoded thumbnail for images.
private struct KindBadge: View {
    let item: ClipItem
    let history: HistoryController
    let isSelected: Bool

    var body: some View {
        Group {
            if item.kind == .image {
                AsyncThumbnail(id: item.id, maxPixel: 48, history: history) {
                    Image(systemName: "photo")
                }
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            } else if item.kind == .file, let first = item.content.files.first {
                FileIconView(file: first)
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: item.kind.symbol)
                    .foregroundStyle(isSelected ? Color.white : Color.secondaryText)
                    .frame(width: 22, height: 22)
            }
        }
        .accessibilityHidden(true)
    }
}

struct FileIconView: View {
    let file: FileReference

    var body: some View {
        if let icon = FileIconCache.shared.icon(for: file.path) {
            Image(nsImage: icon)
                .resizable()
        } else {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }
}

/// Loads a thumbnail for an encrypted image without @State: the loader is a @StateObject.
struct AsyncThumbnail<Placeholder: View>: View {
    let id: UUID
    let maxPixel: Int
    let history: HistoryController
    @ViewBuilder let placeholder: () -> Placeholder
    @StateObject private var loader = ThumbnailLoader()

    var body: some View {
        Group {
            if let image = loader.image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                placeholder()
            }
        }
        .task(id: id) {
            await loader.load(id: id, maxPixel: maxPixel, history: history)
        }
    }
}

@MainActor
final class ThumbnailLoader: ObservableObject {
    @Published private(set) var image: NSImage?
    private var loadedKey: String?

    func load(id: UUID, maxPixel: Int, history: HistoryController) async {
        let key = "\(id)-\(maxPixel)"
        guard loadedKey != key else { return }
        if let cached = ThumbnailCache.shared.cached(id: id, maxPixel: maxPixel) {
            image = cached
            loadedKey = key
            return
        }
        image = nil
        let loaded = await ThumbnailCache.shared.image(id: id, maxPixel: maxPixel) { await history.imageData(for: id) }
        guard !Task.isCancelled else { return }
        image = loaded
        loadedKey = key
    }
}
