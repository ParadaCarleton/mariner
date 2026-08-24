#!/usr/bin/env bash
# Builds a Debian/Ubuntu .deb for the Flutter Mariner app.
#
# Usage:
#   flutter/packaging/deb/build-deb.sh
#
# Output: mariner_<version>_<arch>.deb next to the repository root.
# Install it with:
#   sudo apt install ./mariner_0.1.0-1_amd64.deb
#
# Requirements:
#   - Flutter SDK >= 3.27 on PATH (not available in apt; use the snap
#     (`sudo snap install flutter --classic`) or the tarball)
#   - dpkg-dev plus Linux build deps:
#       sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev
#
# Environment:
#   FLUTTER_BUNDLE_DIR  re-package an existing `flutter build linux
#                       --release` bundle instead of building one
#                       (useful for CI artifacts or cross-packaging)

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLUTTER_DIR="$(cd "$HERE/../.." && pwd)"
REPO_ROOT="$(dirname "$FLUTTER_DIR")"

# --- Version --------------------------------------------------------------

VERSION="$(sed -n 's/^version:[[:space:]]*\([^[:space:]#]*\).*/\1/p' \
    "$FLUTTER_DIR/pubspec.yaml" | head -1)"
[ -n "$VERSION" ] || {
  echo "error: could not read version from flutter/pubspec.yaml" >&2
  exit 1
}
PKG_VERSION="${VERSION}-1"

ARCH="$(dpkg --print-architecture)"
case "$ARCH" in
  amd64) TARGET_ARCH="x64" ;;
  arm64) TARGET_ARCH="arm64" ;;
  *) echo "error: unsupported architecture: $ARCH" >&2; exit 1 ;;
esac

# --- Bundle ---------------------------------------------------------------

if [ -n "${FLUTTER_BUNDLE_DIR:-}" ]; then
  BUNDLE="$FLUTTER_BUNDLE_DIR"
else
  command -v flutter >/dev/null 2>&1 || {
    echo "error: Flutter SDK not found on PATH." >&2
    echo "  Install it via the snap:  sudo snap install flutter --classic" >&2
    echo "  or the tarball:           https://docs.flutter.dev/get-started/install/linux" >&2
    exit 1
  }
  (cd "$FLUTTER_DIR" && flutter build linux --release)
  BUNDLE="$FLUTTER_DIR/build/linux/$TARGET_ARCH/release/bundle"
fi
[ -x "$BUNDLE/mariner" ] || {
  echo "error: no release bundle at $BUNDLE" >&2
  echo "  run: cd flutter && flutter build linux --release" >&2
  exit 1
}

# --- Stage the package ----------------------------------------------------
#
# dpkg-deb expects the control dir (DEBIAN/) to live *beside* the payload
# (usr/, etc.) at the top of the staged tree — so the staging root is both.

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

ROOT="$STAGE"
DEBIAN="$STAGE/DEBIAN"
mkdir -p "$DEBIAN" \
  "$ROOT/usr/lib/mariner" \
  "$ROOT/usr/bin" \
  "$ROOT/usr/share/applications" \
  "$ROOT/usr/share/metainfo" \
  "$ROOT/usr/share/icons/hicolor/scalable/apps" \
  "$ROOT/usr/share/icons/hicolor/symbolic/apps" \
  "$ROOT/usr/share/doc/mariner"

# Bundle: the Flutter embedder resolves lib/ and data/ relative to the
# binary, so the whole bundle lives under /usr/lib/mariner with a symlink
# on PATH.
cp -a "$BUNDLE/." "$ROOT/usr/lib/mariner/"
ln -sf ../lib/mariner/mariner "$ROOT/usr/bin/mariner"

cp "$REPO_ROOT/data/io.github.romgrk.Mariner.desktop" \
   "$ROOT/usr/share/applications/"
cp "$HERE/io.github.romgrk.Mariner.metainfo.xml" \
   "$ROOT/usr/share/metainfo/"
cp "$REPO_ROOT/data/icons/hicolor/scalable/apps/io.github.romgrk.Mariner.svg" \
   "$ROOT/usr/share/icons/hicolor/scalable/apps/"
cp "$REPO_ROOT/data/icons/hicolor/symbolic/apps/io.github.romgrk.Mariner-symbolic.svg" \
   "$ROOT/usr/share/icons/hicolor/symbolic/apps/"

cat > "$ROOT/usr/share/doc/mariner/copyright" <<'EOF'
This package was debianized from the Mariner source tree:
 https://github.com/ParadaCarleton/mariner

Flutter rewrite: Copyright (C) 2026 Mariner contributors
Original implementation: Copyright (C) 2024-2026 Rom Grk

License: GPL-3.0-or-later

Full text of the GNU General Public License version 3 is in the global
/license file shipped with this system. The project's own copy follows:
EOF
cat "$REPO_ROOT/LICENSE" >> "$ROOT/usr/share/doc/mariner/copyright"

# --- Control --------------------------------------------------------------

INSTALLED_SIZE="$(du -sk "$ROOT" | cut -f1)"

cat > "$DEBIAN/control" <<EOF
Package: mariner
Version: $PKG_VERSION
Section: utils
Priority: optional
Architecture: $ARCH
Maintainer: Mariner maintainers <mariner@example.com>
Installed-Size: $INSTALLED_SIZE
Depends: libc6, libglib2.0-0, libgtk-3-0 (>= 3.24), libstdc++6, libx11-6,
         libxkbcommon0, libegl1 | libgles2
Recommends: ripgrep
Description: GNOME Files-style file manager, rewritten in Flutter
 Mariner is a desktop file manager that matches GNOME Files' look and
 behavior, then adds dual-pane browsing, Quick Look previews, a command
 palette, fuzzy type-to-select, recursive and full-text (ripgrep) search,
 a disk-usage sunburst, file tags, batch rename, extract & compress,
 custom actions and an operations queue with undo/redo.
 .
 This is the Flutter rewrite (zero external dependencies); the original
 TypeScript/node-gtk implementation lives in the same source tree.
Homepage: https://github.com/ParadaCarleton/mariner
EOF

# md5sums (dpkg-deb doesn't generate them; dh normally does).
( cd "$ROOT" && find . -type f -not -path './DEBIAN/*' -print0 \
    | sort -z | xargs -0 md5sum \
    | sed 's|^\./||' ) > "$DEBIAN/md5sums"

# --- Build. --

DEB="$REPO_ROOT/mariner_${PKG_VERSION}_${ARCH}.deb"
dpkg-deb --build --root-owner-group "$STAGE" "$DEB" >/dev/null

echo
echo "Built: $DEB"
echo "Install with:"
echo "  sudo apt install ./mariner_${PKG_VERSION}_${ARCH}.deb"
