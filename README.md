# Jhotpot

**A fast, private clipboard history for your Mac.** Press **⌥V** (Option+V), click something you copied earlier, and
it's pasted right where your cursor is. No ⌘V needed.

*Jhotpot* (ঝটপট) is Bangla for "quickly", which is the whole idea.

[**⬇ Download the latest version**](https://github.com/jibon-mahmud/jhotpot/releases/latest) ·
macOS 15 (Sequoia) or newer · Apple Silicon and Intel · Free

![The Jhotpot panel](docs/screenshots/panel.png)

---

## Why Jhotpot

- **One click pastes.** Pick an item and it goes straight into the app you were typing in.
- **Everything you copy is kept:** text, links, images, files, and screenshots.
- **Private by design.** No internet access at all. Your history is encrypted and never leaves your Mac.
- **Stays out of your way.** It lives in the menu bar, and can shrink into a small bubble or a slim tab at the
  screen edge.
- **Light.** Close to 0% CPU when idle and about 30 MB of memory.

---

## All features

### Clipboard history
- Keeps everything you copy (⌘C) or cut (⌘X): plain and formatted text, links, images (PNG, JPEG, TIFF), and files
  or folders.
- Copying the same thing again moves it to the top instead of making a duplicate.
- Each item shows which app it came from and when.
- You choose how much to keep: 50 to 2,000 items, and optionally delete items older than 1, 2, 7, 30, 90 or 365 days.
- Size limits for very large text and images (adjustable).

### The panel (⌥V)
- Opens over any app, including full-screen apps, on the screen where your pointer is.
- **Search as you type**, ignoring upper/lower case and accents (typing `cafe` finds `café`).
- **Filters:** All, Text, Links, Images, Files, Pinned, Snippets.
- **Preview pane** shows the full text or image of the selected item.
- **Move and resize** it anywhere. It reopens where you left it.
- **Light and dark mode**, or follow your Mac.

### Pasting
- **Single click or Return** pastes into the app you were using, at your cursor.
- **Paste as plain text** (⇧Return) removes fonts and colors.
- **Copy only** (⌥Return) puts the item on the clipboard without pasting.
- **Quick paste ⌃1 … ⌃9** pastes one of the 9 newest items without opening anything. It works while the panel or
  bubble is showing. You can switch it to ⌘ or ⌥, or turn it off.
- Optionally restores what was on your clipboard before.
- Copied e-mail addresses paste exactly as copied (never as `mailto:`).

### Screenshots
- Every new screenshot (⌘⇧3, ⌘⇧4, ⌘⇧5) is added to your history automatically and put on the clipboard, so ⌘V
  pastes it right away.
- The screenshot file itself is never moved or changed.

### Keep it open: pin overlay (⌥P)
- Pin the panel so it floats over your other apps and stays open while you work.
- Click items one after another to paste them into the app you're using.

### Minimize to a bubble or edge tab
- Shrink the panel into a small **bubble** (adjustable size, 28 to 52 points) or a slim **edge tab** on the left,
  right or bottom edge of the screen.
- **One click** on the bubble or tab brings the panel back.
- It can minimize automatically when you click outside, paste, press Esc or press ⌥V again.
- **Drag it anywhere.** The edge tab snaps to the nearest edge.
- **Peek on hover:** hover to see your last 3 or 5 items. Click one to paste it, or drag it into any app.
- **Fades when idle** to the opacity you choose.
- **Right-click** for Open, Pause, Settings, Hide and Quit.
- **Start minimized at login**, and **hide in full screen and presentations** (both optional).

![Minimized settings](docs/screenshots/settings-minimized.png)

### Pinned items
- Pin important items (⌘P) so they always stay at the top and are never deleted by the limits.

### Snippets and text expansion
- Save text you type often (signatures, addresses, replies) as **snippets**, organized in folders.
- Paste them from the **Snippets** filter like any item, or right-click any copied text and choose **Save as Snippet**.
- **Text expansion** (optional): type a short code such as `;sig` anywhere and it's replaced with the full text.
- Import and export snippets as a file.

![Snippets](docs/screenshots/snippets.png)

### Organize and clean up
- **Bulk select and delete:** check several items, or everything matching a search, and delete them together.
- Delete single items with ⌘⌫.
- Drag any item out of the panel into another app.
- **Clear history** in one click (your snippets are kept).

### Privacy and security
- **No internet access at all.** No accounts, no cloud, no analytics, no tracking, no update checks.
- **Encrypted history:** everything is stored encrypted (AES-256-GCM). The key is kept in your Mac's Keychain.
- **Password managers are ignored:** copies from 1Password, Bitwarden, Dashlane, LastPass, Keychain Access and
  Passwords are never saved. You can add more apps.
- **Sensitive items are deleted automatically:** things that look like card numbers, API keys, private keys or
  long random strings (such as generated passwords) are removed after 60 seconds by default (adjustable from 15 seconds to 15 minutes).
- **Hidden from screen sharing** and screenshots by default.
- **Pause capturing** at any time, and optionally **clear history when you quit**.
- Deleted items are overwritten before they're removed.

![Privacy settings](docs/screenshots/settings-privacy.png)

### Settings
- Everything can be adjusted, and every optional feature has an on/off switch.
- Change any keyboard shortcut. Jhotpot warns you if the keys are already used elsewhere.
- Export your settings and import them on another Mac (never includes your history or snippets).
- Search box in the Minimized settings.

### Accessibility
- Fully usable from the keyboard.
- Works with **VoiceOver**, which reads each item, where it came from and when.
- Respects **Reduce Motion**, **Reduce Transparency**, **Increase Contrast** and larger text sizes.

![Dark mode](docs/screenshots/panel-dark.png)

---

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| Open or close Jhotpot (from any app) | **⌥V** (changeable) |
| Paste the selected item | Return or click |
| Paste as plain text | ⇧Return or Shift+click |
| Copy only, don't paste | ⌥Return or Option+click |
| Paste item 1 to 9 | ⌃1 … ⌃9 |
| Pin or unpin an item | ⌘P |
| Delete an item | ⌘⌫ |
| Keep the panel open (pin overlay) | ⌥P |
| Minimize to bubble or tab | ⌥M |
| Large preview | Space or ⌘Y |
| Next or previous filter | Tab / ⇧Tab |
| Settings | ⌘, |
| Close | Esc or click outside |

⌘C, ⌘X and ⌘V keep working exactly as before. Jhotpot never changes them.

---

## Download and install

1. Download **Jhotpot.zip** from the [latest release](https://github.com/jibon-mahmud/jhotpot/releases/latest) and
   double-click it to unzip.
2. Drag **Jhotpot** into your **Applications** folder.
3. Double-click Jhotpot. macOS will say it can't verify the app, because it isn't from the App Store. Click
   **Done**.
4. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to Jhotpot. You only
   do this once.
5. When Jhotpot asks, allow **Accessibility** (System Settings → Privacy & Security → Accessibility → switch
   Jhotpot on). This lets Jhotpot paste for you.
6. Press **⌥V** and start using it.

**Updating:** download the new version and replace the old app in Applications. Your history and settings are kept.

**Uninstalling:** quit Jhotpot from its menu bar icon and drag it to the Trash. To also remove your history, delete
the folder `~/Library/Application Support/ClipFlow`, and in Keychain Access delete "Jhotpot history encryption key".

### Permissions it uses

| Permission | Why | Needed? |
|---|---|---|
| Accessibility | To paste into the app you were using | Recommended. Without it, Jhotpot copies the item and you press ⌘V. |
| Input Monitoring | Only for text expansion | Only if you turn text expansion on (off by default). |

Nothing else: no network, location, camera, microphone, contacts or files outside your screenshot folder.

---

## FAQ

**Does Jhotpot send my data anywhere?**
No. It has no network code at all, and the source code here lets anyone check that.

**Is it free?**
Yes.

**Why does macOS warn me when I first open it?**
The app isn't signed with a paid Apple Developer certificate. Opening it once with **Open Anyway** is enough.

**Where is my history stored?**
On your Mac only, encrypted, in `~/Library/Application Support/ClipFlow`. ("ClipFlow" was the app's earlier name.)

**⌥V used to type "√". How do I get that back?**
Choose a different shortcut in Settings → Shortcuts.

---

## Build from source

For developers. Only Apple's Command Line Tools are needed (no Xcode):

```bash
xcode-select --install
scripts/setup_signing.sh        # one time: local signing certificate
scripts/install.sh --rebuild    # build, copy to /Applications, launch
```

Tests: `scripts/test.sh`. Building, the security model and internals are described in the
[technical guide](docs/TECHNICAL.md).

---

## Author

Made by **Jibon Mahmud**

- Website: [jibonmahmud.com](https://jibonmahmud.com)
- WhatsApp: [Contact on WhatsApp](https://wa.me/8801760410113)

Found a bug or have an idea? Open an [issue](https://github.com/jibon-mahmud/jhotpot/issues) or message me on
WhatsApp.

## License

[MIT](LICENSE) © 2026 Jibon Mahmud
