<p align="center">
  <img src="docs/logo.png" alt="Typeshelf app icon" width="128" height="128">
</p>

<h1 align="center">Typeshelf</h1>

A small native macOS app for browsing, previewing, installing and removing fonts from
**Google Fonts**, **Dafont** and **Fontshare**.

- Live previews with your own text and size. Nothing is installed until you click Install.
- Fonts go into `~/Library/Fonts`, so they stay active after you quit the app (and after a restart).
- Projects are mood boards: collect fonts from any source, label each with a purpose ("Headlines", "Logo") and compare them side by side. Adding a font to a project doesn't install it.
- The Installed view lists every family in `~/Library/Fonts`, tagged by where it came from. Removing a family moves its files to the Trash.
- Dark mode is the default. You can switch to System or Light in Settings (⌘,).
- A regular Dock app, not a menu-bar item. It quits when you close its window.

## Download

Get the zip from [Releases](https://github.com/Saamstep/typeshelf/releases) (macOS 14+, Apple silicon or Intel). The app is ad-hoc signed and not notarized, so macOS blocks it the first time: try to open it, then go to System Settings > Privacy & Security and click Open Anyway.

## Build

```sh
./scripts/build-app.sh            # builds build/Typeshelf.app
./scripts/build-app.sh --install  # and copies it to /Applications
```

Requires macOS 14+ and the Xcode command-line tools. No third-party dependencies.

```sh
swift test                        # runs the unit tests (offline, uses saved fixtures)
```

## Releasing

Tag a commit on `main` and push the tag:

```sh
git tag -a v1.5.0 -m "Typeshelf 1.5.0"
git push origin v1.5.0
```

The Release workflow builds a universal app with that version, and publishes a GitHub release with the zip and its SHA-256. A hyphenated version such as `v1.5.0-pre` is marked as a prerelease. To re-run it for a tag, start the workflow by hand and enter the tag.

## Notes

- Google Fonts installs variable font files when they're available. Turn on "Install static files" in Settings if an app only shows the Regular style.
- Fontshare (by Indian Type Foundry) fonts are under the ITF Free Font License (free for personal and commercial use) or the SIL Open Font License. The detail pane links to the license. Fontshare installs the static font files.
- Many Dafont fonts are free for personal use only. The license and any notes bundled with the font appear in the detail pane.
- Font backups (File › Export Fonts Backup) save font names, not font files. Importing downloads each family again from Google Fonts, Dafont or Fontshare, so one that has since been removed there can’t be restored. Fonts Typeshelf didn’t install are listed, but you have to copy them over yourself.
- Cached previews live in `~/Library/Caches/Typeshelf`. You can clear them from Settings.
