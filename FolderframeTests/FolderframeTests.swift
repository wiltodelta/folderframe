import AVFoundation
import OSLog
import UIKit
import XCTest

@testable import Folderframe

final class EpisodeParserTests: XCTestCase {
  private func parse(_ path: String) -> ParsedVideo {
    EpisodeParser.parse(path.split(separator: "/").map(String.init))
  }

  func testReleaseNameEpisode() {
    let video = parse("TV/The.Expanse.S02E05.Home.1080p.WEB-DL.x264.mkv")
    XCTAssertEqual(video.kind, .episode(show: "The Expanse", season: 2, episode: 5))
    XCTAssertEqual(video.title, "Home")
  }

  func testCrossFormatAndMultiEpisode() {
    XCTAssertEqual(
      parse("Dark 1x03 Past and Present.mp4").kind, .episode(show: "Dark", season: 1, episode: 3))
    XCTAssertEqual(
      parse("Show.S01E01E02.720p.mkv").kind, .episode(show: "Show", season: 1, episode: 1))
    XCTAssertEqual(parse("Show s1 e7.avi").kind, .episode(show: "Show", season: 1, episode: 7))
  }

  func testShowFromFolderWhenNameHasOnlyCode() {
    let video = parse("Severance/Season 2/S02E01.mkv")
    XCTAssertEqual(video.kind, .episode(show: "Severance", season: 2, episode: 1))
    XCTAssertEqual(video.title, "")
  }

  func testNumberedFilesInSeasonFolder() {
    let video = parse("Shows/Чернобыль/Сезон 1/02 - Please Remain Calm.mkv")
    XCTAssertEqual(video.kind, .episode(show: "Чернобыль", season: 1, episode: 2))
    XCTAssertEqual(video.title, "Please Remain Calm")
    XCTAssertEqual(
      parse("Fargo/Season 03/Episode 4.mkv").kind, .episode(show: "Fargo", season: 3, episode: 4))
  }

  func testSeasonFolderNamedAfterShow() {
    XCTAssertEqual(
      parse("Downloads/Mr Robot Season 4/03 Not Found.mkv").kind,
      .episode(show: "Mr Robot", season: 4, episode: 3))
  }

  func testMovies() {
    let movie = parse("Movies/Blade.Runner.2049.2017.2160p.UHD.BluRay.mkv")
    XCTAssertEqual(movie.kind, .movie(year: 2017))
    XCTAssertEqual(movie.title, "Blade Runner 2049")
    let plain = parse("Movies/Amélie (2001).mkv")
    XCTAssertEqual(plain.kind, .movie(year: 2001))
    XCTAssertEqual(plain.title, "Amélie")
    XCTAssertEqual(parse("Home video.mov").kind, .movie(year: nil))
    XCTAssertEqual(parse("Home video.mov").title, "Home video")
  }

  func testTitlesKeepWordsThatAreAlsoReleaseTags() {
    XCTAssertEqual(parse("Charlotte's Web (2006).mkv").title, "Charlotte's Web")
    XCTAssertEqual(parse("Madame.Web.2024.1080p.WEB-DL.mkv").title, "Madame Web")
    XCTAssertEqual(parse("Into the Web.mkv").title, "Into the Web")
    XCTAssertEqual(parse("Show.S01E01.Pilot.PROPER.WEB.x264-GRP.mkv").title, "Pilot")
    XCTAssertEqual(parse("Show.S01E01.Pilot.WEB.DL.mkv").title, "Pilot")
    XCTAssertEqual(parse("Show.S01E01.EXTENDED.720p.mkv").title, "")
    let future = parse("Blade Runner 2049.mkv")
    XCTAssertEqual(future.kind, .movie(year: nil))
    XCTAssertEqual(future.title, "Blade Runner 2049")
  }

  func testReleaseFoldersAndBracketsNameOneShow() {
    XCTAssertEqual(
      parse("TV/Breaking.Bad.S01.1080p.BluRay/S01E01.mkv").kind,
      .episode(show: "Breaking Bad", season: 1, episode: 1))
    XCTAssertEqual(
      parse("TV/Breaking Bad (S02)/S02E01.mkv").kind,
      .episode(show: "Breaking Bad", season: 2, episode: 1))
    XCTAssertEqual(parse("Galaxy S10/01 clip.mp4").kind, .movie(year: nil))
    XCTAssertEqual(
      parse("Shameless (2011) S01E02.mkv").kind,
      .episode(show: "Shameless (2011)", season: 1, episode: 2))
  }

  func testShowKeyMergesSpellings() {
    XCTAssertEqual(EpisodeParser.showKey("The.Office"), EpisodeParser.showKey("the office"))
    XCTAssertEqual(EpisodeParser.showKey("Amélie"), EpisodeParser.showKey("amelie"))
  }
}

final class ScannerTests: XCTestCase {
  private var root: URL!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "FolderframeTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: root)
  }

  private func make(_ path: String, bytes: Int = 16) throws {
    let url = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(repeating: 7, count: bytes).write(to: url)
  }

  func testScanFindsVideosAndSubtitlesWithoutCopying() async throws {
    try make("Show/Season 1/Show.S01E01.mkv", bytes: 10)
    try make("Show/Season 1/Show.S01E01.en.srt")
    try make("Show/Season 1/Subs/Show.S01E02/2_English.srt")
    try make("Show/Season 1/Show.S01E02.mkv", bytes: 20)
    try make("Movie (1999).mp4", bytes: 30)
    try make("notes.txt")

    let result = try await VideoScanner().scan(root, sourceID: "s")
    XCTAssertEqual(
      result.videos.map(\.relativePath),
      ["Movie (1999).mp4", "Show/Season 1/Show.S01E01.mkv", "Show/Season 1/Show.S01E02.mkv"])
    XCTAssertEqual(result.videos[1].subtitles, ["Show/Season 1/Show.S01E01.en.srt"])
    XCTAssertEqual(result.videos[2].subtitles, ["Show/Season 1/Subs/Show.S01E02/2_English.srt"])
    XCTAssertEqual(result.videos[2].size, 20)
    XCTAssertEqual(result.videos[0].parsed.kind, .movie(year: 1999))
  }

  func testSubtitlesOfOtherVideosAreNotOffered() {
    func offered(_ video: String, _ files: String...) -> [String] {
      VideoScanner.subtitles(for: [video], among: files.map { [$0] })
    }
    XCTAssertEqual(offered("Lesson 1.mkv", "Lesson 10.srt", "Lesson 1 2.srt"), [])
    XCTAssertEqual(offered("Dune.mkv", "Dune Part Two.en.srt", "Dune.Part.Two.en.srt"), [])
    let own = [
      "Dune.1080p.srt", "Dune.English.srt", "Dune.en.OpenSubtitles.srt", "Dune.forced.srt",
      "Dune.ger.srt", "Dune.pt-BR.srt", "Dune.rus.srt", "Dune.srt", "Dune.русский.srt",
      "Dune[en].srt", "Dune_eng.srt",
    ]
    XCTAssertEqual(
      Set(VideoScanner.subtitles(for: ["Dune.mkv"], among: own.map { [$0] })), Set(own))
  }

  func testIdentityIsStableAcrossScans() async throws {
    try make("A/clip.mkv")
    let first = try await VideoScanner().scan(root, sourceID: "s")
    let second = try await VideoScanner().scan(root, sourceID: "s")
    XCTAssertEqual(first.videos.map(\.id), second.videos.map(\.id))
  }
}

