# Typeshelf

Native SwiftUI macOS app (macOS 14+) for browsing, previewing, installing and removing fonts from Google Fonts, Dafont and Fontshare. Swift Package Manager only. No Xcode project and no third-party dependencies.

## Build & run

```sh
swift build                        # quick compile check
./scripts/build-app.sh             # release build → build/Typeshelf.app (ad-hoc signed, icon generated)
./scripts/build-app.sh --install   # also replaces /Applications/Typeshelf.app
```

Quit the running app (`pkill -x Typeshelf`) before installing over it. There is no test target. To check services without the UI, compile `Models.swift` + `Services/*.swift` with a throwaway `main.swift` using `swiftc -swift-version 5`.

## Layout

- `TypeshelfApp.swift`: single `Window` scene, `Settings` scene, and the AppDelegate. The app quits when its last window closes. It is not a menu-bar app.
- `AppModel.swift`: `AppModel` (sidebar section, selection, preview text and size persisted to UserDefaults), `GoogleBrowser` and `FontshareBrowser` (whole catalog in memory, filtered and sorted locally), `DafontBrowser` (paged listings, infinite scroll, a `generation` counter to drop stale page loads).
- `Services/GoogleFonts.swift`, `Services/Dafont.swift`, `Services/Fontshare.swift`: networking and parsing for each source.
- `Services/FontLibrary.swift`: installs, removes and keeps the manifest. It also scans `~/Library/Fonts`.
- `Services/FontLoader.swift`: CoreText descriptor helpers, `FontFace`, and `PreviewCache` (in-memory cache that also de-duplicates in-flight requests).
- `Views/`: one file per area (browse lists, previews and the install button, detail panes, installed list, settings).

## Key behaviors (don't break these)

- **Installing means copying files into `~/Library/Fonts`.** That keeps fonts active without the app running, which is a core requirement. Do not switch to `CTFontManagerRegisterFontURLs(.persistent)` or anything that depends on the app. The extra `.session` registration only activates fonts right away.
- **Removing moves files to the Trash** (`FileManager.trashItem`). It never deletes them outright.
- **Manifest** at `~/Library/Application Support/Typeshelf/installed.json` maps `FontItem.id` (`google:<family>` / `dafont:<key>` / `fontshare:<slug>`) to the file paths that were installed. Fonts in `~/Library/Fonts` that aren't in the manifest show up as source `.other`.
- **Family names are normalized** (trimmed, case-insensitive) when grouping installed fonts, because real fonts have stray trailing spaces. Use `InstalledFamily.matches(_:)` when comparing names.
- **Dark mode is the default** (`@AppStorage("appearance")`, applied with `NSApp.appearance`). Any new UI must look right in both themes.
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
