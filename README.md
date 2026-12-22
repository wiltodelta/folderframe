# Folderframe

**Play videos from your iPhone or iCloud Drive.**

Choose a folder in Files. Folderframe groups shows by season and lists movies
separately. Add `Sky Journal.S01E02.Above the Pines.mkv` and you'll find
**Above the Pines** in season 1 of **Sky Journal**. New episodes appear as
you add them to the folder.

No ads. No tracking. No account required. No subscriptions.

[**Download on the App Store**](https://apps.apple.com/app/apple-store/id6846177929?pt=129506087&ct=folderframe_github&mt=8)
 · iOS 17+ · iPhone

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="screenshots/library-dark.png">
    <img src="screenshots/library.png" alt="Folderframe library with Continue Watching, shows and movies" width="260">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="screenshots/show-dark.png">
    <img src="screenshots/show.png" alt="Two seasons of Sky Journal with a Resume S01E02 button" width="260">
  </picture>
  <img src="screenshots/playback.png" alt="Above the Pines playing with English subtitles and playback controls" width="260">
</p>

## How it works

1. Tap **+** and choose one or more folders, or individual videos, in Files.
2. Shows and seasons are recognized from names such as `Show.S01E02.Title.mkv`,
   `Show 1x02.mp4`, or `Show/Season 1/02 - Title.mkv`. Everything else is a movie.
3. Tap a show and press **Play**. Folderframe remembers where you stopped,
   marks finished episodes, and starts the next one.
4. The menu above the list shows all your videos or a single folder's, and
   each show and video shows localized titles and 16:9 previews (from TMDB,
   falling back to TVmaze, local container tags, and non-black VLC frames).

The player handles MKV, MP4, MOV, AVI and the other formats VLC plays,
including HEVC, AC-3, DTS and embedded subtitles. Subtitle files beside a
video, or in a `Subs` folder, are offered in the subtitle menu.

See [docs/product.md](docs/product.md) for the full behavior.

## Your files stay yours

Folderframe reads your files without copying or changing them. It has no
developer server. For offline playback of local files, turn off Episode details
in Folders. See the [privacy policy](docs/privacy.md) for what TMDB and TVmaze
receive when lookups are on.

## Build from source

Folderframe uses [MobileVLCKit](https://code.videolan.org/videolan/VLCKit),
fetched from VideoLAN's official release and verified by checksum. It is about
1 GB unpacked, so it lives in the ignored `Vendor/` folder:

```sh
scripts/fetch-vlckit.sh
open Folderframe.xcodeproj
```

Checks:

```sh
xcrun swift-format lint --strict --recursive Folderframe FolderframeTests FolderframeUITests
xcodebuild test -project Folderframe.xcodeproj -scheme Folderframe \
  -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:FolderframeTests
scripts/check-ui.sh   # real VLC playback of synthetic MKV fixtures; needs ffmpeg and uv
```

`scripts/check-ui.sh` runs on iPhone 17; add `--device-type com.apple.CoreSimulator.SimDeviceType.iPhone-Duo` for iPhone Duo, which on Xcode 27.2 needs its own runtime (`xcodebuild -downloadPlatform iOS -buildVersion 24B91016s`). The Duo moves navigation-bar items out of the navigation bar, so UI tests find bar buttons by identifier. XCUITest cannot rotate the Duo simulator, so the playback test skips its landscape step there; pose it in Device Hub or with RocketSim instead.

## Reproduce the screenshots

Run `uv run scripts/make-story.py "/path/to/Flight Log"` with a new folder
and ffmpeg installed. This draws the balloon flights, encodes the episodes
and movies, and writes an English SRT file. The codec tests and App Review
sample still use `scripts/make-fixtures.sh`.

On a disposable iPhone simulator, set `TEST_RUNNER_FOLDERFRAME_STORY` to the
absolute path of that folder and run `xcodebuild test` with the same scheme
and destination as above, replacing the test filter with
`-only-testing:FolderframeUITests/FolderframeUITests/testStoreStory`.
The test saves screenshots in the result bundle. Capture the Files locations
separately on a device with iCloud Drive enabled.

## License

Folderframe is licensed under the [Apache License 2.0](LICENSE). MobileVLCKit
is licensed under the GNU LGPL 2.1 and is linked dynamically as a separate
framework inside the app; its license ships with it in `Vendor/`, and its
source is available from VideoLAN.
