<div align="center">
  <img src="data/icons/hicolor/scalable/apps/io.github.romgrk.Mariner.svg" alt="Mariner icon" width="96" />

  <h1 align="center">
    Mariner
  </h1>
</div>

<p align="center">
  <b>GNOME Files, plus everything the issue tracker rejected.</b>
</p>

<p align="center">
  <a href="#the-big-features">Features</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#running">Running</a> ·
  <a href="#not-yet-supported">Not yet supported</a> ·
  <a href="#contributing">Contributing</a>
</p>

Mariner is a file manager built with **Flutter** (UI) and **Rust** (filesystem
backend). It follows GNOME Files closely — sidebar, breadcrumbs, tabs,
grid/list views, right-click menus, keyboard shortcuts — and then adds the
features Nautilus users have asked for and never got: type-ahead selection,
dual-pane browsing, a Space-bar Quick Look, a command palette, real full-text
search and a built-in disk usage analyzer.

## The big features

### Type-ahead navigation

Just start typing and Mariner selects the matching file. Matching is fuzzy and
typo-tolerant: `dcmnts` finds `Documents`, and a slipped keystroke like
`Documnets` still lands on it. Press Enter to open the highlighted match.

### Dual-pane split view

Two folders side by side, so you can copy, move, or drag files from one to the
other without juggling windows.

- Toggle split: **F3**
- Copy to other pane: **Ctrl+Shift+C** · Move to other pane: **Ctrl+Shift+X**
- Focus the other pane: **F6**

### Quick Look preview

Press **Space** on any file to preview it instantly — images and text/code
rendered right in the window, everything else as a metadata card. Arrow keys
step through the rest of the folder. It's Finder's best trick, built right in.

### Command palette

Press **Ctrl+P** to run any command or jump to a folder you've visited — like
VS Code, for your files. Just type a few letters; the folders you use most
float to the top.

### Command runner

The `❯_` button (or the palette) runs a shell command right in the folder
you're looking at — `git status`, unzip something, a quick `convert`. Output
streams into a dialog as the command runs, and the view refreshes itself
afterwards.

### Full-text search

**Ctrl+F** searches the current folder recursively. File-name matching is the
default; toggle the `Aa` button to search inside text files too, with matching
line snippets.

### Everything else

- **Browse** — grid and list views (Ctrl+1 / Ctrl+2), folders-first sorting by
  name / size / type / modified, zoom (Ctrl++ / Ctrl+− / Ctrl+0), hidden files
  (Ctrl+H), column chooser in Preferences
- **Navigate** — breadcrumbs, back/forward/up (Alt+←/→/↑), per-tab history,
  location bar (Ctrl+L), tabs (Ctrl+T / Ctrl+W), sidebar with XDG places,
  mounted volumes and trash
- **Select** — click / ctrl+click / shift+click, arrow keys, Select All,
  Select Items Matching (Ctrl+S, `*`/`?` patterns), selection summary pill
- **Operate** — new folder, rename, copy, cut/paste, move to trash, delete,
  create link, empty trash, restore from trash; every operation runs in the
  background with a progress queue, cancel, conflict resolution
  (replace / skip / keep-both, apply-to-all) and **undo** (Ctrl+Z)
- **Inspect** — Properties (with recursive folder size), disk usage analyzer
  (context menu → Analyze Disk Usage; hover a treemap cell, click to drill in)
- **Batch rename** — multi-select find/replace or numbered names with live
  preview (palette → Batch Rename)
- **Preferences** — view mode, zoom, sort, list columns, theme, confirm
  delete, default conflict policy; window size and recent folders are
  remembered via the backend's config store

## Architecture

Two pieces, one contract:

```
┌─────────────────────┐        HTTP + JSON         ┌──────────────────────┐
│  app/  (Flutter)    │  ────────────────────────► │  backend/  (Rust)    │
│                     │  /api/list, /api/copy,     │                      │
│  pure UI + state.   │  /api/search, /api/du,     │  zero-dependency     │
│  zero third-party   │  /api/ops, /api/command…   │  HTTP server,        │
│  packages.          │  ◄──────────────────────── │  all filesystem ops. │
└─────────────────────┘         JSON + streams     └──────────────────────┘
```

- **`backend/`** — a Rust crate with **no external dependencies** (std only):
  a small HTTP/1.1 server, a hand-rolled JSON codec, and the filesystem
  engine — listing, copy/move/delete with byte-accurate progress, XDG trash,
  recursive filename + full-text search, disk-usage trees, XDG places, a
  config store, a shell command runner and a demo web console at `/`.
- **`app/`** — a Flutter app with zero third-party packages. It locates and
  spawns the backend automatically (or connects to `MARINER_BACKEND_URL`),
  then drives it through the HTTP API. State lives in `ChangeNotifier`
  models; widgets only render.
- The backend also serves a **browser console** (`/`) — a compact file
  manager UI in vanilla JS — useful for trying the API and for development.

## Running

```sh
# 1. Build the Rust backend (needs a Rust toolchain)
cd backend
cargo build --release            # binary: backend/target/release/mariner-backend

# 2. Run the Flutter app (needs a Flutter SDK)
cd ../app
flutter create --platforms=linux,macos,windows --org io.github.romgrk --project-name mariner .
flutter pub get
flutter run -d linux
```

Installing the Flutter SDK:

- **Debian / Ubuntu via apt** — `sudo apt install flutter` (pulls the
  matching Dart SDK as a dependency). Debian 12 (bookworm) ships Flutter
  3.7 / Dart 2.19, which is the minimum version this codebase targets;
  Debian 13 and Ubuntu 24.04 ship Flutter 3.19+ with Dart 3.x. Check
  `apt-cache policy flutter` if in doubt. After installing, run
  `flutter doctor` once, then follow the steps above.
- **Upstream** — download the SDK archive from
  <https://docs.flutter.dev/get-started/install/linux> and put `flutter` on
  your `PATH`. Any Flutter ≥ 3.7 works; newer is better.

Try the backend on its own:

```sh
cd backend
cargo run -- --host 127.0.0.1 --port 8787 --root ~
# open http://127.0.0.1:8787
```

See [`app/README.md`](app/README.md) and [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)
for details, and [`PLAN.md`](PLAN.md) for the full project plan and status.

## Not yet supported

- Thumbnails (icon-only rendering for now), archive extraction/compression
- System clipboard / drag-out to other applications, D-Bus FileManager1
  ("Show in folder") integration
- Bookmarks, file tags
- Flutter web target (the app uses `dart:io`; desktop is the supported
  platform — Linux, macOS, Windows)

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md). Both halves of the stack are
deliberately dependency-free and easy to audit; a good first PR is a feature
from the "Not yet supported" list or a failing edge case in the file
operations.

## License

GPL-3.0-or-later — see [LICENSE](LICENSE).
