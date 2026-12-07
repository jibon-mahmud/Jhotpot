# Jhotpot: technical guide

The user-facing overview is in the [README](../README.md). This page covers building, the security model and internals.

A fast, private clipboard history for macOS that lives in your menu bar, similar in spirit to Windows' Win+V panel.
Press **Option+V** (⌥V), pick something you copied earlier, and it is pasted straight into the field you were typing in.

Built with only the Command Line Tools (no Xcode).

## Privacy in one paragraph

All data stays on this Mac. Jhotpot has **no network code**: no analytics, telemetry, crash reporting, update
checks, link previews or cloud sync. History and snippets are encrypted at rest with AES-256-GCM, using a key kept
in your macOS Keychain. Copies from password managers and items marked as concealed by the copying app are never
stored. `scripts/audit.sh` checks all of this automatically.

## What it does

- **Captures** text (plain and rich), links, images (PNG, TIFF, JPEG) and files/folders whenever you copy (⌘C) or
  cut (⌘X). The same content copied again moves to the top instead of being duplicated. Each item remembers the app
  it came from and when.
- **Panel** (⌥V): Spotlight-style, opens over any app (including full-screen apps, on the screen with the pointer)
  without taking focus away from your text field. Search as you type (case- and accent-insensitive), filter by
  type, preview the selected item, and paste with Return or a click.
- **Pastes for you:** the item goes back on the clipboard in its original formats and Jhotpot types ⌘V into the
  app you were using. Variants: plain text (⇧↩), copy only (⌥↩), quick paste ⌃1…⌃9.
- **Screenshots:** every new screenshot (⌘⇧3, ⌘⇧4, ⌘⇧5) saved in your screenshot folder is added to Jhotpot and
  put on the clipboard, so ⌘V pastes it right away; the file is kept.
- **Move, resize, pin:** drag the panel by its top bar, resize it from any edge or corner (the layout adapts), and
  it reopens where you left it. **⌥P** pins it as a floating overlay that stays open while you work in other apps.
- **Pinned items** stay at the top and are never removed by limits.
- **Snippets** are saved text blocks with optional folders and abbreviations; **text expansion** (opt-in) replaces
  an abbreviation such as `;sig` as you type.
- **Settings** for everything, with an on/off switch for every optional feature.

## Requirements

- macOS 15 (Sequoia) or newer, Apple Silicon or Intel.
- **Command Line Tools only.** Xcode is not needed:

  ```bash
  xcode-select --install
  ```

## Build, install, run

```bash
scripts/setup_signing.sh        # one time: stable local signing identity (keeps permissions across rebuilds)
scripts/install.sh --rebuild    # universal build, copy to /Applications, launch
```

