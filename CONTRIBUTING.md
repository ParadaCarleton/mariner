# Contributing

Mariner is a file manager with a **Flutter** frontend (`app/`) and a
**Rust** backend (`backend/`). Read [`PLAN.md`](PLAN.md) first — it is the
single source of truth for architecture, invariants and known gaps.

## Development setup

```sh
# Backend (zero-dependency Rust)
cd backend
cargo build --release
cargo test
cargo run -- --host 127.0.0.1 --port 8787 --root ~   # demo console at :8787

# Frontend (zero-package Flutter)
# install the SDK first if needed:  sudo apt install flutter   (Debian/Ubuntu)
cd app
flutter create --platforms=linux,macos,windows --org io.github.romgrk --project-name mariner .
flutter pub get
flutter run -d linux
```

The app finds `mariner-backend` at `backend/target/release/`, on `PATH`, or
via `MARINER_BACKEND_BIN`; set `MARINER_BACKEND_URL` to use an already
running backend.

## Rules

1. **The backend stays std-only Rust.** No crates.io dependencies — the
   build environment cannot reach crates.io, and the HTTP/JSON surface is
   deliberately small and auditable. If you think you need a crate, argue
   for it in the PR; hand-rolled is the default.
2. **The frontend stays package-free Flutter.** No `package:` imports —
   `dart:io` + Material only. This keeps `flutter pub get` offline and the
   app portable. Platform channels (clipboard, DnD) are the one sanctioned
   exception, behind a shim.
3. **All filesystem access goes through the backend API.** The Flutter app
   must not open files directly.
4. **Keep the state layer widget-free.** `state/` exposes hooks instead of
   importing widgets.
5. **Long operations are async ops** (`/api/ops`) — no blocking the UI
   thread, no fire-and-forget HTTP calls for copy/move/delete.
6. **Canonical paths everywhere.** The backend resolves paths; the frontend
   echoes paths from listings.
7. **Update the docs.** README feature list, PLAN.md status, and
   `docs/ARCHITECTURE.md` when behavior changes.

## Testing

- Backend: `cargo test`; new API surface should get a curl-level check via
  the demo console or a test.
- Frontend: `flutter analyze` and `flutter test` (once runners exist);
  manual keyboard/UX checks for shortcuts, selection and DnD.

## What to work on

See PLAN.md §4 (known gaps) and §6 (roadmap): thumbnails, archive
extraction, system clipboard integration, streaming search results, tags,
bookmarks, and the FileManager1 "Show in folder" integration are all good
first PRs.
