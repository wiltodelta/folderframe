# Folderframe

**Your folders, your shows.**

Folderframe plays the video files you already have on your iPhone. Choose a
folder in Files or iCloud Drive and it becomes a library: shows grouped into
seasons and episodes, movies on their own, and Continue Watching at the top.

Add new episodes to the folder and they appear. Your original files are only
read, never copied or changed.

[**Download on the App Store**](https://apps.apple.com/app/folderframe/id6846177929)
 · iOS 17+ · iPhone

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="screenshots/library-dark.png">
    <img src="screenshots/library.png" alt="Folderframe library with Continue Watching, shows and movies" width="260">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="screenshots/show-dark.png">
    <img src="screenshots/show.png" alt="A show with its season, episodes and a Play button" width="260">
  </picture>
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

There is no account, no developer server, no ads and no tracking. Online
episode and movie details (TMDB / TVmaze) can be turned off in Folders to stay
completely offline; see the [privacy policy](docs/privacy.md).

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

## License

Folderframe is licensed under the [Apache License 2.0](LICENSE). MobileVLCKit
is licensed under the GNU LGPL 2.1 and is linked dynamically as a separate
framework inside the app; its license ships with it in `Vendor/`, and its
source is available from VideoLAN.
