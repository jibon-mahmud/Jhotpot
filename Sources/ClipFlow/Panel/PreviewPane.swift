import ClipFlowCore
import SwiftUI

/// Right-hand preview of the selected item: full text, link, image or file details.
struct PreviewPane: View {
    let item: ClipItem
    let history: HistoryController
    @ObservedObject var settings: AppSettings
    let query: SearchQuery
    let expanded: Bool

    /// Very large text is previewed partially; the full content is still pasted.
    private static let previewCharacterLimit = 200_000

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            details
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Preview"))
    }

    @ViewBuilder
    private var content: some View {
        switch item.kind {
        case .text:
            PreviewTextView(text: previewText, query: query, identity: "\(item.id)|\(item.contentHash)|\(query.raw)")
        case .link:
            VStack(alignment: .leading, spacing: 10) {
                Label(String(localized: "Link"), systemImage: "link")
                    .font(.headline)
                Text(item.content.url ?? "")
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let host = item.content.url.flatMap(URL.init(string:))?.host() {
                    Text(host)
                        .foregroundStyle(Color.secondaryText)
                }
                Text("Jhotpot never opens or fetches links by itself.")
                    .font(.caption)
                    .foregroundStyle(Color.secondaryText)
            }
            .padding(12)
        case .image:
            AsyncThumbnail(id: item.id, maxPixel: expanded ? 2048 : 1024, history: history) {
                ProgressView()
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)
            .accessibilityLabel(String(localized: "Image preview"))
        case .file:
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(item.content.files, id: \.path) { file in
                        FileRow(file: file)
                    }
                }
                .padding(12)
            }
        }
    }

    /// Up to 200,000 characters are shown (NSTextView handles that instantly); longer text is
    /// shortened in the preview only. The full text is always what gets pasted.
    private var previewText: String {
        let text = item.content.plainText ?? ""
        let head = String(text.prefix(Self.previewCharacterLimit + 1))
        guard head.count > Self.previewCharacterLimit else { return head }
        let total = TextStats.stats(for: item).characters
        return String(head.prefix(Self.previewCharacterLimit)) + "\n\n"
            + String(localized: "[Preview shortened. The full text (\(total) characters) is pasted.]")
    }

    private var details: some View {
        HStack(spacing: 6) {
            if settings.showSourceAppIcons, item.metadata.source?.bundleIdentifier != nil {
                AppIconView(bundleIdentifier: item.metadata.source?.bundleIdentifier)
                    .frame(width: 14, height: 14)
            }
            Text(detailLine)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(Color.secondaryText)
        .accessibilityElement(children: .combine)
    }

    private var detailLine: String {
        var parts: [String] = []
        switch item.kind {
        case .text:
            let (characters, lines) = TextStats.stats(for: item)
            parts.append(String(localized: "\(characters) characters"))
            if lines > 1 { parts.append(String(localized: "\(lines) lines")) }
            if item.content.rtf != nil || item.content.html != nil { parts.append(String(localized: "rich text")) }
        case .image:
            if let w = item.content.imagePixelWidth, let h = item.content.imagePixelHeight {
                parts.append("\(w) × \(h)")
            }
            parts.append(ByteFormat.string(Int64(item.metadata.byteCount)))
        case .file:
            parts.append(String(localized: "\(item.content.files.count) item(s)"))
        case .link:
            break
        }
        if let app = item.metadata.source?.name { parts.append(app) }
        parts.append(RelativeTime.short(item.metadata.lastUsedAt))
        return parts.joined(separator: " · ")
    }
}

private struct FileRow: View {
    let file: FileReference

    var body: some View {
        let exists = FileIconCache.shared.exists(file.path)
        HStack(alignment: .top, spacing: 10) {
            FileIconView(file: file)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(.body.weight(.medium))
                Text(file.path)
                    .font(.caption)
                    .foregroundStyle(Color.secondaryText)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
                if !exists {
                    Label(String(localized: "This file no longer exists at this location."), systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if let size = file.byteCount {
                    Text(ByteFormat.string(size))
                        .font(.caption)
                        .foregroundStyle(Color.secondaryText)
                } else if file.isDirectory {
                    Text("Folder")
                        .font(.caption)
                        .foregroundStyle(Color.secondaryText)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
