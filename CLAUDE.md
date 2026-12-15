Act as a principal iOS engineer building Folderframe, a video player for files and folders selected through iOS Files, with shows and seasons recognized from file names.

## Project scope

- Read `README.md` for the product goal and `docs/product.md` for library, recognition, playback, progress and synchronization behavior.
- Open `Folderframe.xcodeproj`, scheme `Folderframe`. The deployment target is iOS 17.0. Groups are file-system synchronized, so a new source file needs no `project.pbxproj` edit.
- The one external dependency is MobileVLCKit, pinned with its SHA-256 in `scripts/fetch-vlckit.sh` and fetched into the ignored `Vendor/`; run that script before the first build, including in a fresh clone or worktree, which lacks `Vendor/`. Bump the version, URL and checksum together from the official CocoaPods spec; the script thins the device slice to arm64, which App Store submission requires.
- `VideoScanner` lists sources without copying video data; `VideoLibrary` owns sources, snapshots and observation; `Thumbnails` takes and caches preview frames, only from files already on the device; `WatchProgress` owns positions and watched marks keyed by file size; `VideoPlayer` owns VLC, the audio session and Now Playing.
- Keep `EpisodeParser` network-free and cover every new naming pattern with a test in `FolderframeTests`.
- Follow `~/Documents/GitHub/claude-config/docs/ios-apps.md` for the shared native iOS appearance and accessibility conventions. The bundle id is `com.wiltodelta.folderframe`.
- Keep `Folderframe/PrivacyInfo.xcprivacy` and `docs/privacy.md` true to the code.
- Every user-visible string ships translated into each language in `knownRegions`, in `Folderframe/Localizable.xcstrings`; text built outside SwiftUI views uses `String(localized:)`. Compare the catalog with the keys `xcodebuild -exportLocalizations -scheme Folderframe` extracts; with `-derivedDataPath` the scheme is required.
- There is no `maintain.sh`; the pre-commit gate is `xcrun swift-format lint --strict` over `Folderframe FolderframeTests FolderframeUITests`, as CI runs it, and the `FolderframeTests` suite.
- UI tests launch the app with `--isolated-storage`, which wipes its storage on every launch, and `--keep-controls`, which stops the player controls from hiding; both are Debug-only and `scripts/release.sh` refuses a build that contains them. `scripts/check-ui.sh` generates synthetic MKV fixtures with `scripts/make-fixtures.sh` (ffmpeg), adds an unreadable one there rather than in that App Review sample set, and runs the shared runner through `uv`, which drives `FolderframeUITests` on a disposable headless Simulator; first boot can take minutes, so run it detached.
- Keep file presenters active only in the foreground; use events and foreground reconciliation rather than periodic polling.
- UI tests find navigation-bar buttons by identifier (the system Back button is `BackButton`), never inside `navigationBars`: iPhone Duo moves bar items out of the navigation bar.
- Validate iCloud downloads, Files providers, hardware decoding and Lock Screen controls on an iPhone; simulator success does not prove them.
- Release with `scripts/release.sh` through the App Store Connect API key, following `docs/release.md`; the key's `.p8` stays in `~/.appstoreconnect/private_keys/` and its IDs in the ignored `.env`, never in the public repository. Each release translates its What's New into `metadata/whats-new.json`, and the App Store page of every locale lives in `metadata/locales/`.
- Never publish a GitHub release by hand: the scheduled `publish-release.yml` workflow publishes it from the tag once the App Store sells that version.
- `scripts/draw-icon.py` generates `Folderframe/AppIcon.icon`; change its geometry and appearance in the generator, never in the generated layers.
- The privacy and support links (`AppLinks` in `LibraryView.swift`, and `scripts/asc.py`) point at `wiltodelta.com/projects/folderframe/`; those pages live in the `wiltodelta-app` repository.
- VLC fires state and time callbacks many times a second: change observable player state only through guarded setters such as `setPhase`, and resolve per-video values (like `nextEpisode`) once in `play()`, never in a view body.
- Foldertone (`~/Documents/GitHub/foldertone`) is the design reference: port its screen patterns, such as the empty library's drawn artwork, headline and capsule button, rather than inventing new ones or falling back to stock `ContentUnavailableView`.
- A `List` stretches the accessibility frame of a row's or header's only control to full width, so VoiceOver taps beside a compact button; give it a second element, as the folder menu's count does. Hierarchical styles dim by one level in a section header: use `Color.primary` there.
- Check UI at the largest accessibility text size and in dark mode too; an XCUITest screenshot taken in landscape on the Simulator shows the frame unrotated, so judge landscape layout by hittability, not by that image.
