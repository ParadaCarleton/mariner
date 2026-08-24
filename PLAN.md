# Mariner — plan

Mariner is a file manager with a **Flutter** frontend (`app/`) and a
**Rust** backend (`backend/`). This file is the single source of truth for
picking the project up — read it before changing code. User-facing docs live
in `README.md`; the deep dive is `docs/ARCHITECTURE.md`.

Status: the core feature set is implemented and the backend is tested end to
end; see §2 for the exact list and §6 for known gaps.

---

## 1. Run & environment

```sh
cd backend
cargo build --release        # produces target/release/mariner-backend
cargo test                   # unit tests (json, trash)

cd ../app
flutter create --platforms=linux,macos,windows --org io.github.romgrk --project-name mariner .
flutter pub get              # no third-party packages — works offline
flutter run -d linux
```

- The backend is **zero-dependency Rust** (std only) — it must stay that way:
  the build environment has no crates.io access, and the HTTP/JSON surface is
  deliberately small.
- The frontend is **zero-package Flutter** (SDK only) — `dart:io` + Material.
  No `package:` imports are allowed; if you need one, discuss it first.
- The codebase targets **Flutter ≥ 3.7 / Dart ≥ 2.19** (what `apt install
  flutter` provides on Debian 12): no records, no switch expressions, no
  `ListenableBuilder`, no `*WithDetails` drag APIs. Keep it that way — the
  apt-installed SDK is a supported configuration.
- `MARINER_BACKEND_URL` (+ `MARINER_BACKEND_TOKEN`) points the app at an
  external backend instead of spawning one; `MARINER_BACKEND_BIN` overrides
  the binary path.
- The backend's `/` serves a vanilla-JS demo console for API exploration.

---

## 2. Current state

### Backend (`backend/`) — implemented and verified with curl + unit tests

- **HTTP server** — HTTP/1.1, keep-alive, CORS, percent-decoding, chunked
  streaming, optional bearer token, optional `--root` path jail.
- **JSON** — hand-rolled value type: serializer + recursive-descent parser.
- **Listing/stat** — folders-first sorting by name/size/type/modified,
  hidden-file filtering, mime detection (extension table + magic bytes),
  free/total space via `df -Pk`.
- **Operations** — copy (recursive, 256 KiB chunks, byte-accurate progress),
  move (rename, cross-device copy+delete), delete, mkdir, rename, symlink.
  All long ops run in worker threads and report through the ops registry.
- **Conflict resolution** — copy/move pause with `status: conflict` and a
  conflict list; `POST /api/ops/{id}/resolve` picks replace | skip |
  keep-both with apply-to-all; cancelled ops abort cleanly.
- **Trash** — XDG Trash: move with `.trashinfo` (URL-encoded Path +
  DeletionDate), list, restore (by original path), empty, stats for the
  sidebar. Cross-device trashing falls back to copy+delete.
- **Search** — recursive breadth-first with caps (200k entries scanned,
  result limit), substring/prefix/fuzzy name scores, full-text matching of
  text files (≤ 4 MiB) with line snippets; hidden entries skipped by default.
- **Disk usage** — bounded tree (depth 8, ≤ 100 children/dir, 20k nodes,
  `other…` aggregation) feeding the treemap.
- **Places** — Home, XDG dirs (env → user-dirs.dirs → defaults), Computer,
  Trash (count/size), mounted volumes from `/proc/mounts`.
- **Config** — `~/.local/share/mariner/config.json`; GET returns it,
  POST shallow-merges. Used for prefs, recent folders, window size.
- **Command runner** — `sh -c` in a folder, merged stdout/stderr streamed as
  chunked lines with an exit-code trailer.
- **Open** — xdg-open (Linux) / open (macOS) / cmd start (Windows), best
  effort, error JSON on failure.
- **Demo console** — `/`: vanilla-JS file manager (places, grid/list,
  breadcrumbs, search, preview, du, command runner, ops queue + conflict
  dialog).

### Frontend (`app/`) — implemented

- **Browse** — grid and list views, folders-first sorting, zoom, hidden
  files, loading/empty/error states, selection (click/ctrl/shift/arrows,
  Select All, Invert, glob Select Items Matching), selection-summary pill.
- **Navigate** — breadcrumbs, back/forward/up, per-tab history, location bar
  (Ctrl+L), tabs (Ctrl+T/W), sidebar (places + mounts with usage bars).
- **Split view** (F3) — two panes with draggable divider; focused pane is
  framed; F6 switches; Ctrl+Shift+C/X copy/move to the other pane.
- **Type-ahead** — fuzzy type-to-select with highlight + scroll, 1.5 s
  auto-clear, Enter opens; Space reserved for Quick Look.
- **Quick Look** (Space) — right overlay: images via `/api/file`, text/code
  via `/api/read`, metadata card otherwise; ←/→ paging; Open button.