@MainActor
final class WatchProgressTests: XCTestCase {
  private var url: URL!

  override func setUp() {
    url = FileManager.default.temporaryDirectory.appendingPathComponent(
      "progress-\(UUID().uuidString).json")
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: url)
  }

  private func video(size: Int64, path: String = "a.mkv") -> Video {
    Video(
      id: path, sourceID: "s", relativePath: path, sourcePath: path, size: size,
      parsed: ParsedVideo(kind: .movie(year: nil), title: path))
  }

  func testResumeFinishAndPersistence() {
    let store = WatchProgress(url: url)
    let clip = video(size: 100)
    store.record(clip, position: 10, duration: 1000)
    XCTAssertNil(store.resumePosition(for: clip), "the first seconds restart from the beginning")
    store.record(clip, position: 400, duration: 1000)
    XCTAssertEqual(store.resumePosition(for: clip), 400)
    store.record(clip, position: 950, duration: 1000)
    XCTAssertTrue(store.isWatched(clip))
    XCTAssertNil(store.resumePosition(for: clip))
    XCTAssertTrue(WatchProgress(url: url).isWatched(clip), "progress survives a relaunch")
  }

  func testUnreadableProgressIsSetAsideBeforeSaving() throws {
    let damaged = Data("{damaged".utf8)
    try damaged.write(to: url)
    let aside = url.appendingPathExtension("unreadable")
    defer { try? FileManager.default.removeItem(at: aside) }
    WatchProgress(url: url).setWatched(video(size: 100), true)
    XCTAssertEqual(try Data(contentsOf: aside), damaged)
    XCTAssertTrue(WatchProgress(url: url).isWatched(video(size: 100)))
  }

  func testProgressFollowsTheFileAcrossRenames() {
    let store = WatchProgress(url: url)
    store.record(video(size: 555, path: "old.mkv"), position: 120, duration: 600)
    XCTAssertEqual(store.resumePosition(for: video(size: 555, path: "Renamed/new.mkv")), 120)
  }
}

final class MediaTrackTests: XCTestCase {
  func testTrackNamesDropVLCDecoration() {
    XCTAssertEqual(
      MediaTrack.displayNames(["Track 1 - [English]", "Track 2 - [Русский]", "Commentary"]),
      ["English", "Русский", "Commentary"])
  }

  func testRepeatedNamesAreNumbered() {
    XCTAssertEqual(
      MediaTrack.displayNames(["Track 1 - [English]", "Track 2 - [English]", "Track 3"]),
      ["English 1", "English 2", "Track 3"])
  }
}

final class AudioSessionTests: XCTestCase {
  func testLostHeadphonesAndCallsPausePlayback() {
    func route(_ reason: AVAudioSession.RouteChangeReason) -> Notification {
      Notification(
        name: AVAudioSession.routeChangeNotification,
        userInfo: [AVAudioSessionRouteChangeReasonKey: reason.rawValue])
    }
    func interruption(_ type: AVAudioSession.InterruptionType) -> Notification {
      Notification(
        name: AVAudioSession.interruptionNotification,
        userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue])
    }
    XCTAssertTrue(VideoPlayer.interruptsPlayback(route(.oldDeviceUnavailable)))
    XCTAssertFalse(VideoPlayer.interruptsPlayback(route(.newDeviceAvailable)))
    XCTAssertTrue(VideoPlayer.interruptsPlayback(interruption(.began)))
    XCTAssertFalse(VideoPlayer.interruptsPlayback(interruption(.ended)))
  }
}

