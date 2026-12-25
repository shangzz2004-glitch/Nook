<div align="center">

<img src="Assets/suiqu-icon.png" width="118" height="118" alt="Nook App Icon">

<h1>Nook</h1>

<p><strong>Keep your projects where they live. Grab any asset in a heartbeat.</strong></p>
<p>A lightweight, always-on-top native macOS asset browser — zero file duplication, offline thumbnails for external drives, media filtering, and a cross-folder staging basket.</p>

<p>
  <a href="https://github.com/shangzz2004-glitch/Nook/releases/latest">
    <img src="https://img.shields.io/badge/release-v1.4.0-355B4B?style=flat-square" alt="Release v1.4.0">
  </a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20(Apple%20Silicon%20%26%20Intel)-28342F?style=flat-square&logo=macos&logoColor=white" alt="macOS 14+ Universal">
  <img src="https://img.shields.io/badge/Swift-5%20·%20Zero%20Dependencies-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5 Zero Dependencies">
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/license-MIT-775B36?style=flat-square" alt="MIT License">
  </a>
</p>

<p>
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

<p>
  <a href="#why-nook">Why Nook</a> •
  <a href="#features">Features</a> •
  <a href="#installation">Installation</a> •
  <a href="#keyboard-shortcuts">Shortcuts</a> •
  <a href="#privacy--file-safety">File Safety</a> •
  <a href="#build-from-source">Build</a>
</p>

<br>

<table>
  <tr>
    <td align="center" width="70%">
      <img src="Assets/preview-main.png" alt="Nook Main Window (Sage Theme)" width="100%">
      <br><sub>Main Window (820×560 · Sage) — Linked projects, stars/tags, 4K media badges & staging basket</sub>
    </td>
    <td align="center" width="30%">
      <img src="Assets/preview-compact.png" alt="Nook Compact Floating Window (Sand Theme)" width="100%">
      <br><sub>Compact Window (340×430 · Sand) — Pinned side-by-side</sub>
    </td>
  </tr>
</table>

</div>

---

## Why Nook

Video editors, designers, and creators constantly juggle assets buried across nested project folders and external SSDs. Traditional DAM tools insist on importing everything into opaque libraries, duplicating gigabytes of media or breaking timeline references in Final Cut Pro, Premiere, DaVinci Resolve, or Jianying.

**Nook takes the opposite approach:**

- **Files stay in place**: Linking a folder only creates a lightweight local index — no copying, no hidden dotfiles, no xattrs written into your media directories.
- **Summon anywhere, collapse to a dot**: Press `⌃⌥N` to pop Nook open near your cursor, drag files straight into your editor, and collapse it back into a draggable floating icon.
- **Work even when the drive is unplugged**: Volume UUID tracking, offline thumbnail caching, and offline tag/media filtering let you shortlist assets on the go.

---

## Features

- **Instant Summon & Floating Window**: Global hotkey (`⌃⌥N` by default, configurable) with optional near-cursor placement and automatic screen-edge avoidance. Switch between full window, compact floating window, or a collapsible floating badge.
- **External Drive Tracking & Folder Relocation**: Resolves folders by volume UUID + relative path and monitors mount/unmount events. Moved a project to a new drive? **Relocate** it in one step while keeping all favorites, tags, stars, browse states, cached previews, and basket references intact.
- **Tags & Stars (Zero File Mutation)**: 7 built-in creator tags + custom tag CRUD, multi-select batch tagging (with mixed-state support), and offline tagging stored strictly inside Nook's app support directory.
- **Native Media Metadata & Filtering**: Background extraction via `ImageIO` (EXIF orientation 1–8 aware) and `AVFoundation` (`preferredTransform` aware). Filter by orientation (Landscape / Portrait / Square), resolution tier (`4K+` / `1080p` / `<1080p`), and duration (`<15s` / `15–60s` / `>60s`).
- **Two-Level Offline Thumbnail Cache**: In-memory `NSCache` + partitioned disk cache with configurable LRU budget (default 2 GiB). Browse cached previews in Grid, Icon, List, and the Staging Basket even while drives are disconnected.
- **Cross-Folder Asset Basket**: Collect references from multiple folders or projects without moving originals, then multi-select and batch-drag them out in one go.
- **Incremental Watching & Safe File Moves**: FSEvents directory-level incremental scanning, drag-in file moves with collision auto-numbering, and identity-verified `⌘Z` undo (using Darwin `rmdir` for empty-folder undo to prevent TOCTOU deletion races).
- **Native Craft & Liquid Glass**: 100% Swift (SwiftUI + AppKit), zero third-party dependencies, 4 light themes (Sage, Sand, Graphite, Rose), native macOS 26 Liquid Glass with macOS 14/15 translucent fallback.

---

## Installation

Requires **macOS 14 Sonoma or later**. The universal binary runs natively on both **Apple Silicon** and **Intel Macs**.

### Download Universal DMG

1. Download `Nook-1.4.0-macOS-Universal.dmg` from [GitHub Releases](https://github.com/shangzz2004-glitch/Nook/releases/latest).
2. Open the DMG and drag **Nook.app** into **Applications**.
3. Launch **Nook** and link your first project folder via `+ → 关联项目文件夹`.

> [!NOTE]
> **Gatekeeper Note**: Nook is currently ad-hoc signed and not notarized with an Apple Developer ID. If macOS blocks the first launch, verify you downloaded it from this repository, then allow it in **System Settings → Privacy & Security → Open Anyway**, or run:
> ```bash
> xattr -cr /Applications/Nook.app
> ```

---

## Keyboard Shortcuts

| Shortcut | Action | Shortcut | Action |
|---|---|---|---|
| `⌃⌥N` | Global summon / collapse | `⌘F` | Search folder or project |
| `⌘1` | Show main window | `⌘⇧F` | Open filter popover |
| `⌘⇧M` | Collapse to floating icon | `⌘⇧S` | Toggle star on selection |
| `⌘B` | Open staging basket | `⌘⇧T` | Open tag menu |
| `⌘O` | Link project folder | `Space` | Quick Look preview |
| `⌘⇧N` | New folder | `Return` | Rename single selection |
| `⌘↑` | Parent folder | `⌘Z` | Undo session file operation |
| `⌘A` / `Esc` | Select all / Clear | `↑ ↓ ← →` | Grid & list navigation |

---

## Privacy & File Safety

- **100% Local**: No accounts, no cloud sync, no telemetry.
- **Non-destructive Indexing**: Linking, browsing, starring, tagging, media inspection, thumbnail caching, basket operations, unlinking, and relocation never modify source files or directories.
- **Explicit File Mutations Only**: Only explicit drag-in moves, Move To, New Folder, Rename, and Undo touch files on disk; collisions are auto-numbered and never overwritten.
- **Isolated App Data**: Stored under `~/Library/Application Support/ProjectShelf`. Corrupted user config files are protected against silent overwrite.

---

## Build from Source

Requires macOS 14+ and Xcode Command Line Tools (zero external dependencies):

```bash
git clone https://github.com/shangzz2004-glitch/Nook.git
cd Nook

./check.sh                   # Run all 39 automated checks
./build-app.sh --universal   # Build Universal Nook.app into dist/
./build-dmg.sh               # Package & verify Universal DMG + SHA-256
```

---

## License

Released under the [MIT License](LICENSE).
