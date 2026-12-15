import AVFoundation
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

    /// Two seconds of gray frames.
    private func writeVideo(to url: URL) async throws {
      let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
      let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
          AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
        ])
      let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input, sourcePixelBufferAttributes: nil)
      writer.add(input)
      XCTAssertTrue(writer.startWriting())
      writer.startSession(atSourceTime: .zero)
      var created: CVPixelBuffer?
      CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &created)
      let buffer = try XCTUnwrap(created)
      CVPixelBufferLockBaseAddress(buffer, [])
      memset(
        CVPixelBufferGetBaseAddress(buffer), 128,
        CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
      CVPixelBufferUnlockBaseAddress(buffer, [])
      for frame in 0..<60 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(
          adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
      }
      input.markAsFinished()
      await writer.finishWriting()
      XCTAssertEqual(writer.status, .completed)
    }
  }
#endif