final class FrameMetricsTests: XCTestCase {
  private func makeImage(
    width: Int = 64, height: Int = 36, pixel: (_ x: Int, _ y: Int) -> UInt8
  ) throws -> CGImage {
    var bytes = [UInt8](repeating: 0, count: width * height)
    for y in 0..<height {
      for x in 0..<width {
        bytes[y * width + x] = pixel(x, y)
      }
    }
    let context = try XCTUnwrap(
      CGContext(
        data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    return try XCTUnwrap(context.makeImage())
  }

  func testDetectsBlankAndUsableFrames() throws {
    let black = try makeImage { _, _ in 0 }
    XCTAssertTrue(Thumbnails.frameMetrics(of: black).isBlank)

    let white = try makeImage { _, _ in 255 }
    XCTAssertTrue(Thumbnails.frameMetrics(of: white).isBlank)

    // Black frame with a tiny bright subtitle line stays blank.
    let blackWithSubtitle = try makeImage { x, y in
      y == 28 && x >= 24 && x < 40 ? 255 : 0
    }
    XCTAssertTrue(Thumbnails.frameMetrics(of: blackWithSubtitle).isBlank)

    // Letterboxed frame with real mid-frame contrast is accepted.
    let letterboxedScene = try makeImage { x, y in
      if y < 4 || y >= 32 { return 0 }
      return (x / 8 + y / 6).isMultiple(of: 2) ? 40 : 190
    }
    XCTAssertFalse(Thumbnails.frameMetrics(of: letterboxedScene).isBlank)
  }
}

final class MediaMetadataTests: XCTestCase {
  private let bareEpisode = ParsedVideo(
    kind: .episode(show: "Brooklyn Nine Nine", season: 2, episode: 12), title: "")

  func testCleansEpisodeTitlesAndRejectsNoise() {
    let filename = "Brooklyn.Nine.Nine.S02E12.1080p.WEB-DL.mkv"
    XCTAssertEqual(
      MediaMetadata.clean(
        RawMediaMetadata(title: "Beach House"), filename: filename, parsed: bareEpisode
      ).title, "Beach House")
    XCTAssertEqual(
      MediaMetadata.clean(
        RawMediaMetadata(title: "Caught in the Web"), filename: filename, parsed: bareEpisode
      ).title, "Caught in the Web")
    XCTAssertEqual(
      MediaMetadata.clean(
        RawMediaMetadata(title: "Dr. No"), filename: filename, parsed: bareEpisode
      ).title, "Dr. No")
    XCTAssertEqual(
      MediaMetadata.clean(
        RawMediaMetadata(title: "S.H.I.E.L.D."), filename: filename, parsed: bareEpisode
      ).title, "S.H.I.E.L.D.")
    XCTAssertEqual(
      MediaMetadata.clean(
        RawMediaMetadata(title: "Brooklyn Nine-Nine - Beach House"), filename: filename,
        parsed: bareEpisode
      ).title, "Beach House")
    XCTAssertEqual(
      MediaMetadata.clean(
        RawMediaMetadata(title: "Brooklyn.Nine.Nine.S02E12.Beach.House.1080p.WEB-DL"),
        filename: filename, parsed: bareEpisode
      ).title, "Beach House")
    XCTAssertEqual(
      MediaMetadata.clean(
        RawMediaMetadata(title: "S02E12 - Beach House"), filename: filename, parsed: bareEpisode
      ).title, "Beach House")

    for junk in [
      filename,
      "Brooklyn.Nine.Nine.S02E12.1080p.WEB-DL",
      "Brooklyn Nine-Nine",
      "Episode 12",
      "12",
      "Серия 12",
      "Title 01",
      "https://example.com",
      "www.tracker.org",
    ] {
      XCTAssertNil(
        MediaMetadata.clean(RawMediaMetadata(title: junk), filename: filename, parsed: bareEpisode)
          .title, "Expected \(junk) to be rejected")
    }
  }

  func testVideoUsesMetadataFallbackAndFilenameWins() {
    var episode = Video(
      id: "1", sourceID: "s", relativePath: "Show/S01E01.mkv", sourcePath: "/Show/S01E01.mkv",
      size: 100, parsed: bareEpisode, metadata: EmbeddedMetadata(title: "Beach House"))
    XCTAssertEqual(episode.displayTitle, "Beach House")
    XCTAssertEqual(episode.playerTitle, "Brooklyn Nine Nine · S02E12 · Beach House")

    episode.parsed.title = "From Filename"
    XCTAssertEqual(episode.displayTitle, "From Filename")

    let promoted = Video(
      id: "2", sourceID: "s", relativePath: "clip.m4v", sourcePath: "/clip.m4v", size: 200,
      parsed: ParsedVideo(kind: .movie(year: nil), title: "clip"),
      metadata: EmbeddedMetadata(
        title: "Pilot", showName: "Night Signal", season: 1, episode: 1))
    XCTAssertEqual(promoted.kind, .episode(show: "Night Signal", season: 1, episode: 1))
    XCTAssertEqual(promoted.displayTitle, "Pilot")

    let movieWithDate = MediaMetadata.clean(
      RawMediaMetadata(date: "2017-10-06"), filename: "Blade Runner 2049.mkv",
      parsed: ParsedVideo(kind: .movie(year: nil), title: "Blade Runner 2049"))
    XCTAssertEqual(movieWithDate.year, 2017)
  }
}

@MainActor
final class ShowCatalogTests: XCTestCase {
  private var cacheURL: URL!

  override func setUp() {
    cacheURL = FileManager.default.temporaryDirectory.appendingPathComponent(
      "catalog-\(UUID().uuidString).json")
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: cacheURL)
  }

  func testQueryParsingExtractsYearAndCountry() {
    XCTAssertEqual(
      ShowCatalog.parseQuery("The Office (2005)"),
      ShowCatalog.ShowQuery(title: "The Office", year: 2005, country: nil))
    XCTAssertEqual(
      ShowCatalog.parseQuery("The Office US"),
      ShowCatalog.ShowQuery(title: "The Office", year: nil, country: "US"))
    XCTAssertEqual(
      ShowCatalog.parseQuery("The Office (UK) (2001)"),
      ShowCatalog.ShowQuery(title: "The Office", year: 2001, country: "GB"))
    XCTAssertEqual(
      ShowCatalog.parseQuery("1883"),
      ShowCatalog.ShowQuery(title: "1883", year: nil, country: nil))
  }

  func testPickMatchDisambiguatesAndRejectsFuzzyNoise() {
    let b99 = ShowCatalog.SearchCandidate(
      score: 1.27,
      show: .init(
        id: 49, name: "Brooklyn Nine-Nine", premiered: "2013-09-17", network: nil, webChannel: nil))
    XCTAssertEqual(
      ShowCatalog.pickMatch(from: [b99], query: ShowCatalog.parseQuery("Brooklyn Nine Nine"))?.id,
      49)

    let officeUS = ShowCatalog.SearchCandidate(
      score: 1.18,
      show: .init(
        id: 526, name: "The Office", premiered: "2005-03-24",
        network: .init(country: .init(code: "US")), webChannel: nil))
    let officeUK = ShowCatalog.SearchCandidate(
      score: 1.17,
      show: .init(
        id: 1292, name: "The Office", premiered: "2001-07-09",
        network: .init(country: .init(code: "GB")), webChannel: nil))
    XCTAssertEqual(
      ShowCatalog.pickMatch(
        from: [officeUS, officeUK], query: ShowCatalog.parseQuery("The Office (2001)")
      )?.id, 1292)
    XCTAssertEqual(
      ShowCatalog.pickMatch(
        from: [officeUS, officeUK], query: ShowCatalog.parseQuery("The Office UK")
      )?.id, 1292)

    let unrelated = ShowCatalog.SearchCandidate(
      score: 0.344,
      show: .init(
        id: 19225, name: "Attack on Titan: Smoke Signal of Fight Back", premiered: "2015-08-15",
        network: nil, webChannel: nil))
    XCTAssertNil(
      ShowCatalog.pickMatch(from: [unrelated], query: ShowCatalog.parseQuery("Night Signal")))
  }

  func testFetchCachesHitsAndMissesAndRetriesErrors() async {
    let lock = NSLock()
    var requests = 0
    var failNext = true
    let transport: ShowCatalog.Transport = { request in
      let (shouldFail, url) = lock.withLock { () -> (Bool, URL) in
        requests += 1
        let fail = failNext
        failNext = false
        return (fail, request.url!)
      }
      if shouldFail {
        return (
          Data(), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!
        )
      }
      let json: String
      if url.path == "/search/shows" {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?
          .value
        if query == "Brooklyn Nine Nine" {
          json = #"[{"score":1.2,"show":{"id":49,"name":"Brooklyn Nine-Nine"}}]"#
        } else {
          json = #"[]"#
        }
      } else {
        json =
          #"[{"season":2,"number":12,"name":"Beach House","image":{"medium":"https://static.tvmaze.com/still.jpg"}}]"#
      }
      return (
        Data(json.utf8),
        HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
      )
    }

    let catalog = ShowCatalog(url: cacheURL, tmdbToken: nil, transport: transport)
    // First call hits HTTP 500 and must not cache a negative result.
    let firstChanged = await catalog.fetchIfNeeded(
      showKey: "brooklyn nine nine", showName: "Brooklyn Nine Nine")
    XCTAssertFalse(firstChanged)
    XCTAssertTrue(catalog.needsFetch(showKey: "brooklyn nine nine"))

    // Retry succeeds and caches to disk.
    let secondChanged = await catalog.fetchIfNeeded(
      showKey: "brooklyn nine nine", showName: "Brooklyn Nine Nine")
    XCTAssertTrue(secondChanged)
    XCTAssertEqual(
      catalog.episode(forShowKey: "brooklyn nine nine", code: "S02E12"),
      CatalogEpisode(title: "Beach House", stillURL: "https://static.tvmaze.com/still.jpg"))
    let afterHit = lock.withLock { requests }

    // Subsequent lookup uses cache without hitting the network.
    _ = await catalog.fetchIfNeeded(showKey: "brooklyn nine nine", showName: "Brooklyn Nine Nine")
    XCTAssertEqual(lock.withLock { requests }, afterHit)

    // Reloading from disk keeps the cached show without network calls.
    let reloaded = ShowCatalog(url: cacheURL, tmdbToken: nil, transport: transport)
    XCTAssertEqual(
      reloaded.episode(forShowKey: "brooklyn nine nine", code: "S02E12")?.title, "Beach House")

    // Unmatched shows are negatively cached.
    _ = await catalog.fetchIfNeeded(showKey: "night signal", showName: "Night Signal")
    let afterMiss = lock.withLock { requests }
    _ = await catalog.fetchIfNeeded(showKey: "night signal", showName: "Night Signal")
    XCTAssertEqual(lock.withLock { requests }, afterMiss)
  }

  func testChineseUsesTheRegionsTMDBKnows() {
    let tags = ["zh-Hant-TW", "zh-Hant-HK", "zh-Hans-CN", "zh-Hant", "ru-RU"]
    XCTAssertEqual(
      tags.map(ShowCatalog.tmdbLanguage), ["zh-TW", "zh-HK", "zh-CN", "zh-TW", "ru-RU"])
  }

  func testOnlyReleaseNamesAreLookedUpAsMovies() {
    func lookup(_ name: String) -> String? {
      var video = Video(
        id: name, sourceID: "s", relativePath: "Folder 2020/" + name, sourcePath: name, size: 1,
        parsed: EpisodeParser.parse([name]))
      // Cameras write a creation date, which says nothing about a release.
      video.metadata = EmbeddedMetadata(year: 2023)
      return video.movieLookup?.title
    }
    XCTAssertNil(lookup("Birthday at home.mov"))
    XCTAssertEqual(lookup("Inception (2010).mkv"), "Inception")
    XCTAssertEqual(lookup("Inception.1080p.mkv"), "Inception")
  }

  func testTMDBMatchingCoversLocalizedNamesMoviesAndRejectsNoise() {
    let b99 = ShowCatalog.TMDBTVShow(
      id: 48891, name: "Бруклин 9-9", originalName: "Brooklyn Nine-Nine",
      firstAirDate: "2013-09-17", originCountry: ["US"], popularity: 78.6)
    XCTAssertEqual(
      ShowCatalog.pickTMDBShow(from: [b99], query: ShowCatalog.parseQuery("Brooklyn Nine Nine"))?
        .id, 48891)

    let officeUS = ShowCatalog.TMDBTVShow(
      id: 2316, name: "Офис", originalName: "The Office",
      firstAirDate: "2005-03-24", originCountry: ["US"], popularity: 165.7)
    let officeUK = ShowCatalog.TMDBTVShow(
      id: 2996, name: "Офис", originalName: "The Office",
      firstAirDate: "2001-07-09", originCountry: ["GB"], popularity: 16.7)
    XCTAssertEqual(
      ShowCatalog.pickTMDBShow(
        from: [officeUS, officeUK], query: ShowCatalog.parseQuery("The Office (2001)"))?.id, 2996)
    XCTAssertEqual(
      ShowCatalog.pickTMDBShow(
        from: [officeUS, officeUK], query: ShowCatalog.parseQuery("The Office UK"))?.id, 2996)

    let noise = ShowCatalog.TMDBTVShow(
      id: 99, name: "Unrelated Signal", originalName: "Unrelated Signal",
      firstAirDate: "2020-01-01", originCountry: ["US"], popularity: 2.0)
    XCTAssertNil(
      ShowCatalog.pickTMDBShow(from: [noise], query: ShowCatalog.parseQuery("Night Signal")))

    let bladeRunner = ShowCatalog.TMDBMovie(
      id: 335984, title: "Бегущий по лезвию 2049", originalTitle: "Blade Runner 2049",
      releaseDate: "2017-10-04", backdropPath: "/br2049.jpg", popularity: 38.1)
    XCTAssertEqual(
      ShowCatalog.pickTMDBMovie(from: [bladeRunner], title: "Blade Runner 2049", year: 2017)?.id,
      335984)
    XCTAssertNil(
      ShowCatalog.pickTMDBMovie(from: [bladeRunner], title: "Blade Runner 2049", year: 1982))
  }

  func testTMDBFetchLocalizesSeasonsCachesIncrementallyAndHandlesMovies() async {
    let paths = OSAllocatedUnfairLock(initialState: [String]())
    let transport: ShowCatalog.Transport = { request in
      let url = request.url!
      XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
      paths.withLock { $0.append(url.path) }
      let lang =
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
        .first(where: { $0.name == "language" })?.value ?? "en-US"
      let json: String
      switch url.path {
      case "/3/search/tv":
        let showName = lang == "ru-RU" ? "Бруклин 9-9" : "Brooklyn Nine-Nine"
        let overview =
          lang == "ru-RU"
          ? "Комедия о детективах нью-йоркского участка."
          : "A comedy about detectives in a Brooklyn precinct."
        json =
          #"{"results":[{"id":48891,"name":"\#(showName)","original_name":"Brooklyn Nine-Nine","first_air_date":"2013-09-17","origin_country":["US"],"overview":"\#(overview)","backdrop_path":"/b99-bg.jpg","poster_path":"/b99-poster.jpg","vote_average":8.2,"popularity":78.6}]}"#
      case "/3/tv/48891/season/2":
        let title = lang == "ru-RU" ? "Дом на пляже" : "Beach House"
        let epOverview = lang == "ru-RU" ? "Детективы едут за город." : "The squad takes a trip."
        json =
          #"{"name":"Season 2","episodes":[{"season_number":2,"episode_number":12,"name":"\#(title)","overview":"\#(epOverview)","runtime":22,"still_path":"/s02e12.jpg"}]}"#
      case "/3/tv/48891/season/3":
        json =
          #"{"name":"The New Captain","episodes":[{"season_number":3,"episode_number":1,"name":"Новый капитан","runtime":21,"still_path":"/s03e01.jpg"}]}"#
      case "/3/search/movie":
        json =
          #"{"results":[{"id":335984,"title":"Бегущий по лезвию 2049","original_title":"Blade Runner 2049","release_date":"2017-10-04","overview":"Офицер К раскрывает тайну.","backdrop_path":"/br.jpg","poster_path":"/br-p.jpg","vote_average":7.6,"popularity":38.1}]}"#
      default:
        json = #"{"results":[]}"#
      }
      return (
        Data(json.utf8),
        HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
      )
    }

    let ruCatalog = ShowCatalog(
      url: cacheURL, tmdbToken: "test-token", language: "ru-RU", transport: transport)
    XCTAssertTrue(ruCatalog.usesTMDB)
    let fetched = await ruCatalog.fetchIfNeeded(
      showKey: "brooklyn nine nine", showName: "Brooklyn Nine Nine", seasons: [2])
    XCTAssertTrue(fetched)
    XCTAssertEqual(
      ruCatalog.cachedShow(forKey: "brooklyn nine nine")?.info,
      CatalogDetails(
        title: "Бруклин 9-9", overview: "Комедия о детективах нью-йоркского участка.",
        year: 2013, rating: 8.2,
        backdropURL: "https://image.tmdb.org/t/p/w780/b99-bg.jpg",
        posterURL: "https://image.tmdb.org/t/p/w342/b99-poster.jpg"))
    XCTAssertTrue((ruCatalog.cachedShow(forKey: "brooklyn nine nine")?.seasonNames ?? [:]).isEmpty)
    XCTAssertEqual(
      ruCatalog.episode(forShowKey: "brooklyn nine nine", code: "S02E12"),
      CatalogEpisode(
        title: "Дом на пляже", stillURL: "https://image.tmdb.org/t/p/w300/s02e12.jpg",
        overview: "Детективы едут за город.", runtime: 22))

    // Adding season 3 fetches only season 3 while preserving season 2 and show info.
    XCTAssertTrue(ruCatalog.needsFetch(showKey: "brooklyn nine nine", seasons: [2, 3]))
    let addedSeason = await ruCatalog.fetchIfNeeded(
      showKey: "brooklyn nine nine", showName: "Brooklyn Nine Nine", seasons: [2, 3])
    XCTAssertTrue(addedSeason)
    XCTAssertEqual(
      ruCatalog.episode(forShowKey: "brooklyn nine nine", code: "S02E12")?.title, "Дом на пляже")
    XCTAssertEqual(
      ruCatalog.episode(forShowKey: "brooklyn nine nine", code: "S03E01")?.title, "Новый капитан")
    XCTAssertEqual(
      ruCatalog.cachedShow(forKey: "brooklyn nine nine")?.seasonNames[3], "The New Captain")
    XCTAssertEqual(
      paths.withLock { $0.filter { $0 == "/3/tv/48891/season/2" }.count }, 1,
      "season 2 should not be re-fetched")
    XCTAssertEqual(
      paths.withLock { $0.filter { $0 == "/3/search/tv" }.count }, 1,
      "cached TMDB show ID should be reused for additional seasons")

    // Changing device language invalidates the cached language and refreshes titles.
    let enCatalog = ShowCatalog(
      url: cacheURL, tmdbToken: "test-token", language: "en-US", transport: transport)
    XCTAssertTrue(enCatalog.needsFetch(showKey: "brooklyn nine nine", seasons: [2]))
    _ = await enCatalog.fetchIfNeeded(
      showKey: "brooklyn nine nine", showName: "Brooklyn Nine Nine", seasons: [2])
    XCTAssertEqual(
      enCatalog.cachedShow(forKey: "brooklyn nine nine")?.info?.title, "Brooklyn Nine-Nine")
    XCTAssertEqual(
      enCatalog.episode(forShowKey: "brooklyn nine nine", code: "S02E12")?.title, "Beach House")

    // Movie lookup supplies localized title, year, overview, rating, and artwork.
    let movieFetched = await ruCatalog.fetchMovieIfNeeded(title: "Blade Runner 2049", year: nil)
    XCTAssertTrue(movieFetched)
    XCTAssertEqual(
      ruCatalog.movie(title: "Blade Runner 2049", year: nil),
      CatalogDetails(
        title: "Бегущий по лезвию 2049", overview: "Офицер К раскрывает тайну.", year: 2017,
        rating: 7.6, backdropURL: "https://image.tmdb.org/t/p/w780/br.jpg",
        posterURL: "https://image.tmdb.org/t/p/w342/br-p.jpg"))

    // HTML summary stripping and generic season filtering across shipped locales.
    XCTAssertEqual(
      ShowCatalog.stripHTML("<p>Jake &amp; Amy <b>investigate</b>.</p>"), "Jake & Amy investigate.")
    XCTAssertNil(ShowCatalog.customSeasonName("Season 2", seasonNumber: 2, language: "en-US"))
    XCTAssertNil(ShowCatalog.customSeasonName("Сезон 2", seasonNumber: 2, language: "ru-RU"))
    XCTAssertNil(ShowCatalog.customSeasonName("Seizoen 2", seasonNumber: 2, language: "nl-NL"))
    XCTAssertNil(ShowCatalog.customSeasonName("第 1 季", seasonNumber: 1, language: "zh-Hans-CN"))
    XCTAssertEqual(
      ShowCatalog.customSeasonName("Book One: Water", seasonNumber: 1, language: "en-US"),
      "Book One: Water")
  }
}

#if targetEnvironment(simulator)
  /// These write the app's own index and previews, so they never run on a person's iPhone.
  @MainActor
  final class LibraryFolderTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private let suite = "LibraryFolderTests"

