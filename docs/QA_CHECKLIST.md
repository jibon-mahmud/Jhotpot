# Jhotpot manual QA checklist

Run before a release, on the installed app (`scripts/install.sh --rebuild`). Automated checks first:

- [ ] `scripts/test.sh` passes
- [ ] `scripts/smoke_test.sh` passes (look through `build/smoke/*.png`)
- [ ] `scripts/audit.sh` passes
- [ ] `scripts/build_app.sh` prints no compiler warnings (the `ld: search path` toolchain warning is expected)

## 1. Install and first run

- [ ] Fresh state: `defaults delete dev.clipflow.ClipFlow`, `tccutil reset Accessibility dev.clipflow.ClipFlow`, launch.
- [ ] The welcome window appears, explains ⌥V and Accessibility, and is fully usable with the keyboard (Tab, Space, Return).
- [ ] "Allow Accessibility…" opens the right System Settings pane; after switching Jhotpot on, the window shows the green check within ~1 s.
- [ ] "Open Jhotpot when I log in" toggles; after logging out and in, Jhotpot is running.
- [ ] No Dock icon; menu bar icon present; menu shows "Auto-paste: On".

## 2. Capturing

- [ ] ⌘C plain text in TextEdit → appears at the top, source TextEdit, "now".
- [ ] ⌘X (cut) text → appears exactly like a copy.
- [ ] Rich text from Pages/Mail → pasting into TextEdit keeps formatting; ⇧↩ pastes it plain.
- [ ] A URL from Safari's address bar → Links filter, link icon.
- [ ] Copy Image in Safari, and a screenshot copied with ⌘⌃⇧4 → Images filter with thumbnail.
- [ ] One and several files in Finder → Files filter; pasting into Finder copies the files.
- [ ] Copy the same text twice → one item, moved to the top.
- [ ] Copy a password in 1Password/Bitwarden/Passwords → nothing appears.
- [ ] Copy `4111 1111 1111 1111` → appears, gone after ~60 s (default).
- [ ] Pause capturing (menu) → icon changes to the pause symbol; copies are ignored; Resume → new copies appear, nothing from the paused period.
- [ ] Copy text larger than the limit (e.g. 2 MB) → not captured.
- [ ] Copy an e-mail address (e.g. from Mail or a web page) → stored as Text; pasting gives exactly the address, no "mailto:".
- [ ] Screenshots saved to ~/Screenshots: ⌘⇧3, ⌘⇧4 and ⌘⇧5 each add an image (source "Screenshot") within ~1 s, ⌘V pastes it, the file stays; "Also put them on the clipboard" off → clipboard untouched; feature off → nothing added; existing files at launch are ignored; Choose… / Use macOS Folder switch folders.

## 3. Panel and pasting

