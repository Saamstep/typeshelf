<p align="center">
  <img src="docs/logo.png" alt="Typeshelf app icon" width="128" height="128">
</p>

<h1 align="center">Typeshelf</h1>

A small native macOS app for browsing, previewing, installing and removing fonts from
**Google Fonts** and **Dafont**.

- Live previews with your own text and size. Nothing is installed until you click Install.
- Fonts go into `~/Library/Fonts`, so they stay active after you quit the app (and after a restart).
- The Installed view lists every family in `~/Library/Fonts`, tagged by where it came from. Removing a family moves its files to the Trash.
- Dark mode is the default. You can switch to System or Light in Settings (⌘,).
- A regular Dock app, not a menu-bar item. It quits when you close its window.

## Build

```sh
./scripts/build-app.sh            # builds build/Typeshelf.app
./scripts/build-app.sh --install  # and copies it to /Applications
```

Requires macOS 14+ and the Xcode command-line tools. No third-party dependencies.

```sh
swift test                        # runs the unit tests (offline, uses saved fixtures)
```

## Notes

- Google Fonts installs variable font files when they're available. Turn on "Install static files" in Settings if an app only shows the Regular style.
- Many Dafont fonts are free for personal use only. The license and any notes bundled with the font appear in the detail pane.
- Cached previews live in `~/Library/Caches/Typeshelf`. You can clear them from Settings.
