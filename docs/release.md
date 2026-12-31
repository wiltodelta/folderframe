# App Store release

The procedure for shipping Folderframe. Limits and required fields come from Apple's live App Store Connect help, not from this file.

## Before each release

1. Confirm `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `Folderframe.xcodeproj/project.pbxproj`. Every upload needs a new build number.
2. Run the checks from `README.md`: swift-format, the `FolderframeTests` suite and `scripts/check-ui.sh`.
3. `scripts/release.sh --dry-run` archives Release and checks that the archive contains `PrivacyInfo.xcprivacy` and a dSYM and that its executable contains no Debug launch argument.
4. Recheck `Folderframe/PrivacyInfo.xcprivacy` whenever the app starts using another required-reason API or any data leaves the device. File timestamps use reason `3B52.1` because the app reads only user-selected items. User defaults use `CA92.1`.

## Optional checks on iPhone

- Connect a folder from iCloud Drive, On My iPhone, and each other provider being advertised. Force quit, relaunch, and confirm access survives.
- Play a video in iCloud that is not downloaded. Confirm the download message, then playback.
- Add, rename, and delete an episode in the Files app while Folderframe is open. Confirm the library follows.
- Play a large HEVC MKV with embedded subtitles and several audio tracks. Switch tracks and subtitles, seek, and watch for dropped frames and battery heat.
- Use Control Center and headphone controls during playback; lock the phone and confirm playback pauses and resumes from the same position.
- Check VoiceOver and Reduce Transparency on the main flow.

## App Store Connect

An Account Holder or Admin completes these once:

- Register the explicit bundle ID `com.wiltodelta.folderframe` and create the app record named Folderframe, primary language English (U.S.), SKU `folderframe`. The App Store Connect API cannot create an app record.
- Sign with Xcode-managed distribution: an export with `-allowProvisioningUpdates` uses a cloud-managed Apple Distribution certificate, so no local distribution identity is needed.
- Folderframe 1.0 is a free, iPhone-only app. China mainland stays unavailable until the Security Assessment and the AI-generated content declaration in App Compliance are filed.
- Answer Content Rights, the age rating questionnaire, and App Privacy data collection yourself: they are legal declarations of the account holder, so an agent fills the rest of the listing but not these.
- Keep the policy from `docs/privacy.md` live at `https://wiltodelta.com/projects/folderframe/privacy/` and a support page at `https://wiltodelta.com/projects/folderframe/support/`. Both are served by the `wiltodelta-app` site and linked from the app's empty library and Folders sheet, as Guideline 5.1.1 requires.

## Listing

The App Store page lives in `metadata/`: `metadata/locales/<locale>.json` holds the name, subtitle, description, keywords and promotional text of each App Store Connect locale, with `en-US.json` as the source the translations follow, and `metadata/whats-new.json` holds the release notes of every locale but en-US, whose notes come from the tag. `scripts/asc.py` writes all of them at release, so update the locale file first to keep a `promotionalText` change made in App Store Connect. The app ships in every language of `knownRegions`, the same set as Foldertone, and the page covers every App Store Connect locale; the English storefronts other than the U.S. show `en-US`, and the app languages without an App Store locale (Bulgarian, Kazakh, Lithuanian, Hong Kong Chinese) show the page of their storefront's locale.

- **Category:** Entertainment; secondary Photo & Video
- **Support, marketing and privacy URLs:** the constants at the top of `scripts/asc.py`, the same in every locale.
- **Copyright:** 2026 Victor Kuznetsov
- **Availability:** iPhone only; Apple silicon Mac and Apple Vision Pro distribution is turned off.
- **App Privacy:** Data Not Collected. Tracking: No.
- **Encryption:** `ITSAppUsesNonExemptEncryption` is `NO`.
- **Third-party code:** MobileVLCKit under the LGPL 2.1, linked dynamically as an embedded framework; its license ships in the app's framework and its source is public at VideoLAN.

**Notes for App Review:**