- [ ] In TextEdit, Notes, Safari text field, Mail, Messages, Terminal, VS Code/Chrome/Electron app: ⌥V → panel opens, the app keeps its focused field, Return pastes at the cursor.
- [ ] Click pastes; Shift+click pastes plain; Option+click copies only (with "Copied").
- [ ] Quick paste (⌃1…⌃9 default; try ⌘ and ⌥ too) pastes the n-th item with the panel focused, with the panel restored from the bubble (not focused), while pinned and typing elsewhere, and while minimized to the bubble; ⇧ = plain text, ⌥ = copy only (not when ⌥ is the modifier).
- [ ] Panel hidden (no bubble) → the same keys behave normally (⌥1 types "¡"); Settings › Shortcuts › Quick paste items 1–9 = Off → the keys never paste and row numbers disappear.
- [ ] ⌥V again, Esc, and clicking outside all close it.
- [ ] Type to search: case- and accent-insensitive ("cafe" finds "Café"); matches bold and underlined in row and preview; result count spoken with VoiceOver.
- [ ] Tab / ⇧Tab cycle filters; ↑↓ move; ⌘↑/⌘↓ jump; Page Up/Down.
- [ ] ⌘P pins (pin symbol, moves to top); ⌘⌫ and ⌦ delete; Space / ⌘Y large preview, Esc returns.
- [ ] Right-click menu: every action works; "Save as Snippet" creates a snippet.
- [ ] Clear (trash button) asks for confirmation; pinned items kept unless the box is ticked.
- [ ] Bulk delete: Select button, ⌘-click, ⇧↑/⇧↓ and ⌘A (empty search) enter select mode; Space/click check; ⌘A toggles all; Delete… asks inline; Return deletes, Esc cancels, Esc again leaves select mode; deleted items gone after relaunch; Snippets filter has no select mode.
- [ ] Search "abc", select all, delete → only matching items deleted.
- [ ] Drag the grab bar / search-bar background / footer → panel moves; drag each edge, each corner and the bottom-right grip → resizes, not below 380×300; narrow panel hides the preview and shortens hints.
- [ ] Close and reopen (⌥V) → same spot and size; Settings › General › Position shows "Where I left it"; Reset Position & Size → centered again.
- [ ] Unplug the display the panel was on → it opens centered on the remaining display.
- [ ] ⌥P (and the pin button) pins: click into another app → panel stays; pick items → each pastes into that app and the panel stays; Esc clears search, then returns the keyboard to the app; ⌥V focuses, ⌥V again hides; ⌥P unpins; relaunch starts unpinned.
- [ ] Pinned panel follows you to other Spaces and over full-screen apps.
- [ ] − button and ⌥M minimize to the bubble, pinned or not; one click on the bubble restores the panel at the same place, size and pin state while the text field keeps focus, and clicking an item pastes; ⌥V restores with search focused.
- [ ] Unpinned (default "Minimize to a bubble"): clicking another app, pasting, Esc and ⌥V each minimize to the bubble; × closes completely (no bubble, unpinned). With "Close completely" they close instead.
- [ ] Drag the bubble: a short click restores, a drag moves it; it stays exactly where dropped, inside the screen; relaunch and minimize → same spot; Settings shows "Where I dragged it"; choosing a preset moves it back.
- [ ] Hover the bubble → × appears; clicking × removes the bubble; ⌥V opens the panel again; VoiceOver: bubble is a button "Open Jhotpot" with a "Remove bubble" action.
- [ ] Full-screen app (e.g. Safari full screen): panel appears over it and pastes.
- [ ] Two displays: panel opens on the display with the pointer.
- [ ] Panel position "Near the text cursor": opens under the caret in TextEdit; centered where unsupported.
- [ ] Revoke Accessibility: clicking an item copies it and shows "Copied. Press ⌘V to paste."; the permission window opens once per launch.
- [ ] Quit the target app while the panel is open, then pick an item → "Copied. Press ⌘V to paste."
- [ ] Delete a copied file in Finder, then pick its item → "This file no longer exists." and nothing pasted.
- [ ] Open the panel while editing a snippet in Settings, pick an item → pasted into the snippet editor.
- [ ] "Restore my previous clipboard after pasting" on: after pasting, ⌘V pastes what was on the clipboard before.
- [ ] Screen sharing / screenshot (⌘⇧5) while the panel is open → panel not visible (default), visible when the option is off.

## 3b. Minimized bubble and edge tab

- [ ] Settings › Minimized: Look Bubble/Edge tab, size slider 28–52 (bubble resizes live, × scales with it), position presets and "Where I dragged it".
- [ ] Bubble: drag anywhere, stays after relaunch. Tab: dragging shows a rounded pill (upright near sides, flat near bottom); release snaps flush to the nearest left/right/bottom edge; icon centred.
- [ ] Peek on hover (3/5): click pastes into the front app and focus returns; drag an item from the peek and from the panel into Notes, Finder (file) and a browser upload (image).
- [ ] Fade when idle: bubble rests at the chosen opacity and is solid on hover.
- [ ] Right-click: Open, Pause/Resume, Settings…, Hide, Quit all work.
- [ ] Start minimized at login on → after relaunch the bubble/tab is waiting; off → nothing until ⌥V.
- [ ] Hide in full screen on → bubble/tab disappears in a full-screen app/video/Keynote slideshow and returns after; off → stays.
- [ ] Settings search: "bubble", "fade", "full screen" filter rows and highlight; nonsense shows "No settings match".

