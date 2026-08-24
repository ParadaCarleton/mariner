# Mariner architecture

Mariner is a file manager with a **Flutter frontend** (`app/`) and a
**Rust backend** (`backend/`). The two halves communicate over a local HTTP
API with JSON payloads. The frontend has zero third-party packages; the
backend has zero external crates.

```
┌─────────────────────┐   HTTP + JSON (127.0.0.1:8787 by default)
│  app/  (Flutter)    │ ─────────────────────────────────────────┐
│  lib/               │                                          ▼
│   main.dart         │                                ┌──────────────────────┐
│   src/              │                                │  backend/  (Rust)    │
│    backend/         │                                │  src/                │
│      api_client     │  /api/list?path=…              │   main.rs  CLI+server│
│      backend_ctrl   │  /api/stat?path=…              │   http.rs   HTTP/1.1 │
│    models.dart      │  /api/places                   │   json.rs   JSON     │
│    state/           │  /api/search?path=&q=&contents │   api.rs    routes   │
│      app_state      │  /api/du?path=…                │   fsops.rs  ops      │
│      pane_state     │  /api/read, /api/file          │   trash.rs  XDG trash│
│      operations     │  /api/mkdir|rename|delete      │   search.rs  walker  │
│      undo           │  /api/copy|move|link           │   du.rs      tree    │
│    ui/              │  /api/trash, /api/config       │   places.rs  XDG     │
│      shell          │  /api/ops, /api/ops/{id}/…     │   commands.rs shell  │
│      file_view      │  /api/command (streamed)       │   webui.rs   console │
│      quick_look     │  /api/open                     │                      │
│      …              │ ◄──────────────────────────────│  zero dependencies   │
└─────────────────────┘    JSON + chunked streams      └──────────────────────┘
```

## Backend (`backend/`)

A single `mariner-backend` binary. Because the build environment can't reach
crates.io, it uses **only the Rust standard library**:

- `http.rs` — a small HTTP/1.1 server: request parsing (percent-decoding,
  query strings, bounded bodies), keep-alive, CORS headers, and chunked
  transfer encoding for streaming endpoints (the command runner).
- `json.rs` — a JSON value type with a compact/pretty serializer and a
  recursive-descent parser (used for request bodies and the config file).
- `ops.rs` — the operation registry. Copy/move/delete/empty-trash run in
  worker threads and report `{done,total}` progress; long operations can
  pause in a **conflict state** and wait on a condvar for the UI to resolve
  them (`/api/ops/{id}/resolve`, policy: replace | skip | keep-both,
  apply-to-all).
- `fsops.rs` — listing (folders-first, sortable), recursive copy with
  byte-level progress, cross-device move (copy+delete), delete, symlinks.
- `trash.rs` — XDG Trash (`~/.local/share/Trash`): move-to-trash with
  `.trashinfo` records, list, restore, empty.
- `search.rs` — breadth-first walk with caps (entries scanned, results),
  fuzzy/substring name matching and full-text matching of text files with
  line snippets.
- `du.rs` — bounded disk-usage tree (depth + node caps, `other…` aggregation)
  for the treemap.
- `places.rs` — Home, XDG user dirs, Computer, Trash, and mounted volumes
  parsed from `/proc/mounts` (with free space via `df -Pk`).
- `commands.rs` — runs `sh -c` in a folder and streams merged stdout/stderr
  back over a chunked response.
- `webui.rs` — a self-contained demo console (HTML+CSS+JS) served at `/` so
  the API can be exercised in a browser with zero build steps.
- Security: binds `127.0.0.1` by default; `--token` requires a bearer token
  on every request; `--root DIR` restricts all file access to a directory
  (path-escape checked via canonicalization).

### API conventions

- GET parameters and JSON bodies; responses are JSON objects.
- Errors: `{"ok": false, "error": "…"}` with a 4xx/5xx status.
- Long operations return `{"ok": true, "opId": N}` immediately; the UI polls
  `GET /api/ops` and receives `{id, kind, status, totalItems, doneItems,
  totalBytes, doneBytes, message, conflicts?, result?, error?}`.
- `status` is one of `running | conflict | done | cancelled | error`.

## Frontend (`app/`)

Pure Flutter SDK (no packages) + `dart:io` HTTP. State is `ChangeNotifier`
models; widgets are stateless/stateful renderers of that state:

- `AppState` — tabs, panes, preferences, clipboard (in-app cut/copy), undo
  stack, Quick Look, operations queue, places, recent folders, config
  persistence. UI hooks (`onToast`, `onConfirmTrash`, `onShowProperties`, …)
  keep it widget-free.
- `PaneState` — one folder view: listing, sort, selection (with anchor for
  shift+click), back/forward history, fuzzy type-ahead, recursive search.
- `OperationsQueue` — polls `/api/ops` every 250 ms, fires `onConflict` /
  `onFinished`; the shell shows the conflict dialog / toasts.
- `UndoStack` — records inverse operations (`rename`, `mkdir`, `trash`,
  `copy`, `move`) and replays them through the API (Ctrl+Z / Ctrl+Shift+Z).
- `Shell` — toolbar (history, breadcrumbs/location/search), tab strip, pane
  area (1–2 panes with a draggable splitter), status bar, Quick Look overlay,
  command palette overlay, and the `CallbackShortcuts` table.
- `FileView` — grid/list with selection painting, keyboard navigation,
  type-ahead, drag & drop (drag a tile onto a folder or pane), context menus.
- `QuickLookPanel` — Space preview: images (`/api/file`), text
  (`/api/read`), metadata card, left/right paging.
- `DiskUsageView` — slice-and-dice treemap (`CustomPainter`) over `/api/du`.

### Key flows

- **Listing** — `PaneState.navigateTo` pushes history, sets `cwd`, calls
  `GET /api/list`, sorts and stores entries; the view renders the sorted
  list. Any mutation (`refreshAll`) re-runs this.
- **Operations** — the UI calls `/api/copy|move|delete|trash/empty`, records
  an undo entry, and the queue polls until `done`. On `conflict` the shell
  shows the resolver dialog; on finish it toasts and refreshes all panes.
- **Search** — `PaneState.runSearch` debounces 280 ms, calls
  `GET /api/search` with a generation counter so stale responses are
  dropped; results replace the folder listing until search is cancelled.
- **Type-ahead** — printable keys append to `typeaheadQuery`; the pane
  fuzzy-ranks entries and the view highlights + scrolls to the best match;
  the query auto-clears after 1.5 s. Space is reserved for Quick Look.
- **Config** — `AppState` loads `GET /api/config` at startup (prefs, recent
  folders, window size) and writes it back (debounced) via `POST /api/config`.

## Demo console

`GET /` on the backend serves a small vanilla-JS file manager. It exists so
the API can be tried without building Flutter — it is **not** the real
frontend. Run:

```sh
cd backend && cargo run -- --host 0.0.0.0 --port 8787 --root ~
# open http://localhost:8787
```

## Why no dependencies?

- crates.io is unreachable in the backend's build environment, so the Rust
  side is std-only by design (and stays that way: the HTTP/JSON surface is
  small and auditable).
- pub.dev is unreachable in the frontend's build environment, so the Flutter
  app is SDK-only by design. This also keeps `flutter pub get` working
  offline for users.
