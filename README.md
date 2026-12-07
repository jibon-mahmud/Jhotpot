# Jhotpot

**A fast, private clipboard history for your Mac.** Press **⌥V**, click anything you copied before, and it's pasted
where your cursor is.

[**⬇ Download**](https://github.com/jibon-mahmud/jhotpot/releases/latest) · macOS 15+ · Apple Silicon and Intel · Free

![Jhotpot panel](docs/screenshots/panel.png)

## Features

- **Clipboard history:** saves text, links, images, files and screenshots you copy
- **One-click paste** into the app you're using, or **⌃1–9** for the 9 newest items
- **Search and filters:** Text, Links, Images, Files, Pinned, Snippets
- **Paste as plain text**, or copy without pasting
- **Screenshots** are added automatically and ready to paste with ⌘V
- **Pin overlay (⌥P):** keep the panel open while you work
- **Minimize** to a small bubble or edge tab, with a peek at recent items on hover
- **Pinned items** stay at the top
- **Snippets and text expansion:** type `;sig` and get your full signature
- **Bulk delete**, and drag items into other apps
- **Light and dark mode**, movable and resizable panel, every shortcut changeable

## Privacy

- **No internet access**: no accounts, cloud, tracking or analytics
- History is **encrypted** and stays on your Mac
- Password managers are ignored, and card numbers and keys are deleted automatically
- Hidden from screen sharing

## Install

1. Download **Jhotpot.zip**, unzip it, and drag **Jhotpot** into **Applications**.
2. Open it. When macOS warns you, click **Done**, then go to **System Settings → Privacy & Security** and click
   **Open Anyway** (one time only).
3. Allow **Accessibility** when asked, so Jhotpot can paste for you.
4. Press **⌥V**.

## Shortcuts

| | |
|---|---|
| Open / close | ⌥V |
| Paste | Click or Return |
| Plain text | ⇧Return |
| Quick paste | ⌃1 … ⌃9 |
| Keep open | ⌥P |
| Minimize | ⌥M |

## Build from source

```bash
scripts/setup_signing.sh && scripts/install.sh --rebuild
```

Only Apple's Command Line Tools are needed. More in the [technical guide](docs/TECHNICAL.md).

## Author

Made by **Jibon Mahmud** · [jibonmahmud.com](https://jibonmahmud.com) ·
[WhatsApp](https://wa.me/8801760410113)

[MIT License](LICENSE) © 2026 Jibon Mahmud
