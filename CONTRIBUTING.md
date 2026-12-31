# Contributing

Bug reports and ideas are welcome in
[Issues](https://github.com/wiltodelta/folderframe/issues/new/choose). For a larger
change, open an issue first so we can agree on the behavior.

## Set up

```sh
scripts/fetch-vlckit.sh
open Folderframe.xcodeproj
```

A build without `TMDB_READ_TOKEN` uses TVmaze for shows and has no movie covers. To use
TMDB, copy `.env.example` to `.env`, add your own token, and pass it to `xcodebuild` as
`TMDB_READ_TOKEN=...`.

## Before a pull request

- Run the checks listed in the [README](README.md#build-from-source).
- For a file name that is recognized wrongly, add a test with that name to
  `FolderframeTests`. Lookups stay out of `EpisodeParser`: it reads only the name.
- Translate every new string in `Folderframe/Localizable.xcstrings`.
- Keep [docs/product.md](docs/product.md) and [docs/privacy.md](docs/privacy.md) true to
  the code.

Use names you made up in tests and screenshots, not real shows or files.
