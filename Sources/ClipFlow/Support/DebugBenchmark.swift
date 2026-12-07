#if DEBUG || CLIPFLOW_BENCHMARK
import AppKit
import ClipFlowCore
import SwiftUI

/// Debug builds only: `ClipFlow --benchmark` measures the performance targets with synthetic data
/// (never real history) and prints a table.
@MainActor
enum DebugBenchmark {
    static func runIfRequested() -> Bool {
        guard CommandLine.arguments.contains("--benchmark") else { return false }
        _ = NSApplication.shared
        #if DEBUG
        print("Jhotpot benchmark (DEBUG build, synthetic data; release is much faster)\n")
        #else
        print("Jhotpot benchmark (optimized build, synthetic data)\n")
        #endif
        print("first = first-ever panel render (prewarmed at launch in the app), reopen = hotkey on a warm panel,")
        print("key = average per typed character, store = decrypt + load whole history from disk\n")
        print(String(format: "%-6@ %8@ %8@ %9@ %9@ %8@ %9@ %7@", "items", "load", "index", "first", "reopen", "key", "store", "mem MB"))
        let counts = ProcessInfo.processInfo.environment["BENCH_COUNTS"]?.split(separator: ",").compactMap { Int($0) }
        for count in counts ?? [200, 1_000, 5_000] {
            run(count: count)
        }
        return true
    }

    private static func run(count: Int) {
        let defaults = UserDefaults(suiteName: "dev.clipflow.benchmark")!
        defaults.removePersistentDomain(forName: "dev.clipflow.benchmark")
        let settings = AppSettings(defaults: defaults)
        settings.maxItems = 10_000
        if ProcessInfo.processInfo.environment["BENCH_NOPREVIEW"] != nil { settings.previewPane = false }
        let history = HistoryController(settings: settings, frontmost: FrontmostAppTracker())
        let items = makeItems(count)
        let clock = ContinuousClock()

        let load = clock.measure { history.debugInject(items) }

        let snippets = SnippetStore()
        var model: PanelViewModel!
        let index = clock.measure {
            model = PanelViewModel(history: history, settings: settings, snippets: snippets)
            model.prepareForShow()
        }

        // First render of the panel in a real (off-screen) window: what the user waits for after the hotkey.
        let size = settings.panelSize.size
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let render = clock.measure {
            let host = NSHostingView(rootView: PanelRootView(model: model, settings: settings, history: history))
            host.frame = NSRect(origin: .zero, size: size)
            window.contentView = host
            window.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            host.display()
        }

        if ProcessInfo.processInfo.environment["BENCH_DETAIL"] != nil {
            var filterOnly = Duration.zero
            for i in 1...7 { filterOnly += clock.measure { model.query = String("item 12".prefix(i)) } }
            model.query = ""
            window.contentView?.layoutSubtreeIfNeeded()
            var layoutOnly = Duration.zero
            for i in 1...7 {
                model.query = String("item 12".prefix(i))
                layoutOnly += clock.measure { window.contentView?.layoutSubtreeIfNeeded() }
            }
            model.query = ""
            window.contentView?.layoutSubtreeIfNeeded()
            var displayOnly = Duration.zero
            for i in 1...7 {
                model.query = String("item 12".prefix(i))
                window.contentView?.layoutSubtreeIfNeeded()
                displayOnly += clock.measure { window.contentView?.display() }
            }
            model.query = ""
            window.contentView?.layoutSubtreeIfNeeded()
            print(String(format: "  detail %d: filter %.2fms  layout %.2fms  display %.2fms per key (previewPane=%@)",
                         count, ms(filterOnly) / 7, ms(layoutOnly) / 7, ms(displayOnly) / 7, settings.previewPane ? "on" : "off"))
        }

        // Typing a query character by character (each keystroke re-filters the whole history).
        let query = "item 12"
        var keystrokes = Duration.zero
        for i in 1...query.count {
            keystrokes += clock.measure {
                model.query = String(query.prefix(i))
                window.contentView?.layoutSubtreeIfNeeded()
            }
        }
        window.orderOut(nil)

        // Reopening a warm panel (what every hotkey press after launch costs).
        let reopen = clock.measure {
            model.prepareForShow()
            window.orderFrontRegardless()
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.display()
        }
        window.orderOut(nil)

        // Encrypted store: save then load everything (launch cost).
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipflow-bench-\(UUID().uuidString)")
        var storeLoad = Duration.zero
        if let store = try? EncryptedStore(directory: dir, keyProvider: StaticKeyProvider()) {
            let semaphore = DispatchSemaphore(value: 0)
            let box = DurationBox()
            Task.detached {
                for item in items { try? await store.save(item) }
                let start = ContinuousClock.now
                _ = await store.loadAll()
                box.value = ContinuousClock.now - start
                semaphore.signal()
            }
            while semaphore.wait(timeout: .now()) == .timedOut {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            storeLoad = box.value
        }
        try? FileManager.default.removeItem(at: dir)

        print(String(format: "%-6d %6.1fms %6.1fms %7.1fms %7.1fms %6.1fms %7.1fms %7.1f",
                     count, ms(load), ms(index), ms(render), ms(reopen), ms(keystrokes) / Double(query.count), ms(storeLoad), memoryMB()))
    }

    private final class DurationBox: @unchecked Sendable { var value = Duration.zero }

    private static func ms(_ d: Duration) -> Double {
        Double(d.components.seconds) * 1_000 + Double(d.components.attoseconds) / 1e15
    }

    private static func makeItems(_ count: Int) -> [ClipItem] {
        let now = Date()
        let long = String(repeating: "Lorem ipsum dolor sit amet, consectetur adipiscing elit. ", count: 400) // ~23 KB
        return (0..<count).map { i in
            let kind: ClipKind
            let content: ClipContent
            switch i % 10 {
            case 0:
                kind = .text; content = ClipContent(plainText: "Long document \(i)\n" + long)
            case 1:
                kind = .link; content = ClipContent(plainText: "https://example.com/page/\(i)", url: "https://example.com/page/\(i)")
            case 2:
                kind = .file
                content = ClipContent(files: [FileReference(path: "/Users/test/Documents/report-\(i).pdf", name: "report-\(i).pdf",
                                                            byteCount: 12_345, isDirectory: false)])
            default:
                kind = .text; content = ClipContent(plainText: "Clipboard item \(i): some ordinary copied words, café résumé")
            }
            let date = now.addingTimeInterval(-Double(i) * 30)
            let meta = ClipMetadata(kind: kind, createdAt: date, lastUsedAt: date,
                                    source: SourceApp(bundleIdentifier: "com.apple.Safari", name: "Safari"),
                                    isPinned: i % 97 == 0, byteCount: content.plainText?.utf8.count ?? 0)
            return ClipItem(metadata: meta, content: content, contentHash: "h\(i)")
        }
    }

    /// Physical memory footprint (what Activity Monitor shows as "Memory").
    private static func memoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
}
#endif
