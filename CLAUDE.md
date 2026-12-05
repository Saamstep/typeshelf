# Typeshelf

Native SwiftUI macOS app (macOS 14+) for browsing, previewing, installing and removing fonts from Google Fonts, Dafont and Fontshare. Swift Package Manager only. No Xcode project and no third-party dependencies.

## Build & run

```sh
swift build                        # quick compile check
swift test                         # unit tests (Swift Testing, Tests/TypeshelfTests)
./scripts/build-app.sh             # release build → build/Typeshelf.app (ad-hoc signed, icon generated)
./scripts/build-app.sh --install   # also replaces /Applications/Typeshelf.app
VERSION=1.5.0 UNIVERSAL=1 ./scripts/build-app.sh && ./scripts/package-release.sh 1.5.0   # release zip → build/release
swift format lint -r Sources Tests # advisory style check (config in .swift-format)
```

CI (`.github/workflows`): **Tests** builds with `-warnings-as-errors` and runs `swift test`. It's a required check on `main`, so keep the build warning-free. CI runs on `macos-26` (Xcode 26), whose SDK can warn where a newer local SDK doesn't (e.g. `NSImage` isn't `Sendable` there). **Swift format** posts advisory swift-format annotations on changed files and never fails. CodeQL (GitHub default setup) scans Swift on every PR.

**Releasing:** push an annotated `vX.Y.Z` tag on a `main` commit. **Release** (`release.yml`) builds the universal app, checks it, and publishes the zip and SHA-256 (hyphenated versions are prereleases). It can also be started by hand with a tag, but only for tags that have `scripts/package-release.sh` (after v1.4.0). On pull requests that touch the release scripts it only does a dry run. Builds are ad-hoc signed, not notarized. Keep local paths out of the app: `build-app.sh` strips debug symbols and `package-release.sh` fails on any `/Users/` string.

Quit the running app (`pkill -x Typeshelf`) before installing over it.

Tests use `@testable import Typeshelf` (SwiftPM can test the executable target). They load fixtures from `Tests/TypeshelfTests/Fixtures` with `Bundle.module` and must never touch the network, the real `~/Library/Fonts`, or the real manifest, projects file and caches. Pass a temp directory to `FontLibrary(manifestURL:fontsDirectory:)` / `FontLibrary.scan(_:owners:)` / `ProjectStore(fileURL:)`, and replace `DafontBrowser.fetchPage` to fake listing pages. Parsing and selection rules live in pure functions so they can be tested: `GoogleFonts.parseCatalog`, `GoogleFonts.downloadFiles(from:preferStatic:)`, `Dafont.parse`, `Dafont.fontSubpaths`. When you change one of the scraped formats, update its fixture too.

## Layout

- `TypeshelfApp.swift`: single `Window` scene, `Settings` scene, and the AppDelegate. The app quits when its last window closes. It is not a menu-bar app.
- `AppModel.swift`: `AppModel` (sidebar section, selection, preview text and size persisted to UserDefaults), `GoogleBrowser` and `FontshareBrowser` (whole catalog in memory, filtered and sorted locally), `DafontBrowser` (paged listings, infinite scroll, a `generation` counter to drop stale page loads).
- `Services/GoogleFonts.swift`, `Services/Dafont.swift`, `Services/Fontshare.swift`: networking and parsing for each source.
- `Services/FontLibrary.swift`: installs, removes and keeps the manifest. It also scans `~/Library/Fonts`.
- `Services/ProjectStore.swift`: projects (font mood boards): `FontProject`, `ProjectEntry`, `ProjectFont` and the store that saves them. Grouping, ordering and naming rules are pure functions on `FontProject`.
- `Services/Backup.swift`: the `.typeshelf` backup format (versioned JSON listing families), validation and restore planning as pure functions, plus `BackupFile` for reading and writing it (format 1 was a zip; only its `backup.json` is read). `BackupModel.swift` and `Views/BackupViews.swift` run export and import.
- `Services/FontLoader.swift`: CoreText descriptor helpers, `FontFace`, and `PreviewCache` (in-memory cache that also de-duplicates in-flight requests).
- `Views/`: one file per area (browse lists, previews and the install button, detail panes, installed list, project boards, settings).
- `FontFilter.swift`: pure filter logic: `FontFilter`/`FontTraits` (type and style; `FontTraits.google` and `FontTraits.fontshare` map each catalog's metadata, and Fontshare monospace comes from tags because it has no such category), `DafontMapping` (types and themes to Dafont lists), and `KeywordSearchParser`.
- `Services/SmartSearch.swift`: natural-language search. It uses on-device Foundation Models (macOS 26+, behind `#if canImport` and `#available`) and falls back to `KeywordSearchParser`. The model only picks types, a theme and a summary. Explicit words always win, because the small model over-constrains.

## Key behaviors (don't break these)

- **Installing means copying files into `~/Library/Fonts`.** That keeps fonts active without the app running, which is a core requirement. Do not switch to `CTFontManagerRegisterFontURLs(.persistent)` or anything that depends on the app. The extra `.session` registration only activates fonts right away.
- **Removing moves files to the Trash** (`FileManager.trashItem`). It never deletes them outright.
- **Manifest** at `~/Library/Application Support/Typeshelf/installed.json` maps `FontItem.id` (`google:<family>` / `dafont:<key>` / `fontshare:<slug>`) to the file paths that were installed. Fonts in `~/Library/Fonts` that aren't in the manifest show up as source `.other`.
- **Family names are normalized** (trimmed, case-insensitive) when grouping installed fonts, because real fonts have stray trailing spaces. Use `InstalledFamily.matches(_:)` when comparing names.
- **Projects never install anything.** They're saved to `~/Library/Application Support/Typeshelf/projects.json`, and deleting a project or a card only changes that file. An unreadable file is moved aside, never overwritten.
  - Each entry keeps its own copy of the font (`ProjectFont`), because Dafont has no catalog to look it up in later. `AppModel.liveItem(for:)` prefers a loaded catalog's item. A new `FontItem` field that previewing or installing needs must be added to `ProjectFont` too, and decoded with `decodeIfPresent`.
  - A font can be on a board more than once, so entries have their own ids. On a board, `AppModel.selectedID` is an entry id.
  - Fonts added from the Installed list are `.other` items, previewed from the installed family's files. They have no Install button.
  - Purpose and name fields save when editing ends, not per keystroke, because saving a purpose regroups the board. Keep one grid per purpose group: a single lazy grid with sections shows stale cards after regrouping.
- **Dark mode is the default** (`@AppStorage("appearance")`, applied with `NSApp.appearance`). Any new UI must look right in both themes.
- **Backups never carry font files**, only names. Import downloads each family again, which keeps backups small and means no one's font is passed around in them. `.other` fonts are listed but can't be restored.
- **Restoring a backup never overwrites.** It installs through `FontLibrary.installOrThrow`, which gives a clashing file name a number. `FontLibrary(manifestURL:fontsDirectory:activationScope:)` takes temporary locations and `.process` scope so harnesses don't touch the real fonts.
- **Previews never install anything.** Dafont detail previews download the zip into `~/Library/Caches/Typeshelf/dafont/<key>/` and load the fonts from there with CoreText. Fontshare previews download single styles into `~/Library/Caches/Typeshelf/fontshare/<slug>/styles/`.

## External endpoints (unofficial; most likely to break)

**Google Fonts** (no API key):
- `fonts.google.com/metadata/fonts` is the full catalog. It's cached on disk for 3 days and used as a fallback when offline. Responses may start with the `)]}'` prefix, which `stripXSSIPrefix` removes.
- `fonts.googleapis.com/css2?family=…&text=…` returns tiny subset fonts for list rows. Without `text=` it returns full faces for the detail pane.
  - **The User-Agent must stay simple** (`HTTP.googleUA`). A browser User-Agent gets WOFF2 back instead of TTF.
- `fonts.google.com/download/list?family=…` is the manifest of installable files. Variable files are preferred unless the `preferStatic` setting is on.

**Dafont** (HTML scraping in `Dafont.parse`):
- Each entry in a listing starts at `<div class="lv1left dfbg">`.
  - On listing pages the name is in `<strong>`. Search results have no `<strong>`, and the name is followed by ` by <a`.
  - Font page links carry query strings (`slug.font?fpp=…`).
- Listings are requested with `text=Preview&psize=l&fpp=50`, which makes Dafont return dynamic `img.dafont.com/preview.php` (or `preview_bitmap.php`) URLs. `FontItem.dafontPreviewURL(text:)` swaps in the user's text.
  - Preview images need the `Referer: https://www.dafont.com/` header, or the request gets a 302.
  - The images are black on white. They're converted to template images (invert, then `CIMaskToAlpha`) so they take the current text color.
- Downloads come from `dl.dafont.com/dl/?f=<key>`. Zips are unpacked with `/usr/bin/ditto`. `__MACOSX` folders and `._` files are skipped, and when a font has both OTF and TTF with the same name, the OTF is kept.
- Category IDs are hardcoded in `Dafont.groups`. They were checked against `theme.php?cat=` page titles.

**Fontshare** (no API key; ~100 families):
- `api.fontshare.com/v2/fonts?offset=&limit=` is the catalog JSON (`fonts`, `has_more`, `count_total`). It's paged with `offset`/`limit`, cached on disk for 3 days as `fontshare-catalog.json` (the decoded `Fontshare.Family` subset, not the raw response) and used as a fallback when offline. `views`/`views_recent` become popularity/trending ranks; `license_type` is `itf_ffl` (ITF Free Font License) or `sil_ofl`.
- Each style's `file` is a protocol-relative CDN path with no extension (the bare path 404s). Append `.woff2`, `.woff` or `.ttf`.
  - **Previews use `.woff`.** The `.ttf` and `.woff2` conversions have broken name tables (PostScript and full name are literally `false`, sometimes the family too). `.woff` keeps the real names and CoreText loads it.
  - `api.fontshare.com/v2/css?f[]=<slug>@<weights>` also exists but isn't needed, because the catalog already lists the files. There's no `text=` subsetting.
- `api.fontshare.com/v2/fonts/download/<slug>` redirects to `…/<slug>/zip`, a zip laid out as `<Name>_Complete/Fonts/{OTF,TTF,WEB}/` plus `License/`. `Fontshare.installableFiles` skips `WEB` and installs the static files (OTF over TTF). It uses the variable TTFs only when there are no statics, because they register as a separate "<Name> Variable" family. The `preferStatic` setting only applies to Google Fonts.

## Conventions

- Swift 5 language mode (`swiftLanguageModes: [.v5]`) to avoid strict-concurrency friction. Observable models are `@MainActor @Observable`.
- Keep the app small: SwiftUI + AppKit/CoreText/CoreImage only, and no new dependencies.
- **Visual checks:** this environment has no screen-recording permission, so `screencapture` fails. To check the UI, temporarily add a hook that renders the app's own window with `NSView.cacheDisplay(in:to:)` to a PNG, and remove it before committing.
