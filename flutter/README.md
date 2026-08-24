# Mariner — Flutter rewrite

A Flutter desktop rewrite of **Mariner**, the GNOME Files-style file manager
that previously shipped as a TypeScript/node-gtk (GTK4 + libadwaita)
application (see the repository root's `src/`, `README.md` and `PLAN.md` for
the original implementation and its feature set).

This version keeps the same feature vision — *"GNOME Files, plus everything
the issue tracker rejected"* — and the same user-facing shortcuts, but is
written in pure Dart on top of `dart:io` and Material 3 widgets, with **zero
external packages** (no platform plugins, no pub.dev dependencies). It
targets desktop Linux first; the code is portable to macOS/Windows —
generate their runners with `flutter create --platforms=macos,windows .`.

## Status

Implemented and covered by the included tests:

- **Browse** — async, incremental directory listing with progress states
  (loading / results / empty / error), folders-first sorting, live refresh
  via `Directory.watch` (debounced).
- **Navigate** — breadcrumb pathbar, back/forward/up, per-tab history,
  location entry (**Ctrl+L**) including `!command` (output panel) and
  `!!command` (terminal) runners.
- **Views** — grid and list (**Ctrl+1/2**), sort by name/size/type/modified,
  zoom (**Ctrl+± / Ctrl+0**), show hidden (**Ctrl+H**), list-column headers.
- **Tabs** (**Ctrl+T / Ctrl+W**) and **dual pane** (**F3**,
  **F6**/Alt+W focus) with cross-pane copy/move (**Ctrl+Shift+C/X**) and
  drag-and-drop between panes.
- **Sidebar** — Recent, Home, XDG user dirs, Trash, Computer, mounted
  devices, GTK bookmarks (`~/.config/gtk-3.0/bookmarks`), Tags; sections
  hideable in Preferences.
- **Selection tools** — single/multi (Ctrl/Shift click), keyboard arrows,
  select all / invert / glob-pattern (**Ctrl+A / Ctrl+Shift+I / Ctrl+S**),
  type-to-select with fuzzy, typo-tolerant matching, selection-size pill.
- **Operations** — copy/move/trash/delete/rename/new-folder/create-link with
  progress, cancel, collision auto-rename, and **undo/redo (Ctrl+Z/Y)** for
  rename, move, trash, new-folder, cut & paste. Trash is freedesktop
  compatible (`~/.local/share/Trash` + `.trashinfo`).
- **Search** — recursive name search (breadth-first, streamed batches) and
  **full-text search via ripgrep** (`Content search`), with category filters.
- **Quick Look** (**Space**) — images render inline, text/code preview
  (bounded 512 KB read), audio/video metadata cards, arrows page through the
  folder.
- **Command palette** (**Ctrl+P**) — actions + frecency-ranked recent
  folders, fzy-style fuzzy scoring with match highlighting.
- **Disk usage analyzer** — interactive sunburst (hover shows a wedge's
  lineage and percentage; click a folder to drill in).
- **Tags** — colored labels on files, browsable from the sidebar. Stored in a
  sidecar store (`~/.local/share/mariner/tags.json`) rather than
  `user.xdg.tags` xattrs so it works on every platform.
- **Custom actions** — `~/.config/mariner/actions.json`, same format and
  token substitution (`%f %F %u %U %n %N %d %%`) as the original; re-read on
  every context menu.
- **Extras** — batch rename, extract & compress (unzip/tar/7z/rar/gzip),
  Computer view with capacity bars, Open With… (desktop-entry scanning),
  Open in Terminal (configurable), Set as Wallpaper (gsettings), Properties
  (async folder sizes), Preferences, keyboard-shortcuts dialog, About.
- **Operations queue** — bottom bar with per-op progress and cancel.

### Not (yet) implemented in the rewrite

- System-level drag & drop (cross-pane DnD works; dragging into Nautilus
  does not) and full system clipboard URI publishing (in-app paste works;
  external paste reads `file://` text).
- `org.freedesktop.FileManager1` ("Show in folder") D-Bus service — the
  original used a gjs translator because node-gtk can't host D-Bus objects.
- Archive *browsing* in place (gvfs `archive://`); extract and compress work.
- Thumbnails are live `Image.file` previews for images only — no cached
  thumbnail pipeline for video/PDF.