    override func setUpWithError() throws {
      root = FileManager.default.temporaryDirectory.appendingPathComponent(
        "LibraryFolderTests-\(UUID().uuidString)", isDirectory: true)
      defaults = UserDefaults(suiteName: suite)
      defaults.removePersistentDomain(forName: suite)
    }

    override func tearDownWithError() throws {
      defaults.removePersistentDomain(forName: suite)
      try FileManager.default.removeItem(at: root)
    }

    private func folder(_ name: String, file: String) throws -> URL {
      let url = root.appendingPathComponent(name, isDirectory: true)
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      try Data(name.utf8).write(to: url.appendingPathComponent(file))
      return url
    }

    func testOneFolderShowsOnlyItsVideos() async throws {
      let library = VideoLibrary(defaults: defaults)
      try library.addSources([
        folder("One", file: "First (2001).mkv"), folder("Two", file: "Second (2002).mkv"),
      ])
      await library.refresh()
      XCTAssertEqual(library.movies.map(\.parsed.title), ["First", "Second"])

      let two = try XCTUnwrap(library.folders.first { $0.name == "Two" })
      library.selectedFolderID = two.id
      XCTAssertEqual(library.movies.map(\.parsed.title), ["Second"])
      XCTAssertEqual(VideoLibrary(defaults: defaults).selectedFolder?.name, "Two")

      try library.addSources([folder("Three", file: "Third (2003).mkv")])
      await library.refresh()
      XCTAssertEqual(library.movies.map(\.parsed.title), ["Third"], "a new folder must show")

      let three = try XCTUnwrap(library.selectedFolder)
      try await library.disconnectSource(id: three.id)
      XCTAssertEqual(library.movies.map(\.parsed.title), ["First", "Second"])
    }