```text
Folderframe plays video files the user already has. It has no account or server, and it opens with an empty library until a folder is chosen.

To review: unzip the attached Folderframe Sample Videos folder into Files (On My iPhone or iCloud Drive), tap + in Folderframe, and choose that folder. "Night Signal" appears under Shows with three episodes, and "Test Pattern" under Movies. Open the show and press Play S01E01; the subtitle menu offers the sidecar subtitle file, and Next episode moves to S01E02. Closing the player adds the show to Continue Watching.

The sample files are synthetic test patterns and tones created for testing.
```

Attach a zip of the folder `scripts/make-fixtures.sh` writes, because a review device may have no videos.

## Screenshots

Capture them last, from the submitted build, with `scripts/capture-store.sh` and `scripts/store-frames.py`, as `README.md` describes; captions live in `scripts/store-frames.json`, and a new language also needs its story in `scripts/story.json`. The frames folder holds one folder per App Store locale. Pass it to `scripts/release.sh --screenshots`: `scripts/asc.py` uploads the frames, removes the old ones once the new ones are processed, and gives es-MX and fr-CA the frames of es-ES and fr-FR; every other locale without frames shows the en-US ones. Use the iPhone device classes App Store Connect currently requires. The project targets iPhone only, so no iPad set is needed.

## Upload and submit

`scripts/release.sh` runs the release through the App Store Connect API, so no Xcode or browser sign-in is needed:

1. Bump `MARKETING_VERSION` or `CURRENT_PROJECT_VERSION`, commit, and push. Wait for CI to pass on that commit.
2. Tag it: `git tag -a vX.Y.Z` with "Folderframe X.Y.Z" as the subject and the What's New text as the body, then push the tag. Translate that text into every locale of `metadata/whats-new.json` and set its `version` to X.Y.Z in the commit being tagged; the release refuses notes written for another version. A first version has no What's New, so its notes are not sent; that holds while every other version is unreleased, such as the 1.0 App Store Connect creates with the app record, which the release renames.
3. Run `scripts/release.sh --dry-run`. It refuses a dirty tree, a tag that is not on HEAD or not annotated, and a commit without passing CI; it first reads App Store Connect and logs every write it would make, then fetches MobileVLCKit, archives and checks the archive.
4. Run `scripts/release.sh` to upload, create or reuse the App Store version, write the page of every locale in `metadata/`, write the name and subtitle of every locale into the new version's app information, wait for processing, attach the build and prepare the review submission. Add `--screenshots FOLDER` when the screenshots change, and `--submit` to send the submission. A build number uploads only once, so after a run that stopped past the upload, or to submit later, finish with `scripts/asc.py release` (`--help` lists its arguments).

The GitHub release follows the App Store on its own: `.github/workflows/publish-release.yml` runs on the schedule in its `cron` line, reads the live version from the public iTunes Lookup API, and when tag `vX.Y.Z` has no GitHub release yet, `scripts/publish_release.py` publishes one titled with the tag subject and described by the tag body. Run it at once with `gh workflow run publish-release.yml`, or locally with `GH_TOKEN=$(gh auth token) uv run --script scripts/publish_release.py --dry-run`. `scripts/release.sh` re-enables the workflow after an upload, because GitHub disables a public repository's schedules after 60 days without activity. Never reuse a tag once a build is public.

### API key

`scripts/release.sh` and `scripts/asc.py` read `ASC_KEY_ID`, `ASC_ISSUER_ID` and optionally `ASC_KEY_PATH` from `.env` (see `.env.example`); `scripts/release.sh` also requires `TMDB_READ_TOKEN`. The key needs the Admin role: an App Manager key reads and prepares versions but fails App Store export with "Cloud signing permission error". Its `.p8` file lives at `~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8` with mode 600 and never enters the repository. The Foldertone team key works for every app of the team. `uv run --script scripts/asc.py check` confirms that the key can read the app. `uv run --script scripts/test_asc.py`, also run by CI, proves that a dry run sends no writes and that only `--submit` sends the submission.
