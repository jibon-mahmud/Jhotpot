import ClipFlowCore
import SwiftUI

/// The panel: search field, filter chips, list + preview, footer with shortcut hints.
/// (No @State anywhere: it is an Xcode-only macro in the macOS 27 SDK. State lives in the view model.)
struct PanelRootView: View {
    @ObservedObject var model: PanelViewModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var history: HistoryController
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            PanelGrabber()
            SearchBar(model: model, focused: $searchFocused)
            FilterBar(model: model)
            Divider()
            if let problem = history.storageProblem {
                Banner(symbol: "exclamationmark.triangle", text: problem)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            if model.isSelecting {
                BulkBar(model: model)
            } else {
                FooterBar(model: model)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            WindowResizeGrip()
                .frame(width: 14, height: 14)
                .help(String(localized: "Drag to resize"))
        }
        .onAppear { searchFocused = true }
        .onChange(of: model.focusRequest) { searchFocused = true }
    }

    @ViewBuilder
    private var content: some View {
        if model.results.isEmpty {
            EmptyStateView(model: model, isLoaded: history.isLoaded)
        } else if model.isPreviewExpanded, let item = model.selectedItem {
            PreviewPane(item: item, history: history, settings: settings, query: model.searchQuery, expanded: true)
        } else {
            // Responsive: the layout follows the panel's live size while you resize it.
            GeometryReader { geometry in
                let width = geometry.size.width
                // Below ~560 pt the preview pane makes the list too cramped, so it hides automatically.
                let showPreview = settings.previewPane && width >= 560
                HStack(spacing: 0) {
                    ClipListView(model: model, settings: settings, history: history)
                        .frame(width: showPreview ? max(260, width * 0.52) : width)
                    if showPreview {
                        Divider()
                        if let item = model.selectedItem {
                            PreviewPane(item: item, history: history, settings: settings, query: model.searchQuery, expanded: false)
                        } else {
                            Color.clear
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Search

private struct SearchBar: View {
    @ObservedObject var model: PanelViewModel
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(Color.secondaryText)
                .accessibilityHidden(true)
            TextField(String(localized: "Search clipboard history"), text: $model.query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused(focused)
                .accessibilityLabel(String(localized: "Search clipboard history"))
                .accessibilityHint(String(localized: "Type to filter. Use the up and down arrows to choose an item, then press Return to paste."))
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear search"))
            }
            Button {
                model.requestMinimize()
            } label: {
                Image(systemName: "minus.circle")
                    .font(.title3)
                    .foregroundStyle(Color.secondaryText)
            }
            .buttonStyle(.plain)
            .help(String(localized: "Minimize to a small bubble (⌥M). Click the bubble to bring the panel back."))
            .accessibilityLabel(String(localized: "Minimize panel to bubble"))
            Button {
                model.togglePinnedOverlay()
            } label: {
                Image(systemName: model.isPinnedOverlay ? "pin.circle.fill" : "pin.circle")
                    .font(.title3)
                    .foregroundStyle(model.isPinnedOverlay ? Color.accentColor : Color.secondaryText)
            }
            .buttonStyle(.plain)
            .help(model.isPinnedOverlay
                  ? String(localized: "Unpin: close the panel again after pasting (⌥P)")
                  : String(localized: "Pin: keep the panel open over other apps while you work (⌥P)"))
            .accessibilityLabel(model.isPinnedOverlay ? String(localized: "Unpin panel") : String(localized: "Pin panel as overlay"))
            .accessibilityValue(model.isPinnedOverlay ? String(localized: "Pinned") : String(localized: "Not pinned"))
            Button {
                model.requestCloseCompletely()
            } label: {
                Image(systemName: "xmark.circle")
                    .font(.title3)
                    .foregroundStyle(Color.secondaryText)
            }
            .buttonStyle(.plain)
            .help(String(localized: "Close the panel completely (no bubble)"))
            .accessibilityLabel(String(localized: "Close panel"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 10)
        // Empty space around the field drags the panel.
        .background(WindowDragHandle())
    }
}

// MARK: - Filters

private struct FilterBar: View {
    @ObservedObject var model: PanelViewModel

    var body: some View {
        // Titles when they fit, icons only in a narrow panel.
        ViewThatFits(in: .horizontal) {
            chips(iconOnly: false)
            chips(iconOnly: true)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Filters"))
        .accessibilityHint(String(localized: "Press Tab to switch filters."))
    }

    private func chips(iconOnly: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(model.availableFilters) { filter in
                FilterChip(filter: filter, isSelected: model.filter == filter, iconOnly: iconOnly) {
                    model.filter = filter
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct FilterChip: View {
    let filter: PanelFilter
    let isSelected: Bool
    let iconOnly: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if iconOnly {
                    Label(filter.title, systemImage: filter.symbol).labelStyle(.iconOnly)
                } else {
                    Label(filter.title, systemImage: filter.symbol).labelStyle(.titleAndIcon)
                }
            }
                .font(.callout.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    Capsule().fill(isSelected ? Color(nsColor: .controlAccentColor) : Color.primary.opacity(0.07))
                )
                .overlay(
                    // A visible outline on the selected chip, so selection never relies on color alone.
                    Capsule().strokeBorder(isSelected ? Color.primary.opacity(0.35) : Color.clear, lineWidth: 1)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(filter.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityLabel(String(localized: "\(filter.title) filter"))
    }
}

// MARK: - Footer

private struct FooterBar: View {
    @ObservedObject var model: PanelViewModel
    @ObservedObject private var shortcuts = ShortcutStore.shared

    var body: some View {
        HStack(spacing: 12) {
            // As many hints as fit the current width.
            ViewThatFits(in: .horizontal) {
                hints(full: true)
                hints(full: false)
                Color.clear.frame(width: 0, height: 0)
            }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            if model.canSelect {
                Button {
                    model.enterSelectMode(checking: model.selectedID)
                } label: {
                    Label(String(localized: "Select"), systemImage: "checkmark.circle")
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Select several items to delete them together (⌘-click or ⇧↑↓ also work)"))
                .accessibilityLabel(String(localized: "Select items for bulk delete"))
            }
            Button {
                model.onRequestClearAll?()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Clear history…"))
            .accessibilityLabel(String(localized: "Clear history"))
            Button {
                model.onRequestSettings?()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Settings (⌘,)"))
            .accessibilityLabel(String(localized: "Settings"))
        }
        .font(.caption)
        .foregroundStyle(Color.secondaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(WindowDragHandle())
    }

    private func hints(full: Bool) -> some View {
        HStack(spacing: 12) {
            Hint(keys: "↩", label: String(localized: "Paste"))
            if full, let plain = shortcuts.shortcut(for: .pastePlainText) {
                Hint(keys: plain.displayString, label: String(localized: "Plain text"))
            }
            Hint(keys: "⌥↩", label: String(localized: "Copy"))
            if full, model.settings.pinnedEnabled, let pin = shortcuts.shortcut(for: .togglePin) {
                Hint(keys: pin.displayString, label: String(localized: "Pin"))
            }
            Hint(keys: "⌥P", label: model.isPinnedOverlay ? String(localized: "Unpin panel") : String(localized: "Keep open"))
            Hint(keys: "⌥M", label: String(localized: "Minimize"))
        }
        .fixedSize()
    }
}

/// Replaces the footer in select mode: count, Select All, Delete…, Done, then an inline confirmation.
/// (An alert window would take focus away and close the panel, so confirmation happens here.)
private struct BulkBar: View {
    @ObservedObject var model: PanelViewModel

    var body: some View {
        HStack(spacing: 10) {
            if model.isConfirmingBulkDelete {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(confirmText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(String(localized: "Cancel")) { model.cancelBulkDelete() }
                    .help(String(localized: "Esc"))
                Button(role: .destructive) {
                    model.confirmBulkDelete()
                } label: {
                    Text(String(localized: "Delete \(model.checkedCount)"))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .help(String(localized: "Return"))
            } else {
                Label(String(localized: "\(model.checkedCount) selected"), systemImage: "checkmark.circle")
                    .labelStyle(.titleAndIcon)
                    .monospacedDigit()
                Button(model.allVisibleChecked ? String(localized: "Deselect All") : String(localized: "Select All")) {
                    model.allVisibleChecked ? model.uncheckAll() : model.checkAllVisible()
                }
                .help(String(localized: "⌘A"))
                Spacer(minLength: 8)
                Button {
                    model.requestBulkDelete()
                } label: {
                    Label(String(localized: "Delete…"), systemImage: "trash")
                }
                .disabled(model.checkedCount == 0)
                .help(String(localized: "Delete the checked items (⌘⌫)"))
                Button(String(localized: "Done")) { model.exitSelectMode() }
                    .help(String(localized: "Esc"))
            }
        }
        .controlSize(.small)
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(model.isConfirmingBulkDelete ? Color.red.opacity(0.12) : Color.accentColor.opacity(0.08))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Bulk actions"))
    }

    private var confirmText: String {
        let count = model.checkedCount
        let pinned = model.checkedPinnedCount
        let base = String(localized: "Delete \(count) item(s) permanently? This can't be undone.")
        return pinned > 0 ? base + " " + String(localized: "Includes \(pinned) pinned.") : base
    }
}

private struct Hint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.caption.weight(.semibold).monospaced())
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            Text(label)
        }
    }
}

// MARK: - Empty states and banners

private struct EmptyStateView: View {
    @ObservedObject var model: PanelViewModel
    let isLoaded: Bool

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.secondaryText)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(Color.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .padding()
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        if !model.query.isEmpty { return "magnifyingglass" }
        if model.filter == .snippets { return model.filter.symbol }
        if !model.hasAnyHistory { return "list.clipboard" }
        return model.filter.symbol
    }

    private var title: String {
        if !isLoaded { return String(localized: "Loading…") }
        if !model.query.isEmpty { return String(localized: "No results") }
        if !model.hasAnyHistory && model.filter != .snippets { return String(localized: "No history yet") }
        switch model.filter {
        case .pinned: return String(localized: "No pinned items")
        case .snippets: return String(localized: "No snippets yet")
        default: return String(localized: "Nothing here")
        }
    }

    private var message: String {
        if !model.query.isEmpty {
            return String(localized: "Nothing in your history matches “\(model.query)”.")
        }
        if model.settings.isPaused {
            return String(localized: "Capturing is paused. Resume it from the menu bar icon.")
        }
        if !model.hasAnyHistory && model.filter != .snippets {
            return String(localized: "Copy something with ⌘C or ⌘X and it will appear here.")
        }
        switch model.filter {
        case .pinned: return String(localized: "Press ⌘P on any item to keep it here permanently.")
        case .snippets: return String(localized: "Right-click any copied text and choose Save as Snippet, or add snippets in Settings › Snippets.")
        default: return String(localized: "Try another filter. Press Tab to switch.")
        }
    }
}

struct Banner: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(10)
        .background(Color.orange.opacity(0.15))
        .accessibilityElement(children: .combine)
    }
}
