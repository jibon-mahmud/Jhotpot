import AppKit
import ClipFlowCore
import SwiftUI
import UniformTypeIdentifiers

/// "Peek on hover": hovering the bubble or tab shows the most recent items beside it.
/// Click one to paste it into the app you are working in, or drag it into any app.
@MainActor
final class PeekController: ObservableObject {
    @Published private(set) var items: [ClipItem] = []
    private let history: HistoryController
    private let settings: AppSettings
    private var panel: PeekPanel?
    private var showWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var overPeek = false
    var onPick: ((ClipItem) -> Void)?

    init(history: HistoryController, settings: AppSettings) {
        self.history = history
        self.settings = settings
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Bubble hovered: show after a short pause (so passing the mouse over it does nothing).
    func bubbleHover(_ hovering: Bool, anchor: NSRect?, look: MinimizedLook, edge: TabEdge) {
        if hovering {
            hideWork?.cancel()
            guard settings.peekOnHover, let anchor, !history.items.isEmpty else { return }
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.show(anchor: anchor, look: look, edge: edge) }
            }
            showWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        } else {
            showWork?.cancel()
            scheduleHide()
        }
    }

    fileprivate func peekHover(_ inside: Bool) {
        overPeek = inside
        if inside { hideWork?.cancel() } else { scheduleHide() }
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { if self?.overPeek != true { self?.hideNow() } }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func hideNow() {
        showWork?.cancel()
        hideWork?.cancel()
        overPeek = false
        panel?.orderOut(nil)
    }

    private func show(anchor: NSRect, look: MinimizedLook, edge: TabEdge) {
        items = Array(history.items.prefix(settings.peekCount))
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.sharingType = settings.hideFromScreenSharing ? .none : .readOnly
        panel.appearance = settings.appearance.nsAppearance
        let size = NSSize(width: 260, height: CGFloat(34 + items.count * 34))
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame
        var origin: NSPoint
        if look == .tab && edge == .bottom {
            origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.maxY + 8)       // above a bottom tab
        } else if look == .tab && edge == .left {
            origin = NSPoint(x: anchor.maxX + 8, y: anchor.midY - size.height / 2)      // right of a left tab
        } else {
            origin = NSPoint(x: anchor.minX - size.width - 8, y: anchor.midY - size.height / 2)
            if origin.x < area.minX { origin.x = anchor.maxX + 8 }                      // no room on the left
        }
        panel.setFrame(MinimizedBubble.clamp(NSRect(origin: origin, size: size), to: area), display: true)
        panel.orderFrontRegardless()
    }

    private func makePanel() -> PeekPanel {
        let panel = PeekPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 140),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        let effect = NSVisualEffectView()
        DisplayAccessibility.apply(to: effect, material: .hudWindow)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]
        let host = FirstClickHostingView(rootView: PeekView(controller: self, history: history))
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        panel.contentView = effect
        host.frame = effect.bounds
        return panel
    }

    fileprivate func pick(_ item: ClipItem) {
        hideNow()
        onPick?(item)
    }
}

/// Becomes key only on a click (so SwiftUI rows act on the first click); non-activating, so the app
/// you are typing in stays frontmost.
private final class PeekPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if !isKeyWindow, event.type == .leftMouseDown { makeKey() }
        super.sendEvent(event)
    }
}

private struct PeekView: View {
    @ObservedObject var controller: PeekController
    let history: HistoryController

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Recent · click to paste, or drag into any app")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 8)
                .padding(.top, 6)
            ForEach(Array(controller.items.enumerated()), id: \.element.id) { index, item in
                PeekRow(item: item, number: index + 1, history: history) { controller.pick(item) }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onHover { controller.peekHover($0) }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Recent items"))
    }
}

private struct PeekRow: View {
    let item: ClipItem
    let number: Int
    let history: HistoryController
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.kind.symbol)
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(item.previewLine)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("⌥\(number)")
                .font(.caption.monospaced())
                .foregroundStyle(.white.opacity(0.7))
        }
        .font(.callout)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(hover.on ? Color(nsColor: .selectedContentBackgroundColor) : .clear))
        .contentShape(Rectangle())
        .onHover { hover.on = $0 }
        .onTapGesture(perform: action)
        .onDrag { ClipDragProvider.provider(for: item, history: history) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.kind.spokenName), \(item.previewLine)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(String(localized: "Press to paste. Drag to drop into another app."))
    }
}

@MainActor
final class HoverState: ObservableObject {
    @Published var on = false
}

/// Drag an item out of Jhotpot into any app: text as text, links as URL + text, images as image data
/// (decrypted in memory on demand, never written to disk), files as the file itself.
enum ClipDragProvider {
    private struct UncheckedSendable<T>: @unchecked Sendable { let value: T }

    @MainActor
    static func provider(for item: ClipItem, history: HistoryController) -> NSItemProvider {
        switch item.kind {
        case .text:
            return NSItemProvider(object: (item.content.plainText ?? "") as NSString)
        case .link:
            let provider = NSItemProvider(object: (item.content.plainText ?? item.content.url ?? "") as NSString)
            if let string = item.content.url, let url = URL(string: string) {
                provider.registerObject(url as NSURL, visibility: .all)
            }
            return provider
        case .file:
            if let first = item.content.files.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
               let provider = NSItemProvider(contentsOf: first.url) {
                return provider
            }
            return NSItemProvider(object: item.content.files.map(\.path).joined(separator: "\n") as NSString)
        case .image:
            let provider = NSItemProvider()
            let type = item.content.imageType ?? UTType.png.identifier
            let id = item.id
            provider.registerDataRepresentation(forTypeIdentifier: type, visibility: .all) { completion in
                let done = UncheckedSendable(value: completion)
                Task { @MainActor in
                    let data = await history.imageData(for: id)
                    done.value(data, data == nil ? CocoaError(.fileReadNoSuchFile) : nil)
                }
                return nil
            }
            provider.suggestedName = "Jhotpot image"
            return provider
        }
    }
}
