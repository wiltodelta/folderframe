# Folderframe

**A free video player for iPhone, with no ads and no subscription.**

Choose a folder once, in iCloud Drive or on your iPhone. New videos show up by
themselves, sorted by show and season, with covers and descriptions. MKV, MP4, AVI
and other popular formats play without converting.

No in-app purchases. No tracking. No account.

[**Download on the App Store**](https://apps.apple.com/app/apple-store/id6846177929?pt=129506087&ct=folderframe_github&mt=8)
 · iOS 17+ · iPhone · [Website](https://wiltodelta.com/projects/folderframe/) · by [Victor Kuznetsov](https://wiltodelta.com/)

[![Build](https://github.com/wiltodelta/folderframe/actions/workflows/build.yml/badge.svg)](https://github.com/wiltodelta/folderframe/actions/workflows/build.yml)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="screenshots/library-dark.png">
    <img src="screenshots/library.png" alt="Folderframe library with Continue Watching, three shows and movies, each with its own cover" width="260">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="screenshots/show-dark.png">
    <img src="screenshots/show.png" alt="Sky Journal with a cover, rating, description, a Resume S01E02 button and its episodes" width="260">
  </picture>
  <img src="screenshots/movie.png" alt="Details of the movie Summer Drift with a cover, rating and description" width="260">
</p>
<p align="center">
  <img src="screenshots/playback.png" alt="Above the Pines playing full screen with English subtitles" width="800">
</p>

## What it does

- **Keeps itself up to date.** Choose a folder once. Videos you add to it appear in
  the library, and removed ones disappear. Put a file into iCloud Drive on your Mac
  and watch it on your iPhone; it downloads when you play it.
- **Plays what you have.** MKV, MP4, MOV, AVI, WMV, WebM and other formats VLC plays,
  including HEVC, AC-3 and DTS.
- **Sorts shows by season.** `Show.S01E02.mkv` becomes season 1, episode 2. Movies
  get a list of their own.
- **Adds covers and descriptions.** Titles, ratings and pictures come from TMDB,
  in your language when available. You can turn this off.
- **Remembers your place.** Continue Watching keeps every unfinished episode and
  movie, and the next episode starts by itself.
- **Handles subtitles and audio.** Embedded subtitles, `.srt` files beside the
  video or in a `Subs` folder, several audio tracks, and speed from 0.5x to 2x.
- **Leaves your files alone.** Folderframe reads videos where they are, without
  copying, changing or deleting them.

## Get started

1. Tap **+** and choose one or more folders, or individual videos, in Files.
2. Tap a show and press **Play**.

Names such as `Show.S01E02.Title.mkv`, `Show 1x02.mp4` and
`Show/Season 1/02 - Title.mkv` are recognized as episodes. Everything else is a
movie; a year in the name, as in `Summer Drift (2025).mkv`, helps to find its cover.

See [docs/product.md](docs/product.md) for the full behavior.

## Privacy

Folderframe has no developer server. To find covers it sends TMDB the names of
shows, and the names of movies only when the file name has a year or a release
tag. Turn off Episode details in Folders to play local files with no lookups. The
[privacy policy](docs/privacy.md) has the details.

## Help and ideas

[Report a problem or suggest a feature](https://github.com/wiltodelta/folderframe/issues/new/choose).
To change the code, start with [CONTRIBUTING.md](CONTRIBUTING.md).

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

```sh
scripts/capture-store.sh /tmp/screens
uv run scripts/store-frames.py /tmp/screens /tmp/frames
```

The first command draws the scenes, encodes the videos and photographs the running
app on a disposable Simulator. The second sets the screens into the App Store
frames. The shows, movies and covers were all made up for the screenshots, and TMDB is
never contacted. The scripts need ffmpeg, uv and Chrome.

## License

Folderframe is licensed under the [Apache License 2.0](LICENSE). MobileVLCKit
is licensed under the GNU LGPL 2.1 and is linked dynamically as a separate
framework inside the app; its license ships with it in `Vendor/`, and its
source is available from VideoLAN.

This product uses the TMDB API but is not endorsed or certified by TMDB.

Made by [Victor Kuznetsov](https://wiltodelta.com/).