    func testDisconnectingAnUnavailableFolderClearsItsStatus() async throws {
      let gone = try folder("Gone", file: "First (2001).mkv")
      let library = VideoLibrary(defaults: defaults)
      try library.addSources([gone])
      try FileManager.default.removeItem(at: gone)
      await library.refresh()
      XCTAssertNotNil(library.status)
      try await library.disconnectSource(id: try XCTUnwrap(library.folders.first).id)
      XCTAssertNil(library.status, "the status outlived its folder")
    }

    func testShowStartsAtItsFirstEpisodeAndEndsWithSpecials() async throws {
      let show = try folder("Orbit", file: "Orbit.S00E01.mkv")
      for (index, code) in ["S01E01", "S02E01"].enumerated() {
        try Data(repeating: 0, count: 100 + index).write(
          to: show.appendingPathComponent("Orbit.\(code).mkv"))
      }
      let library = VideoLibrary(defaults: defaults)
      try library.addSources([show])
      await library.refresh()
      let orbit = try XCTUnwrap(library.shows.first)
      XCTAssertEqual(orbit.episodes.compactMap(\.episodeCode), ["S01E01", "S02E01", "S00E01"])
      let progress = WatchProgress(url: root.appendingPathComponent("progress.json"))
      XCTAssertEqual(progress.nextUp(in: orbit)?.episodeCode, "S01E01")
    }

