import AppKit
import ClipFlowCore

/// Puts a history item back on the general pasteboard in its original flavors,
/// tagged with ClipFlow's marker type so the monitor does not capture it again.
@MainActor
struct PasteboardWriter {
    let pasteboard: NSPasteboard
    let imageData: (UUID) async -> Data?

    init(pasteboard: NSPasteboard = .general, imageData: @escaping (UUID) async -> Data?) {
        self.pasteboard = pasteboard
        self.imageData = imageData
    }

    /// Returns the pasteboard's change count after writing (so the monitor can skip it), or nil on failure.
    @discardableResult
    func write(_ item: ClipItem, plainTextOnly: Bool = false) async -> Int? {
        // Decrypt the image before touching the pasteboard so the write is a single step.
        var image: Data?
        if item.kind == .image {
            image = await imageData(item.id)
            guard image != nil else { return nil }
        }

        let pbItem = NSPasteboardItem()
        pbItem.setData(Data(), forType: NSPasteboard.PasteboardType(PasteboardTypes.ownMarker))
        // Our own writes are also transient for other clipboard managers.
        pbItem.setData(Data(), forType: NSPasteboard.PasteboardType(PasteboardTypes.transient))

        var items = [pbItem]
        switch item.kind {
        case .text:
            if let text = item.content.plainText { pbItem.setString(text, forType: .string) }
            if !plainTextOnly {
                if let rtf = item.content.rtf { pbItem.setData(rtf, forType: .rtf) }
                if let html = item.content.html { pbItem.setData(html, forType: .html) }
            }
        case .link:
            // Paste exactly the text that was copied; the URL flavor is extra, for apps that want a link.
            let text = item.content.plainText ?? item.content.url ?? ""
            pbItem.setString(text, forType: .string)
            if !plainTextOnly, let url = item.content.url { pbItem.setString(url, forType: .URL) }
        case .image:
            guard let image else { return nil }
            let type = NSPasteboard.PasteboardType(item.content.imageType ?? PasteboardTypes.png)
            pbItem.setData(image, forType: type)
            // Many apps only read TIFF; add it when the original was something else. Skipped for large
            // images, where decoding to TIFF would take noticeable time and memory (PNG/JPEG suffice).
            if type != .tiff, image.count <= 4 * 1024 * 1024, let tiff = NSImage(data: image)?.tiffRepresentation {
                pbItem.setData(tiff, forType: .tiff)
            }
        case .file:
            let files = item.content.files
            if plainTextOnly {
                pbItem.setString(files.map(\.path).joined(separator: "\n"), forType: .string)
            } else {
                items = files.enumerated().map { index, file in
                    let fileItem = index == 0 ? pbItem : NSPasteboardItem()
                    if index > 0 {
                        fileItem.setData(Data(), forType: NSPasteboard.PasteboardType(PasteboardTypes.ownMarker))
                    }
                    fileItem.setString(file.url.absoluteString, forType: .fileURL)
                    return fileItem
                }
                pbItem.setString(files.map(\.name).joined(separator: "\n"), forType: .string)
            }
        }

        pasteboard.clearContents()
        guard pasteboard.writeObjects(items) else { return nil }
        return pasteboard.changeCount
    }
}
