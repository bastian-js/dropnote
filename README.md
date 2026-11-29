<div align="center">
  <img src="https://raw.githubusercontent.com/bastian-js/dropnote.dev/master/public/images/icon.png" width="96" alt="DropNote" />

  <h1>DropNote</h1>

  <p><strong>Drop your notes. Access them instantly.</strong></p>

  <p>
    <img src="https://img.shields.io/badge/macOS-10.15%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS" />
    <img src="https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift" />
    <img src="https://img.shields.io/badge/SwiftUI-blue?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI" />
    <img src="https://img.shields.io/github/v/release/bastian-js/dropnote?style=flat-square&label=Release&color=4d7ef5" alt="Latest Release" />
    <img src="https://img.shields.io/badge/License-Non--Commercial-6b7280?style=flat-square" alt="License" />
  </p>

  <p>
    <a href="https://dropnote.dev"><strong>Website</strong></a> &nbsp;·&nbsp;
    <a href="https://github.com/bastian-js/dropnote/releases"><strong>Download</strong></a> &nbsp;·&nbsp;
    <a href="https://github.com/bastian-js/dropnote/issues"><strong>Report a Bug</strong></a>
  </p>

  <br />

  <img
    src="https://raw.githubusercontent.com/bastian-js/dropnote.dev/master/public/images/app-screenshot.png"
    alt="DropNote App"
    width="260"
  />

</div>

<br />

---

## What is DropNote?

DropNote is a native macOS menu bar app for quick notes and todos. It lives in your menu bar and gives you instant access to your thoughts without opening a full app or breaking your focus.

Built with **SwiftUI** and **AppKit** — fast, lightweight, and local-first. Your notes never leave your Mac.

---

## Screenshots

<div align="center">
  <img src="https://raw.githubusercontent.com/bastian-js/dropnote.dev/master/public/images/menubar_note.png" width="48%" alt="Menu Bar Notes" />
  &nbsp;
  <img src="https://raw.githubusercontent.com/bastian-js/dropnote.dev/master/public/images/menubar_todo.png" width="48%" alt="Menu Bar Todos" />
</div>

<br />

<div align="center">
  <img src="https://raw.githubusercontent.com/bastian-js/dropnote.dev/master/public/images/fullscreen_note.png" width="48%" alt="Full Screen Notes" />
  &nbsp;
  <img src="https://raw.githubusercontent.com/bastian-js/dropnote.dev/master/public/images/search.png" width="48%" alt="Quick Search" />
</div>

---

## Features

**Capture & organize**

| Feature | Description |
|---|---|
| **Instant access** | One click from the menu bar — always within reach |
| **Notes & todos** | Free-form notes and structured task lists in one app |
| **Tabs & pinned notes** | Keep important notes at the top; drag to reorder |
| **Full-text search** | Find any note or todo instantly with `⌘ + ⌥ + F` |
| **Full window mode** | Distraction-free writing with `⌘ + ⌥ + N` |
| **Open from anywhere** | `⌃ + ⌥ + D` opens the popover, caret right where you left it |
| **Quick capture** | `⌃ + ⌥ + C` drops a line into your Inbox note without leaving the app you are in |
| **Services & drag-and-drop** | Select text anywhere → Services → *Add to DropNote Inbox*, or drag text and text files onto the menu bar icon |
| **Line → todo** | `⇧ + ⌘ + T` turns the current line into a todo that links back to its note |
| **Due-date reminders** | A notification on the due day, with *Done* and *Tomorrow* buttons |

**Write**

| Feature | Description |
|---|---|
| **Rich text editing** | Bold, italic, underline — no Markdown required |
| **Live Markdown** | Type `**bold**` and it formats as you go, no mode to toggle |
| **Inline link previews** | Paste a link to get a title-and-favicon card right beneath it |
| **Version history** | The last 10 local snapshots of each note, one click to restore |
| **Find in note** | `⌘ + F` find bar with live highlighting |
| **Resume where you were** | Every note remembers its caret and scroll position |
| **Keyboard tabs** | `⌘ + 1…9` switches notes in the popover, `⌘ + N` new note, `⌘ + W` close |
| **Voice transcription** | Live speech-to-text in multiple languages |

**Keep it yours**

| Feature | Description |
|---|---|
| **Self-destructing notes** | Set an expiry — DropNote notifies you and moves the note to Recently Deleted |
| **Recently Deleted** | Deleting shows an *Undo* toast; deleted notes stay restorable for 7 days |
| **Daily backups** | The last 7 days of backups; a damaged data file is set aside and restored automatically |
| **Floating notes** | Pin an editable note above every window while you work |
| **Note locking** | Password or Touch ID protection per note |
| **Custom accent color** | Pick your own accent across the whole app |
| **Menu bar badge** | An accent dot shows when you have open todos |
| **Export** | Save notes as `.txt` or formatted `.pdf` |
| **Local-first** | No accounts, no cloud, no tracking — ever |

---

## Installation

### Option 1 — App Store *(recommended)*

<a href="https://apps.apple.com/app/apple-store/id6761221463?pt=128642489&ct=GitHub&mt=8">
  <img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/en-us" alt="Download on the App Store" height="44" />
</a>

Get DropNote from the [**Mac App Store**](https://apps.apple.com/app/apple-store/id6761221463?pt=128642489&ct=GitHub&mt=8) — automatic updates, no Gatekeeper prompts.

### Option 2 — ZIP

1. Download **`DropNote-v2.8.zip`** from [**Releases**](https://github.com/bastian-js/dropnote/releases)
2. Unzip and move **DropNote.app** to your **Applications** folder
3. On first launch: right-click → **Open** to bypass Gatekeeper

### Option 3 — Build from Source

```bash
git clone https://github.com/bastian-js/dropnote.git
open dropnote.xcodeproj
```

Build and run with `⌘ + R` in Xcode 15+.

---

## Tech Stack

| | |
|---|---|
| Language | Swift 5.9 |
| UI Framework | SwiftUI + AppKit |
| Storage | Local file system |
| Minimum OS | macOS 10.15 Catalina |

---

## Contributing

Contributions are welcome. If you find a bug or have a feature request, please [open an issue](https://github.com/bastian-js/dropnote/issues/new/choose) before submitting a pull request.

---

## License

Source-available under a **custom non-commercial license**.

- ✅ Free to use and modify for personal, non-commercial use
- ❌ Commercial use, redistribution, or monetization requires explicit permission

See [LICENSE](./LICENSE) for the full terms.

---

## Attributions

App & menu bar icon based on *"sticky_note_2"* from Google Material Icons (Apache License 2.0), modified using [icon.kitchen](https://icon.kitchen).

---

<div align="center">
  <sub>
    Made with ♥ by <a href="https://github.com/bastian-js">bastian-js</a>
    &nbsp;·&nbsp;
    <a href="https://dropnote.dev">dropnote.dev</a>
  </sub>
</div>
