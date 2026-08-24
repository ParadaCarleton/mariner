# Debian/Ubuntu (.deb) packaging

Build an installable `.deb` for the Flutter Mariner app:

```sh
# one-time toolchain (Flutter is not in apt — see below)
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev dpkg-dev
sudo snap install flutter --classic        # or install the SDK tarball

flutter/packaging/deb/build-deb.sh
```

That produces `mariner_0.1.0-1_amd64.deb` next to the repository root
(`arm64` on ARM hosts). Install it:

```sh
sudo apt install ./mariner_0.1.0-1_amd64.deb
```

`apt` resolves the declared dependencies (`libgtk-3-0`, `libegl1`, …) and
recommends `ripgrep` for full-text content search. The package layout is:

```
/usr/bin/mariner                    -> ../lib/mariner/mariner
/usr/lib/mariner/                   flutter linux release bundle
/usr/share/applications/io.github.romgrk.Mariner.desktop
/usr/share/metainfo/io.github.romgrk.Mariner.metainfo.xml
/usr/share/icons/hicolor/...        app icons
/usr/share/doc/mariner/copyright
```

## Notes

- **The Flutter SDK is not in the Debian/Ubuntu apt repositories**, so the
  build needs the SDK from the snap (`sudo snap install flutter --classic`)
  or the official tarball. Only the *app* is apt-installable.
- Re-package an existing build without rebuilding (e.g. from CI artifacts or
  another machine):

  ```sh
  FLUTTER_BUNDLE_DIR=/path/to/build/linux/x64/release/bundle \
    flutter/packaging/deb/build-deb.sh
  ```
- Publishing a PPA would let you `sudo add-apt-repository ppa:… && sudo apt
  install mariner`; the script outputs a standard source-compatible binary
  package, so `dput`/`debuild` work with the same `debian/` metadata if you
  want to maintain one.