| Script | What it does |
|---|---|
| `scripts/build_app.sh` | Universal release build (arm64 + x86_64, falls back to this Mac's architecture) → `build/Jhotpot.app`. `--native` builds only this Mac's architecture, faster. |
| `scripts/install.sh` | Copies the app to `/Applications` and launches it (`--rebuild` builds first). |
| `scripts/run.sh` | Development loop: native build, stop the running copy, launch the new one. |
| `scripts/test.sh` | Core unit tests (Swift Testing). `JHOTPOT_KEYCHAIN_TESTS=1` also exercises the real Keychain. |
| `scripts/smoke_test.sh` | UI smoke test: renders the panel and every Settings tab with sample data to `build/smoke/`, and checks the performance targets. |
| `scripts/audit.sh` | Security/privacy audit of the sources and the built app (no network code, no content logging, Hardened Runtime, no entitlements). |
| `scripts/setup_signing.sh` | Creates the "Jhotpot Local Signing" certificate in your login keychain (asks for your password once). |
| `scripts/make_icon.sh` | Regenerates `Resources/AppIcon.icns` from a script-drawn `.iconset`. |
| `scripts/extract_strings.py` | Regenerates `Resources/en.lproj/Localizable.strings` (`genstrings` needs Xcode). |

`build_app.sh` compiles with `swift build`, assembles `Jhotpot.app` by hand (Info.plist with `LSUIElement`,
`.strings` files, the icon), and signs it with the Hardened Runtime using the stable identity when present, otherwise
ad hoc.

### First launch

A welcome window explains the hotkey, asks for the Accessibility permission (with a plain explanation of why) and
offers to start Jhotpot at login. Click **Allow Accessibility…**, switch Jhotpot on, and the window shows a green
check. The menu bar menu always shows **Auto-paste: On/Off**.

If you ever see a Keychain prompt about "Jhotpot history encryption key", choose **Always Allow**.

## Permissions

| Permission | Needed for | Required? |
|---|---|---|
| Accessibility | Typing ⌘V into the app you were using; finding the text cursor for "near text cursor" placement | Recommended. Without it Jhotpot copies the item and shows "Copied. Press ⌘V to paste." |
| Input Monitoring | Text expansion only (noticing a typed abbreviation) | Only if you turn text expansion on. Off by default. |

No other permissions are used. Global hotkeys (Carbon `RegisterEventHotKey`) need no permission.

**How pasting works:** Jhotpot writes the item to the clipboard (tagged so it is not captured again), closes the
panel, makes sure the app you were using is frontmost, puts focus back into the field you were typing in, and
about 50 ms later posts one ⌘V keystroke. An optional setting restores your previous clipboard afterwards.

## Entitlements

**None.** The app is not sandboxed and runs with the Hardened Runtime and an empty entitlements file
(`Resources/Jhotpot.entitlements`). Accessibility and Input Monitoring are user-granted privacy permissions (TCC),
not entitlements. There is deliberately no network entitlement and no networking code.

## Security model

- **Upgrading from the earlier name:** on first launch, settings, history and the Keychain key from builds made
  before the rename are moved over automatically (`Sources/Jhotpot/App/LegacyMigration.swift`). Accessibility has to
  be allowed again once, because the app identifier changed.
- **Storage:** `~/Library/Application Support/Jhotpot/` (folder `0700`, files `0600`). Each history item has a small
  unencrypted `.meta` file (type, timestamps, source app name, pinned flag, size) and an encrypted `.payload` (text,
  rich text, URL, file paths, content hash). Images are separate encrypted `.blob` files, decrypted only when shown.
  Snippets are one encrypted `snippets.sealed` file.
- **Encryption:** AES-256-GCM (CryptoKit), fresh random nonce for every write. Tampered files fail authentication
  and are discarded.
- **Key:** generated once and stored in your login Keychain as "Jhotpot history encryption key"
  (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, never synced). If the key is deleted, old history is unreadable and
  is removed on the next launch; an unreadable snippets file is set aside (`snippets.unreadable-<date>.sealed`)
  rather than overwritten. If the Keychain is locked at launch, new items are kept in memory and saved as soon as
  the Mac is unlocked.
- **Deletion:** deleting an item overwrites its encrypted files with random bytes, then removes them. "Clear
  history" removes every item and blob (snippets are kept). On SSDs an overwrite cannot guarantee the old blocks are
  gone, which is why everything is encrypted in the first place.
- **Never stored:** copies from ignored apps (1Password, Bitwarden, Dashlane, LastPass, Keychain Access, Passwords by
  default; editable) and items marked `org.nspasteboard.ConcealedType`, `TransientType` or `AutoGeneratedType`. These
  are skipped before their content is read.
- **Sensitive-looking items** (card numbers that pass the Luhn check, API tokens with well-known prefixes, private
  keys, long random strings) are auto-deleted after 60 seconds by default, unless pinned. On by default; adjustable.
- **In memory only:** search runs over a decrypted in-memory index; thumbnails are decoded in memory; the text
  expansion buffer holds at most 48 characters. None of these is written to disk.
- **Logging:** `os.Logger` with event names and counts only. Clipboard contents, search queries and typed characters
  are never logged, not even in debug builds.
- **Untrusted content:** clipboard data is only read and classified. It is never executed, opened, rendered as a
  web page or fetched; links in previews are not clickable.
- **Screen sharing:** the panel is hidden from screen sharing and screenshots by default.

## Settings

Open Settings with ⌘, (from the panel or menu bar menu), or by opening Jhotpot again from Applications.

| Tab | What you can change |
|---|---|
| General | Launch at login, menu bar icon, panel position (screen center, near pointer, near text cursor, where I left it), Reset Position & Size, when the panel hides (minimize to bubble / close), bubble position (right/left edge, four corners, where I dragged it), panel size, appearance, source app icons, sound, export/import settings (JSON, never includes history or snippets) |
| Shortcuts | Record, clear or reset every configurable shortcut; conflicts with Jhotpot's other shortcuts, standard macOS shortcuts or other apps are shown; quick paste modifier (⌃, ⌘ or ⌥) |
| History | Screenshots (on/off, also copy to clipboard, folder), max items (50–2,000), delete items older than (never, 1, 2, 7, 30, 90, 365 days), max text and image size, which types to capture, Clear History Now |
| Privacy | Pause, concealed/transient markers, ignored apps, sensitive auto-delete (after 15 s, 30 s, 1, 2, 5 or 15 min), clear on quit, restore clipboard after paste, hide from screen sharing, mask previews, permission status |
| Features | On/off switches for pinned items, snippets, text expansion, quick paste numbers, preview pane, link detection, notifications |
| Snippets | Snippet manager (add, edit, delete, reorder, folders, JSON import/export) and text expansion |
| Minimized | Bubble or edge tab, bubble size, position, peek on hover, fade when idle, start minimized, hide in full screen, settings search |
| About | Version, author and contact links, privacy statement |

## Default shortcuts

Everything except the fixed panel keys can be changed in Settings › Shortcuts.

| Action | Shortcut |
|---|---|
| Open clipboard panel (global) | ⌥V (Option+V), changeable in Settings › Shortcuts |
| Pause/resume capturing, clear history (global) | not set (assign in Settings) |
| Paste selected item | Return (or click) |
| Paste as plain text | ⇧Return (or Shift+click) |
| Copy only, don't paste | ⌥Return (or Option+click) |
| Paste item 1–9 | ⌃1 … ⌃9 by default (⌘ or ⌥ instead, or Off, in Settings › Shortcuts); works in any app while the panel or the bubble is on screen; add ⇧ for plain text, ⌥ to copy only |
| Pin / unpin | ⌘P |
| Delete item | ⌘⌫ or ⌦ |
| Move selection | ↑ ↓ (⌘↑ / ⌘↓ first / last, Page Up / Down) |
| Next / previous filter | Tab / ⇧Tab |
| Large preview | Space (when the search field is empty) or ⌘Y |
| Pin / unpin the panel as an overlay | ⌥P (in the panel) |
| Minimize the panel to a bubble | ⌥M or the − button; click the bubble or ⌥V to restore |
| Close the panel completely | × button next to the pin |
| Bulk select | Select button, ⌘-click, ⇧↑ / ⇧↓, ⌘A (empty search) |
| Settings | ⌘, |
| Close | Esc, the hotkey again, or click outside |

Hovering selects an item. Right-click for Paste, Paste as Plain Text, Copy, Pin, Select for Bulk Delete, Save as
Snippet, Delete.

**Moving and resizing:** drag the grab bar at the top (or empty space beside the search field or in the footer) to
move the panel; drag any edge, corner or the grip at the bottom right to resize it (minimum 380×300 pt). Narrow
panels hide the preview pane and shorten the hints automatically. Jhotpot remembers the spot and size: Settings ›
General › Position switches to **Where I left it**, and **Reset Position & Size** brings back the centered default.
If the remembered spot is on a display that is no longer connected, the panel opens centered.

**Pinned overlay (⌥P):** while the panel is open, press ⌥P (or click the pin button next to the search field) to
pin it. Pinned, it floats over other apps and stays open: clicking another app doesn't hide it, and choosing an item
pastes into the app you are working in while the panel stays where it is. Esc clears the search, then hands the
keyboard back to your app. ⌥V brings keyboard focus to the pinned panel, and pressing it again hides the panel.
Press ⌥P again to unpin. Pinning lasts until you unpin it or quit Jhotpot (each launch starts unpinned). ⌥P works
only while the panel has focus, so it still types "π" in other apps.

**Minimize to a bubble:** click the minimize button (−) next to the search field, or press ⌥M, pinned or not. The
panel shrinks into a small floating Jhotpot bubble and **one click on the bubble** brings it back with the same
place, size, pin state and search, without taking keyboard focus from your app (so you can click an item and it
pastes right away). ⌥V also restores it, with the search field focused.

By default (Settings › General › **When the panel hides: Minimize to a bubble**) an unpinned panel also minimizes
to the bubble when you click outside it, paste an item, press Esc or press ⌥V again. The **×** button next to the pin
closes the panel completely (and unpins it). Choose **Close completely** in that setting to get the classic behavior
back (the minimize button still works).

The bubble sits at the right edge, centered, by default (or the left edge or any corner, chosen in Settings). **Drag
it anywhere**: it stays exactly where you drop it (kept on screen) and is remembered; Settings then shows **Where I
dragged it**, and picking a preset moves it back. **Hover it** to show a small × that removes the bubble (history is
kept; ⌥V opens the panel again). The bubble never takes focus, floats over all apps, Spaces and full-screen apps, and
is hidden from screen sharing like the panel.

**Minimized (Settings › Minimized):** the panel shrinks into a **bubble** (28–52 pt, slider) or a slim **edge tab**.
Drag the bubble anywhere; it stays where you drop it. Drag the tab and it becomes a rounded pill that turns upright near
the side edges and flat near the bottom; let go and it snaps to the nearest left, right or bottom edge, flat side
against the edge. Hover for a **peek** of the last 3 or 5 items (click one to paste, or drag it into any app); it fades
to the chosen **idle opacity** when you are not using it; **right-click** for Open, Pause/Resume capturing, Settings,
Hide and Quit. **Start minimized at login** puts Jhotpot straight into the bubble or tab, and **Hide in full screen
and presentations** (on/off) makes it step aside while a full-screen app, video or slideshow is in front. The tab has a
search box to find any of these settings. Items can also be dragged out of the panel into other apps (images are
decrypted in memory only).

**Bulk delete:** click **Select** in the panel footer (or ⌘-click a row, press ⇧↑/⇧↓, or ⌘A with an empty search).
Rows show checkboxes; click or press Space to check them, ⌘A to check everything shown. Press **Delete…** (or ⌘⌫)
and confirm in the bar (Return deletes, Esc cancels). Only visible items can be checked, so a search or filter
narrows what gets deleted. Pinned items can be bulk-deleted too; the confirmation says how many are pinned. Esc or
**Done** leaves select mode.

**⌘C, ⌘X and ⌘V are never intercepted or remapped.** They keep their native behavior; Jhotpot only observes the
clipboard. Note: on the US keyboard layout ⌥V normally types "√"; while it is Jhotpot's hotkey, the panel opens
instead. To use a different hotkey, open Settings › Shortcuts, click the "Open clipboard" shortcut and press the new
keys (↺ resets it to ⌥V). If another app already uses your chosen keys system-wide, Settings says so.

## Screenshots

Jhotpot watches the folder macOS saves screenshots to (or a folder you choose in Settings › History ›
Screenshots). Each new image file that appears there is added to the history (encrypted, source "Screenshot") and,
by default, put on the clipboard, so ⌘V pastes it immediately. The file itself is never changed, moved or deleted.
Files already in the folder when Jhotpot starts are ignored.

Recommended setup: save screenshots to a folder in your home folder, for example `~/Screenshots` (Screenshot app ›
Options › Save to › Other Location…). Jhotpot can watch such a folder without any permission and never sees your
Desktop, Documents or Downloads. Choosing one of those protected folders makes macOS ask once for access.

Only the folder's change notifications are observed (no polling), so this costs nothing while idle. Turn it off with
**Add new screenshots to Jhotpot** in Settings › History.

## Snippets and text expansion

Snippets are saved text blocks (title, content, optional folder, optional abbreviation such as `;mail`). Find them
under the **Snippets** filter in the panel and paste them like any item, or right-click copied text and choose
**Save as Snippet**. Snippets are encrypted like the history; an exported JSON file is not encrypted and never
contains history.

**Text expansion** (off by default) uses a *listen-only* event tap, which needs Input Monitoring. Only the last 48
typed characters are kept, in memory only, never written to disk or logged. The buffer is cleared on Return, Tab,
Esc, arrow keys, shortcuts, mouse clicks, app switches, sleep and screen lock, and nothing is observed while a
password field has secure input on. Replacing the abbreviation types Backspace and ⌘V (needs Accessibility) and then
restores your previous clipboard. Abbreviations expand only at the start of a word; starting them with a symbol
such as `;` avoids accidental matches. Avoid abbreviations that are prefixes of each other (`;mail` and `;mailsig`):
the shorter one expands first.

## Accessibility

- **Keyboard:** everything in the panel works from the keyboard; Settings and onboarding use standard controls that
  work with Full Keyboard Access. The search field has focus when the panel opens.
- **VoiceOver:** rows read as e.g. "Text, Meeting moved to Thursday, copied 2 minutes ago from Mail, pinned,
  Control 2", with actions for paste as plain text, copy, pin, delete and save as snippet. Because keyboard focus
  stays in the search field, Jhotpot speaks the selected item as you press ↑/↓ ("…, 3 of 12"), the number of results
  after you type, the item count when the panel opens, and events such as pasted, pinned, deleted, history cleared
  and missing permissions.
- **Reduce Motion:** panel, message and settings animations are off.
- **Reduce Transparency:** the panel and messages use a solid background instead of blur.
- **Increase Contrast:** thicker borders; secondary text becomes darker.
- **Contrast:** secondary text uses a color measuring about 6:1 in light and dark mode (WCAG AA needs 4.5:1).
- **Differentiate Without Color:** selection is a filled shape, search matches are bold and underlined, the selected
  filter has an outline, and states (paused, pinned, missing file, permissions) always have a symbol and text.
- **Text size:** rows grow with larger text instead of clipping.
- **Localization:** all strings use `String(localized:)` backed by `Resources/en.lproj/Localizable.strings`
  (plain `.strings`, no String Catalog). To translate, copy that file to `<language>.lproj/`.

## Performance

`scripts/smoke_test.sh` measures with an optimized build and synthetic data (10% long 23 KB texts), Apple Silicon:

| Items | Reopen panel | Per keystroke (filter + layout) | Search filter only | Load history from disk | Memory |
|---|---|---|---|---|---|
| 200 | ~37 ms | ~16 ms | 0.3 ms | 15 ms | ~43 MB |
| 1,000 | ~28 ms | ~18 ms | 1.4 ms | 62 ms | ~61–72 MB |
| 5,000 | ~31 ms | ~24 ms | 7 ms | 335 ms | — |

Installed app at idle: 0.0–0.1% CPU and about 30 MB of memory. How: the clipboard is polled every 0.4 s on a
background queue with timer leeway; search uses a pre-folded UTF-8 index matched with `memmem`; the list is lazy;
thumbnails are decoded off the main thread with ImageIO downsampling (24 MB cache cap); the preview uses NSTextView,
which lays out only visible text; file icons are cached; the panel is built off screen at launch; the Accessibility
query for the focused field runs after the panel is already on screen.

## Edge cases handled

- **E-mail addresses:** a copied address such as `name@example.com` is stored and pasted exactly as copied (never
  turned into `mailto:name@example.com`). Only text that really starts with `mailto:` is treated as a link, and links
  always paste the text that was copied.
- **Very large text:** previews show up to 200,000 characters; the full content is always pasted. Items above the
  size limit (1 MB text, 20 MB images by default) are not captured.
- **Huge images:** only downsampled thumbnails are decoded; no extra TIFF conversion for images over 4 MB.
- **Moved or deleted files:** shown with a warning symbol and text; missing files are left out when pasting, and if
  none remain Jhotpot says so instead of pasting a broken reference.
- **Multiple displays and Spaces:** the panel opens on the screen with the pointer, on the current Space, and over
  full-screen apps.
- **Secure input (password fields):** text expansion observes nothing and keeps nothing.
- **Apps that ignore synthetic ⌘V:** the item is still on the clipboard; press ⌘V yourself.
- **The app you were using quit:** the item is copied and you're told to press ⌘V.
- **Panel opened over Jhotpot's own windows** (e.g. the snippet editor): the item is pasted there directly.
- **Sleep, wake, lock, user switch:** the panel closes and the expansion buffer is cleared; the expansion event tap is
  re-created after wake; the encrypted store is retried after unlock if the Keychain was unavailable.
- **Crash mid-write:** orphaned encrypted files are cleaned up on the next launch.

## Toolchain notes (why the project looks the way it does)

- **No third-party packages.** The brief allowed `KeyboardShortcuts`, but its source uses `#Preview`, a macro whose
  plugin ships only with Xcode. Jhotpot registers global hotkeys with Carbon's `RegisterEventHotKey` directly (the
  same API KeyboardShortcuts uses) and has its own shortcut recorder.