- **Command palette** (Ctrl+P) — actions + frecency-ranked recent folders +
  places, fuzzy filter, keyboard navigation.
- **Search** (Ctrl+F) — toolbar field with contents toggle (Aa), debounced
  async search with generation counter, results list with location column,
  truncated indicator.
- **Operations UX** — ops queue polled every 250 ms; status-bar badge +
  bottom sheet with per-op progress, cancel, dismiss; conflict dialog
  (replace/skip/keep-both + apply-to-all); toasts on finish.
- **Undo/redo** (Ctrl+Z / Ctrl+Shift+Z) — rename, mkdir, trash (restore),
  copy (delete copies), move (move back); best-effort with conflict names.
- **Clipboard** — in-app cut/copy/paste; paste into any folder via DnD or
  context menu.
- **Drag & drop** — drag tiles onto folders or panes to copy.
- **Context menus** — entry menu (open, preview, cut/copy, other-pane,
  rename, link, trash/delete, du, properties) and background menu (new
  folder, paste, select, sort, view, prefs…).
- **Dialogs** — name/rename, delete confirm, properties (+ async folder
  size), preferences (view/sort/columns/theme/conflict policy), shortcuts
  reference, about, select-matching, batch rename (find/replace + numbered,
  live preview), conflict, command runner (streamed output).
- **Disk usage** — treemap dialog (slice-and-dice, hover info, drill via
  breadcrumbs or click, up/rescan).
- **Persistence** — prefs, recent folders and window size via `/api/config`
  (debounced); theme from prefs.
- **Backend bootstrap** — finds/spawns the binary (candidate paths, then
  PATH), picks a free port, generates a token, waits for health; error screen
  with build instructions when missing.

---

## 3. Architecture

See `docs/ARCHITECTURE.md` for the diagram and the module-by-module rundown.
Short version:

```
backend/                 zero-dep Rust: http.rs, json.rs, ops.rs, fsops.rs,
                         trash.rs, search.rs, du.rs, places.rs, commands.rs,
                         webui.rs, api.rs (router), main.rs (CLI)
app/                     zero-package Flutter: backend/, core/, models.dart,
                         state/ (app_state, pane_state, tab_state,
                         operations, undo), ui/ (shell, file_view, panes,
                         quick_look, command_palette, dialogs, …)
```

Invariants:

- **Everything filesystem-shaped goes through the backend.** The Flutter app
  never touches `dart:io` files (only HTTP); this keeps the frontend
  portable and the backend the single source of truth.
- **The state layer is widget-free.** `AppState`/`PaneState`/… expose hooks
  (`onToast`, `onConfirmTrash`, `onShowProperties`, …) that the shell fills
  in; no `BuildContext` inside `state/`.
- **Long operations are async with polling** — never block the UI thread;
  the ops registry is the only place that tracks progress.
- **Path identity is the canonical absolute path string** — the backend
  resolves/validates everything (`--root` jail included); the frontend just
  echoes paths from listings.
- **No `package:` imports in `app/`; no `extern crate` deps in `backend/`.**

---

## 4. Known gaps & rough edges

- Thumbnails, archive extract/compress, system clipboard + cross-app DnD,
  D-Bus FileManager1, bookmarks, file tags — not implemented.
- Undo of copy/move is best-effort when "keep-both" renamed the targets
  (the backend op result doesn't report the created names yet — the natural
  fix is to return them from `/api/copy`/`/api/move` results and have
  `UndoStack` use them).
- Trash supports only the home trash (XDG spec's topdir `.Trash` for other
  mounts is not implemented; cross-device trashing falls back to
  copy+delete).
- The ops registry never prunes; finished ops linger until dismissed.
- The demo console is a dev tool, not the product UI; it can drift from the
  API.
- Flutter web is unsupported (`dart:io`); if it becomes a goal, the HTTP
  client needs a conditional-import shim.

---

## 5. Testing

- Backend: `cargo test` (json round-trip/escapes, trashinfo parsing, civil
  date math). Manual API checks in the git history's dev notes / the console.
- Frontend: no automated tests yet; `flutter analyze` + `flutter test` in
  `app/` once platform runners exist. The syntax/type surface is checked
  during development with a tree-sitter Dart grammar
  (`~/.toolchain/dart-check/check_dart.mjs` in the dev sandbox).

---

## 6. Roadmap

1. Thumbnails (backend serves cached scaled images; frontend renders them
   lazily in grid view).
2. Archive browsing/extraction via CLI tools (tar/zip/7z) streamed through
   the backend.
3. System clipboard + drag-out (desktop plugins; requires a package — the
   zero-package rule is waived for platform channels with a shim).
4. Search-as-you-type streaming results (backend op with incremental
   batches, like the old TypeScript worker).
5. Tags (JSON tag store + xattr), bookmarks.
6. FileManager1/D-Bus integration for "Show in folder".