    func testUnreadableVideoDoesNotBlockOtherPreviews() async throws {
      let url = try folder("Videos", file: "Broken (2001).mkv")
      try await writeVideo(to: url.appendingPathComponent("Good (2002).mp4"))
      let library = VideoLibrary(defaults: defaults)
      try library.addSources([url])
      await library.refresh()
      let thumbnails = Thumbnails(library: library)
      let broken = try XCTUnwrap(library.movies.first)
      let good = try XCTUnwrap(library.movies.last)

      let missing = await thumbnails.image(for: broken)
      XCTAssertNil(missing)
      let image = await thumbnails.image(for: good)
      XCTAssertNotNil(image, "the readable video has no preview")
      let cache = Storage.thumbnail(for: good).path
      XCTAssertTrue(FileManager.default.fileExists(atPath: cache))

      // A renamed file is a new video, and the old one's preview goes with it.
      try FileManager.default.moveItem(
        at: url.appendingPathComponent("Good (2002).mp4"),
        to: url.appendingPathComponent("Better (2003).mp4"))
      await library.refresh()
      XCTAssertFalse(FileManager.default.fileExists(atPath: cache), "an old preview was kept")
      let better = try XCTUnwrap(library.movies.first { $0.parsed.title == "Better" })
      let renamed = await thumbnails.image(for: better)
      XCTAssertNotNil(renamed)
      let newCache = Storage.thumbnail(for: better).path
      XCTAssertTrue(FileManager.default.fileExists(atPath: newCache))

      try await library.disconnectSource(id: better.sourceID)
      XCTAssertFalse(
        FileManager.default.fileExists(atPath: newCache), "the preview outlived its folder")
    }