- **No `@State` in SwiftUI views.** In the macOS 27 SDK `@State` became a macro that also needs Xcode's plugin. Views
  use `@StateObject` / `@ObservedObject` / `@Binding` instead. `build_app.sh` and `audit.sh` fail if `@State` or
  `#Preview` appear.
- **Settings window.** The SwiftUI settings views are hosted in an AppKit toolbar-style window instead of the
  `Settings` scene, which a menu-bar-only app cannot reliably open and focus from a menu or hotkey.
- **Tests:** Swift Testing (shipped with the Command Line Tools). `scripts/test.sh` passes the Testing macro plugin
  path explicitly because SwiftPM's incremental build sometimes forgets it after a source change.
- The linker may print `ld: warning: search path '/Library/Developer/CommandLineTools/Developer/...' not found`. That
  comes from SwiftPM's defaults for a Command Line Tools install, not from Jhotpot's code, and is harmless.

## Project layout

```
Sources/JhotpotCore/   capture rules, models, hashing, encryption + store, Keychain key, search, retention,
                        snippets, expansion engine, sensitive-data detection (no UI; unit tested)
Sources/Jhotpot/
  App/                  entry point, AppDelegate, menu bar item, hotkeys, history controller, system events
  Panel/                NSPanel, controller, view model, list, preview
  Paste/                paste service (CGEvent), pasteboard writer, frontmost app, caret locator
  Snippets/             snippet store, text expansion service
  Settings/             settings model, tabs, shortcut model and recorder
  Onboarding/           first-run window and permission status
  Support/              toasts, caches, contrast, highlighting, debug snapshot/benchmark
Resources/              Info.plist, entitlements, Localizable.strings, app icon
Tests/JhotpotCoreTests/
scripts/
docs/QA_CHECKLIST.md    manual QA checklist
```

