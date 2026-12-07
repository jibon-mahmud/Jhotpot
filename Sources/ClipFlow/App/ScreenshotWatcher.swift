import AppKit
import ClipFlowCore
import Combine
import os

/// Adds new screenshots to ClipFlow: watches the screenshot folder and, for each new image file
/// (⌘⇧3, ⌘⇧4, ⌘⇧5 or any tool saving there), adds it to the history and optionally puts it on the
/// clipboard so ⌘V pastes it right away. The file itself is never modified, moved or deleted.
///
/// Only the folder's change notifications are observed (a kqueue on the folder, no polling), and only
/// files that appear after watching started are picked up. Files are read, never opened or executed.
@MainActor
final class ScreenshotWatcher {
    private let settings: AppSettings
    private let history: HistoryController
    private let log = Logger(subsystem: AppInfo.bundleIdentifier, category: "screenshots")
    private var source: DispatchSourceFileSystemObject?
    private var watchedFolder: URL?
    private var handled: Set<String> = []
    private var cancellables: Set<AnyCancellable> = []

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif"]
    private static let screenshotSource = SourceApp(bundleIdentifier: "com.apple.screencaptureui", name: "Screenshot")

    init(settings: AppSettings, history: HistoryController) {
        self.settings = settings
        self.history = history
    }

    func start() {
        settings.objectWillChange
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reconcile() }
            .store(in: &cancellables)
        reconcile()
    }

    /// The folder macOS saves screenshots to (System Screenshot app › Options › Save to).
    static var systemScreenshotFolder: URL {
        let prefs = UserDefaults(suiteName: "com.apple.screencapture")
        if let path = prefs?.string(forKey: "location"), !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    var currentFolder: URL {
        settings.screenshotFolder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Self.systemScreenshotFolder
    }

    private func reconcile() {
        guard settings.captureScreenshots else { stop(); return }
        let folder = currentFolder.standardizedFileURL
        if folder == watchedFolder, source != nil { return }
        stop()
        watch(folder)
    }

    private func watch(_ folder: URL) {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else {
            log.error("screenshot folder unavailable")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.folderChanged() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        watchedFolder = folder
        // Everything already in the folder is old; any file that appears from now on is new.
        // (Dates aren't reliable: copied or moved files keep their original creation date.)
        handled = Set(imageFiles(in: folder).map(\.path))
        log.info("watching screenshot folder")
    }

    #if DEBUG
    var debugIsWatching: Bool { source != nil }
    #endif

    private func stop() {
        source?.cancel()
        source = nil
        watchedFolder = nil
    }

    /// Something in the folder changed: look for new, finished image files.
    private func folderChanged() {
        guard let folder = watchedFolder, !settings.isPaused else { return }
        for url in imageFiles(in: folder) where !handled.contains(url.path) {
            handled.insert(url.path)
            Task { await self.add(url) }
        }
    }

    /// Visible, regular image files directly in the folder (hidden temp files are skipped until renamed).
    private func imageFiles(in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                                   options: [.skipsHiddenFiles])) ?? []
        return files.filter { url in
            Self.imageExtensions.contains(url.pathExtension.lowercased())
                && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    /// Waits until the file is completely written, then adds it.
    private func add(_ url: URL) async {
        var lastSize = -1
        for _ in 0..<20 { // up to ~4 s
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
            if size > 0 && size == lastSize { break }
            lastSize = size
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard lastSize > 0 else { return }
        guard lastSize <= settings.captureSettings.maxBinaryBytes else {
            Toast.show(String(localized: "Screenshot too large for Jhotpot (over the image size limit)."),
                       symbol: "exclamationmark.triangle")
            return
        }
        // Read off the main thread: full-screen Retina screenshots can be several megabytes.
        guard let data = await Task.detached(priority: .userInitiated, operation: { try? Data(contentsOf: url) }).value,
              !data.isEmpty else { return }

        let type = Self.pasteboardType(for: url.pathExtension.lowercased())
        let clip = ClipCapturer.imageClip(data: data, type: type, source: Self.screenshotSource)
        history.add(clip)

        if settings.screenshotsToClipboard {
            let item = NSPasteboardItem()
            item.setData(data, forType: NSPasteboard.PasteboardType(type))
            // Tagged as ClipFlow's own so the monitor doesn't add it a second time.
            item.setData(Data(), forType: NSPasteboard.PasteboardType(PasteboardTypes.ownMarker))
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if pasteboard.writeObjects([item]) { history.monitor?.markOwnChange(pasteboard.changeCount) }
        }
        Toast.show(settings.screenshotsToClipboard
                   ? String(localized: "Screenshot added. Press ⌘V to paste.")
                   : String(localized: "Screenshot added to Jhotpot"),
                   symbol: "camera.viewfinder")
        log.info("screenshot added")
    }

    private static func pasteboardType(for ext: String) -> String {
        switch ext {
        case "jpg", "jpeg": PasteboardTypes.jpeg
        case "tiff", "tif": PasteboardTypes.tiff
        case "heic": "public.heic"
        default: PasteboardTypes.png
        }
    }
}