    func testBlackIntroFrameIsSkippedForPreview() async throws {
      let url = root.appendingPathComponent("Fade", isDirectory: true)
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      // 4 seconds at 30 fps: first 1.2s (including 0.2 = 0.8s) are pure black, rest are patterned.
      try await writeVideo(
        to: url.appendingPathComponent("Fade (2024).mp4"), frameCount: 120, blackPrefixFrames: 36,
        patterned: true)
      let library = VideoLibrary(defaults: defaults)
      try library.addSources([url])
      await library.refresh()
      await library.waitForMetadata()
      let thumbnails = Thumbnails(library: library)
      let video = try XCTUnwrap(library.movies.first)

      let rendered = await thumbnails.image(for: video)
      let image = try XCTUnwrap(rendered)
      let cgImage = try XCTUnwrap(image.cgImage)
      XCTAssertFalse(
        Thumbnails.frameMetrics(of: cgImage).isBlank,
        "preview stayed on the black frame instead of probing a later position")
    }

    func testEmbeddedMetadataFillsMissingEpisodeTitle() async throws {
      let url = root.appendingPathComponent("Shows/Brooklyn Nine Nine/Season 2", isDirectory: true)
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      try await writeVideo(
        to: url.appendingPathComponent("Brooklyn.Nine.Nine.S02E12.1080p.m4v"),
        title: "Beach House")
      let library = VideoLibrary(defaults: defaults)
      // Local tags only: a catalog answer arriving in time would rename the show.
      library.onlineMetadataEnabled = false
      try library.addSources([root.appendingPathComponent("Shows", isDirectory: true)])
      await library.refresh()
      await library.waitForMetadata()

      let episode = try XCTUnwrap(library.shows.first?.episodes.first)
      XCTAssertEqual(episode.displayTitle, "Beach House")
      XCTAssertEqual(episode.playerTitle, "Brooklyn Nine Nine · S02E12 · Beach House")

      // Reloading keeps the cached container metadata without re-reading the file.
      let reloaded = VideoLibrary(defaults: defaults)
      let restored = try XCTUnwrap(reloaded.shows.first?.episodes.first)
      XCTAssertEqual(restored.displayTitle, "Beach House")
    }

