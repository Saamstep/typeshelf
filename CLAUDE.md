# Typeshelf

Native SwiftUI macOS app (macOS 14+) for browsing, previewing, installing and removing fonts from Google Fonts and Dafont. Swift Package Manager only. No Xcode project and no third-party dependencies.

## Build & run

```sh
swift build                        # quick compile check
./scripts/build-app.sh             # release build → build/Typeshelf.app (ad-hoc signed, icon generated)
./scripts/build-app.sh --install   # also replaces /Applications/Typeshelf.app
```

Quit the running app (`pkill -x Typeshelf`) before installing over it. There is no test target. To check services without the UI, compile `Models.swift` + `Services/*.swift` with a throwaway `main.swift` using `swiftc -swift-version 5`.

## Layout

- `TypeshelfApp.swift`: single `Window` scene, `Settings` scene, and the AppDelegate. The app quits when its last window closes. It is not a menu-bar app.
- `AppModel.swift`: `AppModel` (sidebar section, selection, preview text and size persisted to UserDefaults), `GoogleBrowser` (whole catalog in memory, filtered and sorted locally), `DafontBrowser` (paged listings, infinite scroll, a `generation` counter to drop stale page loads).
- `Services/GoogleFonts.swift`, `Services/Dafont.swift`: networking and parsing for each source.
- `Services/FontLibrary.swift`: installs, removes and keeps the manifest. It also scans `~/Library/Fonts`.
- `Services/FontLoader.swift`: CoreText descriptor helpers, `FontFace`, and `PreviewCache` (in-memory cache that also de-duplicates in-flight requests).
- `Views/`: one file per area (browse lists, previews and the install button, detail panes, installed list, settings).
- `FontFilter.swift`: pure filter logic: `FontFilter`/`FontTraits` (type and style), `DafontMapping` (types and themes to Dafont lists), and `KeywordSearchParser`.
- `Services/SmartSearch.swift`: natural-language search. It uses on-device Foundation Models (macOS 26+, behind `#if canImport` and `#available`) and falls back to `KeywordSearchParser`. The model only picks types, a theme and a summary. Explicit words always win, because the small model over-constrains.

## Key behaviors (don't break these)

- **Installing means copying files into `~/Library/Fonts`.** That keeps fonts active without the app running, which is a core requirement. Do not switch to `CTFontManagerRegisterFontURLs(.persistent)` or anything that depends on the app. The extra `.session` registration only activates fonts right away.
- **Removing moves files to the Trash** (`FileManager.trashItem`). It never deletes them outright.
- **Manifest** at `~/Library/Application Support/Typeshelf/installed.json` maps `FontItem.id` (`google:<family>` / `dafont:<key>`) to the file paths that were installed. Fonts in `~/Library/Fonts` that aren't in the manifest show up as source `.other`.
- **Family names are normalized** (trimmed, case-insensitive) when grouping installed fonts, because real fonts have stray trailing spaces. Use `InstalledFamily.matches(_:)` when comparing names.
- **Dark mode is the default** (`@AppStorage("appearance")`, applied with `NSApp.appearance`). Any new UI must look right in both themes.
- **Previews never install anything.** Dafont detail previews download the zip into `~/Library/Caches/Typeshelf/dafont/<key>/` and load the fonts from there with CoreText.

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

## Conventions

- Swift 5 language mode (`swiftLanguageModes: [.v5]`) to avoid strict-concurrency friction. Observable models are `@MainActor @Observable`.
- Keep the app small: SwiftUI + AppKit/CoreText/CoreImage only, and no new dependencies.
- **Visual checks:** this environment has no screen-recording permission, so `screencapture` fails. To check the UI, temporarily add a hook that renders the app's own window with `NSView.cacheDisplay(in:to:)` to a PNG, and remove it before committing.