## Run

Requires **Flutter ≥ 3.27** (Dart ≥ 3.7). Note: the Flutter SDK itself is
**not available in the Debian/Ubuntu apt repositories** — install it with
`sudo snap install flutter --classic` or the official tarball.

```sh
cd flutter
flutter pub get      # no external packages; resolves the SDK only
flutter run -d linux
```

or open a folder directly: `flutter run -d linux -- -v /home/me/projects`.
(On other platforms: `flutter create --platforms=macos,windows .` first.)

## Install with apt (Debian/Ubuntu)

The app can be shipped (and installed) as a standard `.deb`:

```sh
# build toolchain + SDK (Flutter itself is not in apt)
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev dpkg-dev
sudo snap install flutter --classic

flutter/packaging/deb/build-deb.sh

# install the produced package
sudo apt install ./mariner_0.1.0-1_amd64.deb
```

`apt` resolves the runtime dependencies (`libgtk-3-0`, `libegl1`, …) and
recommends `ripgrep` for full-text search. The package installs the Flutter
bundle under `/usr/lib/mariner`, a `mariner` launcher on `PATH`, the desktop
entry, icons and AppStream metadata. See
[`packaging/deb/README.md`](packaging/deb/README.md), including how to
re-package an existing `flutter build linux --release` bundle without the
SDK and how a PPA would give `apt install mariner` directly.

## Test

```sh
flutter test
```

`test/core_test.dart` and `test/services_test.dart` exercise formatting,
sorting, history, glob + fuzzy matching, directory listing, search, trash,
file operations (including undo) with real temp directories;
`test/smoke_test.dart` boots the window shell and checks a shortcut.

## Build

```sh
flutter build linux --release
# bundle at build/linux/x64/release/bundle
```

Requires the standard Flutter Linux desktop deps:
`clang cmake ninja-build pkg-config libgtk-3-dev`.

## Architecture

Mirrors the original's layering, adapted to Dart idioms:

```
lib/
  core/        pure primitives, no UI/IO deps
    types.dart       FsEntry, Place-like model, Prefs, SortKey, ...
    format.dart      size/date/permissions/type formatting, paths
    comparator.dart  folders-first sort + binary-search insert
    navigation.dart  pure back/forward history
    fuzzy_match.dart fzy scorer (port of the original's vendored matcher)
    glob.dart        * / ? matcher for Ctrl+S
    drives.dart      mounted partitions (df -Pk) for Computer/devices
    disk_usage.dart  async recursive size tree for Properties + sunburst
  services/    no widget code; ChangeNotifier-based
    directory_service.dart  incremental listing + watcher
    search_service.dart     BFS name search / ripgrep contents
    file_operations.dart    ops with progress, cancel, undo pushes
    trash_service.dart      freedesktop trash + restore
    places_service.dart     sidebar places, GTK bookmarks, devices
    preferences.dart / recent_store.dart / dir_size_service.dart
    archive_service.dart / tags_service.dart / custom_actions.dart
    launcher.dart           xdg-open / terminal / gsettings glue
  ui/          widgets only
    app_window.dart   shell, tabs, actions, shortcuts, menus
    pane_controller.dart  per-pane model (listing, search, selection,
                          typeahead)
    directory_view.dart   grid/list/computer/trash views, DnD, status pill
    pathbar.dart · sidebar.dart · dialogs.dart · command_palette.dart
    quick_look.dart · disk_usage.dart (sunburst painter)
```

### Notable divergences (design decisions for the rewrite)

- **Zero pub dependencies.** Everything the app needs ships with the SDK, so
  it builds offline. When a feature needs a plugin (system DnD, D-Bus,
  thumbnail cache), it's stubbed or done via CLI tools instead.
- **Tags use a sidecar JSON store** instead of `user.xdg.tags` xattrs. The
  store is per-user rather than per-file, which loses Dolphin
  interoperability but works on any OS (where xattrs need shelling out to
  `setfattr`/`getfattr`).
- **Recent files** are tracked by the app itself (a JSON store) rather than
  the GNOME `recent://` backend, so the Recent view works everywhere.
- **Global keyboard handling** uses a root `Focus.onKeyEvent` rather than
  GApplication accelerators; text fields consume their own keys first, so
  Ctrl+C/V still work while typing.