## Troubleshooting

- **Pasting does not work:** open the Jhotpot menu bar menu. It shows "Auto-paste: On" or "Off". If it says Off,
  allow Jhotpot in System Settings > Privacy & Security > Accessibility.
- **The Accessibility switch is on, but the menu says "Auto-paste: Off":** macOS stored the permission for an older
  signature of the app (for example an ad-hoc build from before `scripts/setup_signing.sh`). Reset it and grant again:

  ```bash
  tccutil reset Accessibility dev.jhotpot.Jhotpot
  ```

  Then choose "Auto-paste: Off…" in the menu and click "Allow Accessibility…". With the stable local signing identity
  this is needed only once.
- **Text expansion does not start:** allow Input Monitoring in Settings › Snippets, then quit and reopen Jhotpot.
- **A shortcut shows "Another app already uses this shortcut":** pick a different combination in Settings › Shortcuts.
- **Keychain asks for access after a rebuild:** you are signing ad hoc; run `scripts/setup_signing.sh` once and choose
  "Always Allow".
- **"History could not be opened":** the Keychain was locked or denied access. New items are kept in memory and
  saved once the Mac is unlocked.
- **No menu bar icon:** it can be hidden in Settings. Open Jhotpot again from Finder or Spotlight to show Settings.
- **⌥V no longer types "√", or another app's ⌥V stopped working:** the hotkey is system-wide; pick a different one
  in Settings › Shortcuts.
