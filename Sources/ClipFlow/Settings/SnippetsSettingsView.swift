import AppKit
import ClipFlowCore
import SwiftUI
import UniformTypeIdentifiers

/// View-local state for the snippet manager (instead of @State, which needs Xcode's macro plugin).
@MainActor
final class SnippetEditorModel: ObservableObject {
    @Published var selection: UUID?
    /// nil = all folders.
    @Published var folderFilter: String?
    @Published var message: String?
}

struct SnippetsSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: SnippetStore
    @ObservedObject var expansion: TextExpansionService
    @StateObject private var editor = SnippetEditorModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            featureToggles
            Divider()
            HStack(alignment: .top, spacing: 12) {
                listColumn
                    .frame(width: 230)
                Divider()
                editorColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .disabled(!settings.snippetsEnabled)
            .opacity(settings.snippetsEnabled ? 1 : 0.5)
            Divider()
            HStack(spacing: 8) {
                Button(String(localized: "Import…")) { importSnippets() }
                Button(String(localized: "Export…")) { exportSnippets() }
                    .disabled(store.snippets.isEmpty)
                if let message = editor.message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
            }
        }
        .padding(20)
        .frame(width: SettingsLayout.width, height: SettingsLayout.height)
        .onAppear {
            expansion.refreshPermission()
            if editor.selection == nil { editor.selection = store.snippets.first?.id }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            expansion.refreshPermission()
        }
    }

    // MARK: Feature toggles

    private var featureToggles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(String(localized: "Enable snippets"), isOn: $settings.snippetsEnabled)
            Toggle(String(localized: "Expand abbreviations as I type (text expansion)"), isOn: $settings.textExpansionEnabled)
                .disabled(!settings.snippetsEnabled)
            if settings.textExpansionEnabled && settings.snippetsEnabled {
                VStack(alignment: .leading, spacing: 6) {
                    Text("When you type a snippet's abbreviation (for example ;mail) in any app, Jhotpot replaces it with the snippet. This needs Input Monitoring so Jhotpot can notice the abbreviation. Only the last few typed characters are kept, in memory only, never saved or logged, and nothing is observed in password fields.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        PermissionBadge(
                            granted: expansion.inputMonitoringGranted,
                            grantedText: String(localized: "Input Monitoring allowed"),
                            missingText: String(localized: "Input Monitoring not allowed")
                        )
                        if !expansion.inputMonitoringGranted {
                            Button(String(localized: "Allow Input Monitoring…")) { expansion.requestInputMonitoring() }
                        } else if !expansion.isRunning {
                            Text("Quit and reopen Jhotpot to start expansion.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        PermissionBadge(
                            granted: AXIsProcessTrusted(),
                            grantedText: String(localized: "Accessibility allowed"),
                            missingText: String(localized: "Accessibility needed to type the snippet")
                        )
                    }
                }
                .padding(.leading, 20)
            }
        }
    }

    // MARK: List

    private var visibleSnippets: [Snippet] {
        guard let folder = editor.folderFilter else { return store.snippets }
        return store.snippets.filter { $0.trimmedFolder == folder }
    }

    private var listColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(String(localized: "Folder"), selection: $editor.folderFilter) {
                Text("All folders").tag(String?.none)
                ForEach(store.folders, id: \.self) { folder in
                    Text(folder).tag(String?.some(folder))
                }
            }
            .labelsHidden()

            List(selection: $editor.selection) {
                ForEach(visibleSnippets) { snippet in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snippet.title.isEmpty ? String(localized: "Untitled") : snippet.title)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if let abbreviation = snippet.validAbbreviation {
                                Text(abbreviation).font(.caption.monospaced())
                            }
                            if let folder = snippet.trimmedFolder {
                                Label(folder, systemImage: "folder").font(.caption)
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                    .tag(snippet.id)
                    .accessibilityElement(children: .combine)
                }
                .onMove(perform: editor.folderFilter == nil ? { store.move(fromOffsets: $0, toOffset: $1) } : nil)
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .accessibilityLabel(String(localized: "Snippets"))

            HStack(spacing: 4) {
                Button {
                    let snippet = store.addNew(folder: editor.folderFilter)
                    editor.selection = snippet.id
                } label: { Image(systemName: "plus") }
                    .help(String(localized: "Add snippet"))
                    .accessibilityLabel(String(localized: "Add snippet"))
                Button {
                    deleteSelected()
                } label: { Image(systemName: "minus") }
                    .disabled(editor.selection == nil)
                    .help(String(localized: "Delete snippet"))
                    .accessibilityLabel(String(localized: "Delete snippet"))
                Spacer()
                Button {
                    if let id = editor.selection { store.move(id, by: -1) }
                } label: { Image(systemName: "chevron.up") }
                    .disabled(editor.selection == nil || editor.folderFilter != nil)
                    .help(String(localized: "Move up"))
                    .accessibilityLabel(String(localized: "Move up"))
                Button {
                    if let id = editor.selection { store.move(id, by: 1) }
                } label: { Image(systemName: "chevron.down") }
                    .disabled(editor.selection == nil || editor.folderFilter != nil)
                    .help(String(localized: "Move down"))
                    .accessibilityLabel(String(localized: "Move down"))
            }
            .buttonStyle(.borderless)
        }
    }

    // MARK: Editor

    @ViewBuilder
    private var editorColumn: some View {
        if let id = editor.selection, let snippet = store.snippet(id: id) {
            Form {
                TextField(String(localized: "Title"), text: binding(id, \.title))
                TextField(String(localized: "Abbreviation"), text: Binding(
                    get: { store.snippet(id: id)?.abbreviation ?? "" },
                    set: { value in store.update(id) { $0.abbreviation = value.isEmpty ? nil : value } }
                ), prompt: Text("e.g. ;mail"))
                if let warning = abbreviationWarning(for: snippet) {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                TextField(String(localized: "Folder"), text: Binding(
                    get: { store.snippet(id: id)?.folder ?? "" },
                    set: { value in store.update(id) { $0.folder = value.isEmpty ? nil : value } }
                ), prompt: Text("Optional"))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Content")
                    TextEditor(text: binding(id, \.content))
                        .font(.body)
                        .frame(minHeight: 160)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.35)))
                        .accessibilityLabel(String(localized: "Snippet content"))
                }
            }
            .formStyle(.columns)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "text.badge.plus")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(store.snippets.isEmpty ? String(localized: "No snippets yet") : String(localized: "Select a snippet to edit it"))
                    .font(.headline)
                Text("Add one with the + button, or right-click copied text in the clipboard panel and choose Save as Snippet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func binding(_ id: UUID, _ keyPath: WritableKeyPath<Snippet, String>) -> Binding<String> {
        Binding(
            get: { store.snippet(id: id)?[keyPath: keyPath] ?? "" },
            set: { value in store.update(id) { $0[keyPath: keyPath] = value } }
        )
    }

    private func abbreviationWarning(for snippet: Snippet) -> String? {
        guard let abbreviation = snippet.abbreviation, !abbreviation.isEmpty else { return nil }
        if !Snippet.isValidAbbreviation(abbreviation) {
            return String(localized: "Use 2 to 32 characters without spaces. Starting with a symbol like ; avoids accidental expansion.")
        }
        if let other = store.abbreviationConflict(abbreviation, excluding: snippet.id) {
            return String(localized: "Already used by “\(other.title)”. Only one of them will expand.")
        }
        return nil
    }

    // MARK: Actions

    private func deleteSelected() {
        guard let id = editor.selection, let snippet = store.snippet(id: id) else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete “\(snippet.title)”?")
        alert.informativeText = String(localized: "This cannot be undone.")
        alert.addButton(withTitle: String(localized: "Delete"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let index = visibleSnippets.firstIndex { $0.id == id } ?? 0
        store.delete(id)
        let remaining = visibleSnippets
        editor.selection = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
    }

    private func importSnippets() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose a Jhotpot snippets file (JSON).")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try SnippetIO.importJSON(Data(contentsOf: url))
            let result = store.importSnippets(imported)
            var parts = [String(localized: "Imported \(result.added) snippet(s).")]
            if result.skippedDuplicates > 0 { parts.append(String(localized: "\(result.skippedDuplicates) duplicate(s) skipped.")) }
            if result.clearedAbbreviations > 0 {
                parts.append(String(localized: "\(result.clearedAbbreviations) abbreviation(s) were already in use and were removed."))
            }
            editor.message = parts.joined(separator: " ")
        } catch {
            editor.message = String(localized: "That file is not a Jhotpot snippets file.")
        }
        AccessibilityAnnouncer.announce(editor.message ?? "")
    }

    private func exportSnippets() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Jhotpot Snippets.json"
        panel.message = String(localized: "The exported file is not encrypted. It contains only snippets, never clipboard history.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SnippetIO.exportJSON(store.snippets).write(to: url, options: .atomic)
            editor.message = String(localized: "Exported \(store.snippets.count) snippet(s).")
        } catch {
            editor.message = String(localized: "Export failed. Choose another location.")
        }
        AccessibilityAnnouncer.announce(editor.message ?? "")
    }
}

/// Permission status as icon + text (never color alone).
struct PermissionBadge: View {
    let granted: Bool
    let grantedText: String
    let missingText: String

    var body: some View {
        Label(granted ? grantedText : missingText,
              systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(granted ? Color.green : Color.secondary)
    }
}