## 4. Snippets and text expansion

- [ ] Settings › Snippets: add, edit title/abbreviation/folder/content, reorder by drag and by ↑↓ buttons, delete with confirmation.
- [ ] Invalid abbreviation ("a b") and duplicate abbreviation show warnings.
- [ ] Export then import the JSON → duplicates skipped, message shown.
- [ ] Snippets filter in the panel lists them with abbreviations; Return pastes.
- [ ] Text expansion on + Input Monitoring + reopen app: typing " ;sig" in TextEdit expands; clipboard afterwards still holds the previous content.
- [ ] Typing ";sig" inside a word ("x;sig") does not expand; in a password field nothing expands.
- [ ] Turn text expansion off → typing the abbreviation does nothing.

## 5. Settings

- [ ] Every tab opens; window fits on a 13" screen (Privacy scrolls).
- [ ] Shortcuts: record a new open-clipboard shortcut → works immediately; Esc cancels; Delete clears; ↺ resets to ⌥V.
- [ ] Default hotkey ⌥V opens the panel in every app; in TextEdit ⌥V no longer types "√" (expected).
- [ ] Recording ⌘C or a shortcut used by another Jhotpot action shows the conflict message.
- [ ] Panel shortcuts (plain text, pin, delete) changed → footer hints and keys update.
- [ ] Quick paste modifier ⌘ → rows show ⌘1…; works.
- [ ] Every Features toggle visibly turns its feature off (pinned UI, snippets filter, expansion, numbers, preview pane, link detection, notifications).
- [ ] History limits: set 50 items → older items removed, pinned kept. "Delete items older than" offers 1 and 2 days; sensitive delay offers 2 minutes.
- [ ] Ignored apps: add a running app → its copies are skipped; Reset to Defaults restores the list.
- [ ] Hide menu bar icon → icon disappears; opening Jhotpot from Applications shows Settings.
- [ ] Appearance Light/Dark applies to panel and Settings.
- [ ] Export settings, change some, import → restored; the file contains no history or snippets.
- [ ] Clear history on quit → after quit and relaunch, history empty (snippets kept).

## 6. Accessibility

- [ ] VoiceOver (⌘F5): opening the panel announces the item count; ↑↓ speak each item with position; rows have Paste/Copy/Pin/Delete actions (VO+⌘Space); "Pasted", "Pinned", "History cleared" announced.
- [ ] Settings and onboarding fully navigable with VoiceOver and with Full Keyboard Access (Tab).
- [ ] Reduce Motion: no fade on panel/messages.
- [ ] Reduce Transparency: panel and messages have a solid background.
- [ ] Increase Contrast: thicker borders, darker secondary text.
- [ ] Differentiate Without Color: selection, pin, paused, missing file and permissions readable without color.
- [ ] Larger text (System Settings › Accessibility › Display › Text size): rows grow without clipping.

## 7. Robustness

- [ ] Sleep and wake: hotkey, capture and text expansion still work.
- [ ] Lock the screen with the panel open → it closes; unlock → everything works.
- [ ] Quit (menu) during heavy copying → relaunch shows everything that was captured.
- [ ] `kill -9` the app mid-use → relaunch works, no stray files.
- [ ] Copy a 15 MB image → captured; panel stays smooth; pasting works.
- [ ] 1,000+ items: scrolling is smooth; typing in search keeps up.
- [ ] Activity Monitor at idle: ~0% CPU, memory well under 80 MB.
- [ ] Little Snitch / `nettop -p Jhotpot` shows no network activity.

## 8. Data at rest

- [ ] `ls -la ~/Library/Application\ Support/ClipFlow` → folders `drwx------`, files `-rw-------`.
- [ ] `grep -r "some copied text" ~/Library/Application\ Support/ClipFlow` finds nothing.
- [ ] Keychain Access shows "Jhotpot history encryption key" (login keychain, not iCloud).
- [ ] `log stream --predicate 'subsystem == "dev.clipflow.ClipFlow"'` while copying and searching shows only event names and counts.