    func testCatalogSuppliesEpisodeTitleStillAndRespectsToggle() async throws {
      let showDir = root.appendingPathComponent(
        "CatalogShows/Brooklyn Nine Nine/Season 2", isDirectory: true)
      try FileManager.default.createDirectory(at: showDir, withIntermediateDirectories: true)
      // Unreadable placeholder bytes prove TVmaze titles and stills work without a local video frame.
      try Data("placeholder".utf8).write(
        to: showDir.appendingPathComponent("Brooklyn.Nine.Nine.S02E12.1080p.mkv"))

      let catalogURL = root.appendingPathComponent("catalog.json")
      let stillURL = "https://static.tvmaze.com/s02e12.jpg"
      let catalog = ShowCatalog(
        url: catalogURL, tmdbToken: nil,
        transport: { request in
          let url = request.url!
          let json =
            url.path == "/search/shows"
            ? #"[{"score":1.2,"show":{"id":49,"name":"Brooklyn Nine-Nine"}}]"#
            : #"[{"season":2,"number":12,"name":"Beach House","image":{"medium":"\#(stillURL)"}}]"#
          return (
            Data(json.utf8),
            HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
          )
        })

      let library = VideoLibrary(defaults: defaults, catalog: catalog)
      try library.addSources([root.appendingPathComponent("CatalogShows", isDirectory: true)])
      await library.refresh()
      await library.waitForCatalog()

      let episode = try XCTUnwrap(library.shows.first?.episodes.first)
      XCTAssertEqual(episode.displayTitle, "Beach House")
      XCTAssertEqual(episode.catalogStillURL, stillURL)

      let pngData = try XCTUnwrap(
        UIGraphicsImageRenderer(size: CGSize(width: 32, height: 18)).pngData { ctx in
          UIColor.systemOrange.setFill()
          ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 18))
        })
      let thumbnails = Thumbnails(library: library, download: { _ in pngData })
      let still = await thumbnails.image(for: episode)
      XCTAssertNotNil(still)
      XCTAssertTrue(
        FileManager.default.fileExists(atPath: Storage.stillThumbnail(for: stillURL).path))

      // A lost connection is retried the next time the image is shown; a refusal is not.
      for (code, retried) in [(URLError.notConnectedToInternet, true), (.badServerResponse, false)]
      {
        let url = "https://static.tvmaze.com/\(code.rawValue).jpg"
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let flaky = Thumbnails(
          library: library,
          download: { _ in
            let first = calls.withLock { count in
              count += 1
              return count == 1
            }
            if first { throw URLError(code) }
            return pngData
          })
        defer { try? FileManager.default.removeItem(at: Storage.stillThumbnail(for: url)) }
        let failed = await flaky.image(forURL: url)
        XCTAssertNil(failed)
        let second = await flaky.image(forURL: url)
        XCTAssertEqual(second != nil, retried)
      }

      // Turning off online metadata immediately falls back to the local title and hides the still.
      library.onlineMetadataEnabled = false
      let offline = try XCTUnwrap(library.shows.first?.episodes.first)
      XCTAssertEqual(offline.displayTitle, "Episode 12")
      XCTAssertNil(offline.catalogStillURL)

      // Turning it back on restores the cached title immediately.
      library.onlineMetadataEnabled = true
      let restored = try XCTUnwrap(library.shows.first?.episodes.first)
      XCTAssertEqual(restored.displayTitle, "Beach House")
    }

    func testTMDBLibrarySuppliesLocalizedEpisodeAndMovieBackdrop() async throws {
      let mediaRoot = root.appendingPathComponent("TMDBLibrary", isDirectory: true)
      let showDir = mediaRoot.appendingPathComponent(
        "Brooklyn Nine Nine/Season 2", isDirectory: true)
      try FileManager.default.createDirectory(at: showDir, withIntermediateDirectories: true)
      try Data("placeholder".utf8).write(
        to: showDir.appendingPathComponent("Brooklyn.Nine.Nine.S02E12.mkv"))
      try Data("placeholder".utf8).write(
        to: mediaRoot.appendingPathComponent("Inception (2010).mkv"))

      let catalog = ShowCatalog(
        url: root.appendingPathComponent("tmdb-catalog.json"),
        tmdbToken: "test-token",
        language: "ru-RU",
        transport: { request in
          let url = request.url!
          let json: String
          switch url.path {
          case "/3/search/tv":
            json =
              #"{"results":[{"id":48891,"name":"Бруклин 9-9","original_name":"Brooklyn Nine-Nine","first_air_date":"2013-09-17","origin_country":["US"],"overview":"Комедия о детективах.","backdrop_path":"/b99.jpg","vote_average":8.2,"popularity":78.6}]}"#
          case "/3/tv/48891/season/2":
            json =
              #"{"episodes":[{"season_number":2,"episode_number":12,"name":"Дом на пляже","overview":"Поездка на выходные.","runtime":22,"still_path":"/s02e12.jpg"}]}"#
          case "/3/search/movie":
            json =
              #"{"results":[{"id":27205,"title":"Начало","original_title":"Inception","release_date":"2010-07-16","overview":"Вор проникает в сны.","backdrop_path":"/inception.jpg","vote_average":8.4,"popularity":84.2}]}"#
          default:
            json = #"{"results":[]}"#
          }
          return (
            Data(json.utf8),
            HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
          )
        })

      let library = VideoLibrary(defaults: defaults, catalog: catalog)
      XCTAssertTrue(library.usesTMDB)
      try library.addSources([mediaRoot])
      await library.refresh()
      await library.waitForCatalog()

      let show = try XCTUnwrap(library.shows.first)
      XCTAssertEqual(show.displayName, "Бруклин 9-9")
      XCTAssertEqual(show.artworkURL, "https://image.tmdb.org/t/p/w780/b99.jpg")
      XCTAssertEqual(show.catalog?.year, 2013)
      XCTAssertEqual(show.catalog?.overview, "Комедия о детективах.")

      let episode = try XCTUnwrap(show.episodes.first)
      XCTAssertEqual(episode.displayTitle, "Дом на пляже")
      XCTAssertEqual(episode.displayShow, "Бруклин 9-9")
      XCTAssertEqual(episode.catalogEpisode?.runtime, 22)
      XCTAssertEqual(episode.catalogOverview, "Поездка на выходные.")
      XCTAssertEqual(episode.catalogStillURL, "https://image.tmdb.org/t/p/w300/s02e12.jpg")

      let movie = try XCTUnwrap(library.movies.first)
      XCTAssertEqual(movie.displayTitle, "Начало")
      XCTAssertEqual(movie.year, 2010)
      XCTAssertEqual(movie.catalogOverview, "Вор проникает в сны.")
      XCTAssertEqual(movie.catalogStillURL, "https://image.tmdb.org/t/p/w780/inception.jpg")

      // Turning off online metadata restores folder/file names and hides online artwork.
      library.onlineMetadataEnabled = false
      let offlineShow = try XCTUnwrap(library.shows.first)
      XCTAssertEqual(offlineShow.displayName, "Brooklyn Nine Nine")
      XCTAssertNil(offlineShow.artworkURL)
      let offlineMovie = try XCTUnwrap(library.movies.first)
      XCTAssertEqual(offlineMovie.displayTitle, "Inception")
      XCTAssertNil(offlineMovie.catalogOverview)
    }

    /// Writes an H.264 MP4/M4V with optional black intro frames and container title metadata.
    private func writeVideo(
      to url: URL, frameCount: Int = 60, blackPrefixFrames: Int = 0, patterned: Bool = false,
      title: String? = nil
    ) async throws {
      let fileType: AVFileType = url.pathExtension.lowercased() == "m4v" ? .m4v : .mp4
      let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
      if let title {
        let item = AVMutableMetadataItem()
        item.keySpace = .iTunes
        item.key = AVMetadataKey.iTunesMetadataKeySongName as NSString
        item.value = title as NSString
        writer.metadata = [item]
      }
      let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
          AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
          AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 15],
        ])
      let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input, sourcePixelBufferAttributes: nil)
      writer.add(input)
      XCTAssertTrue(writer.startWriting())
      writer.startSession(atSourceTime: .zero)

      let blackBuffer = try makePixelBuffer(patterned: false, fill: 0)
      let visibleBuffer = try makePixelBuffer(patterned: patterned, fill: 128)
      for frame in 0..<frameCount {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        let buffer = frame < blackPrefixFrames ? blackBuffer : visibleBuffer
        XCTAssertTrue(
          adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
      }
      input.markAsFinished()
      await writer.finishWriting()
      XCTAssertEqual(writer.status, .completed)
    }

    private func makePixelBuffer(patterned: Bool, fill: UInt8) throws -> CVPixelBuffer {
      var created: CVPixelBuffer?
      CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &created)
      let buffer = try XCTUnwrap(created)
      CVPixelBufferLockBaseAddress(buffer, [])
      defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
      let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
      let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
      let height = CVPixelBufferGetHeight(buffer)
      let bytes = base.assumingMemoryBound(to: UInt8.self)
      for y in 0..<height {
        for x in 0..<320 {
          let value: UInt8 =
            patterned ? ((x / 32 + y / 30).isMultiple(of: 2) ? 40 : 210) : fill
          let offset = y * rowBytes + x * 4
          bytes[offset] = value
          bytes[offset + 1] = value
          bytes[offset + 2] = value
          bytes[offset + 3] = 255
        }
      }
      return buffer
    }
  }
#endif
