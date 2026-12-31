# Product model

Folderframe plays the video files a person already keeps in Files: a folder on the iPhone, in iCloud Drive, or with another Files provider. It recognizes shows, seasons, and episodes from file and folder names, remembers where each video stopped, and keeps up as the folder changes. For recognized shows and movies, it can look up localized titles and 16:9 stills on TMDB (or TVmaze in source builds without a TMDB token; on by default and can be turned off in Folders to stay completely offline).

## Library

One screen, with a native navigation title, toolbar, and search. Add from Files opens the system picker for folders and individual videos, with multiple selection. An empty library shows the film-strip artwork and the same picker behind Choose files or folders, as Foldertone's empty library does. Folders appears once a source is connected and opens the connected sources, where the button on its row, a swipe, or touching and holding the row disconnects a folder after confirmation (disconnecting never touches its files), Episode details can be turned off for offline use, and TMDB (or TVmaze in source builds without a TMDB token), Privacy Policy, and Support are linked.

As Foldertone chooses between all music and one folder's playlist, a capsule menu at the top of the list shows all videos or a single connected folder's, with their number beside it; the choice is remembered, a folder added while another is shown takes its place, and Continue Watching, shows, movies and the next episode all follow it. A single connected file appears only among all videos. Each video and show row leads with a 16:9 preview: a cached episode still or movie backdrop from TMDB (or TVmaze episode still when built without a TMDB token) when available, including for videos still in iCloud, or a 16:9 frame that VLC takes from a local file, one file at a time, skipping dark or flat frames by probing later positions. A video still only in iCloud without a remote still keeps a film glyph rather than starting a download, and gets a VLC frame once the download finishes. Previews and cached catalog entries of videos that leave the library are deleted. At accessibility text sizes the preview sits above the row's text.

The library has three sections:

- **Continue Watching**: unfinished videos, then the next unwatched episode of each show the person has been watching, most recent first, showing each episode's preview.
- **Shows**: one row per show with its show cover (16:9 TMDB backdrop, poster fallback, or next-up episode preview), localized title, premiere year, and episode/unwatched counts. A show's screen opens with a cover banner, year, rating, and expandable overview when online metadata is available, followed by Play or Resume and its seasons (using custom season names when present; Season 0 is Specials, listed last and not counted as a season, so a show starts at its first episode), with episode runtimes and short overviews.
- **Movies**: every video that is not an episode, with localized title, release year, and short overview when matched on TMDB. Tapping plays immediately; a trailing Details button and context menu open a sheet with the full artwork, rating, and overview.

Swiping a video right, in any section, or touching and holding it, marks it watched or unwatched. While the first scan runs, a progress indicator stands in for the empty list. A search with no match shows the system's no-results state over the list.

## Recognizing shows

`EpisodeParser` reads the path below the connected folder, the connected folder's own name included:

- A marker in the filename: `S01E02` (also `s1 e2`, `S01.E02`, multi-episode `S01E01E02`), `1x02`, or `Season 1 Episode 2`. Text before the marker is the show; text after it, up to release tags such as `1080p` or `WEB-DL`, is the episode title; a word that also occurs in titles, such as `Web` or `Extended`, is cut only right before another tag. Without text before the marker, the show is the nearest folder that is not a season folder.
- A numbered file inside a season folder (`Season 2`, `S02`, `Сезон 2`, `Staffel 2`): `Show/Season 2/03 - Title.mkv`. A season folder that names its show, such as `Mr Robot Season 4`, names the show itself. A release folder such as `Show.S02.1080p` names the show of the marked files inside it.
- Anything else is a movie. The last plausible year in its name is the release year; a year further ahead than the next one stays in the title, as in `Blade Runner 2049`.

Spellings that differ only in case, accents, or punctuation are one show; the most common spelling names it.

After a scan, `MediaMetadata` reads embedded container tags locally through VLC, one downloaded file at a time, without touching iCloud placeholders or the network. Filename parsing still wins; container tags fill in a missing episode title, a missing movie year, or show/season/episode info for a bare filename, while discarding filename-fallback and release-tag noise. When Episode details is enabled, `ShowCatalog` queries TMDB (using the build-time `TMDB_READ_TOKEN` and the device's preferred language) once per recognized show and season, plus exact-match movies whose file name has a release year or a release tag (other videos are never looked up, so a home video's name stays on the device), caching show covers, localized titles, years, ratings, overviews, custom season names, episode runtimes, and 16:9 stills/backdrops locally; builds without a TMDB token fall back to keyless TVmaze for shows. Search matches both localized and file/folder names. For episodes, filename and local container titles still take precedence over online titles.

## Playback

MobileVLCKit plays every container and codec VLC supports, including MKV with HEVC, AC-3, DTS, and embedded ASS or PGS subtitles. The player opens full screen and follows the system player: controls fade while playing and are up when paused, by the person or the system, while downloading, after a failure, or with VoiceOver. In portrait the title takes its own line below the buttons. It has Close, the subtitle menu, the AirPlay and audio output button, and a More menu with Playback Speed and, when a file has several, its audio tracks; back and forward 10 seconds, play and pause, a thin timeline that thickens while dragged, and Next episode. A tap shows or hides the controls, a double tap on either half skips 10 seconds and briefly shows the direction when the controls are hidden, and a swipe down closes the player. Track names drop VLC's numbering, and repeated names are numbered. A file VLC cannot read shows Can't play this video and is not marked watched; when a file cannot be reached or downloaded, Try Again starts it over. The timeline and transport buttons run left to right in every language. Picture in Picture is not offered: MobileVLCKit 3 draws into its own view, not an AVPlayerLayer the system could take over. Subtitle files beside a video that carry the video's name, alone or followed by a language, a label such as `forced`, or a release tag, or in a `Subs` folder beside it, are offered with its embedded tracks. Chinese subtitles show as boxes: since iOS 18 the system's only full Chinese font, PingFang, uses the `hvgl` outline format, which VLC's FreeType cannot read, so the Chinese store pages do not mention subtitles.

At the end of an episode the next one starts; at the end of a movie or a show's last episode the player closes. Video pauses when the app goes to the background, when headphones disconnect, and when a call or another app interrupts the sound. Lock Screen and Control Center show the title, artwork, and position and accept play, pause, skip, and seeking while the app is in the foreground.

## Watch progress

Progress is keyed by the file's exact byte size, so renaming, moving, or reconnecting the same file keeps its position. Positions within the first 30 seconds restart from the beginning. Reaching 92 percent marks a video watched and clears its position. Progress is saved when pausing, closing, switching videos, and every 30 seconds of playback.

After two videos played to the end, returning to the library may show the system's App Store rating prompt, at most once per version and once in 90 days.

## Source of truth

The connected folders determine the library. A scan lists videos and their sidecar subtitles without reading or copying video data, so it is fast even for large files; preview frames are taken afterwards, separately from the scan. A complete scan replaces that source's snapshot; a folder that cannot be read, or a listing that stops early, keeps its last complete snapshot and reports the problem. Overlapping sources show a file once.

File presenters observe the connected folders while the app is in the foreground and coalesce bursts of changes into one scan; returning to the foreground rescans. There is no periodic polling. Pull to refresh scans immediately.

A video in iCloud that is not on the device yet downloads when it is played, through a coordinated read, and plays once the download completes. The library shows how many videos are still only in iCloud.
