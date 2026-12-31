import CryptoKit
import Foundation
import OSLog
import Observation

struct Video: Identifiable, Codable, Equatable, Sendable {
  let id: String
  let sourceID: String
  /// Path below the connected folder, "/"-separated; the filename alone for a file source.
  let relativePath: String
  /// The resolved original location, used to merge overlapping sources.
  let sourcePath: String
  let size: Int64
  var parsed: ParsedVideo
  /// Subtitle files next to the video, relative to the same connected folder.
  var subtitles: [String] = []
  /// Not on the device at the last scan. A finished download changes it, so the row asks for
  /// its preview again. Indexes saved before previews lack it.
  var inCloud: Bool?
  /// Tags read locally from the video container; nil until the file has been inspected.
  var metadata: EmbeddedMetadata?
  /// Online show title, episode, and movie details attached during publish; never serialized.
  var catalogShowTitle: String?
  var catalogEpisode: CatalogEpisode?
  var catalogMovie: CatalogDetails?

  private enum CodingKeys: String, CodingKey {
    case id, sourceID, relativePath, sourcePath, size, parsed, subtitles, inCloud, metadata
  }

  /// Watch progress follows the file's exact byte size, so renaming, moving or reconnecting the
  /// same file keeps its position. Two different video files of identical size are unlikely.
  var progressKey: String { "\(size)" }

  /// Filename parsing wins; container tags can promote a bare filename into an episode or supply
  /// a missing movie year.
  var kind: ParsedVideo.Kind {
    switch parsed.kind {
    case .episode:
      return parsed.kind
    case .movie(let year):
      if let show = metadata?.showName, let episode = metadata?.episode {
        return .episode(show: show, season: metadata?.season ?? 1, episode: episode)
      }
      return .movie(year: year ?? metadata?.year)
    }
  }

  /// Local movie identity for TMDB lookup, or nil for episodes and for videos whose file name has
  /// neither a release year nor a release tag: a home video's name never leaves the device.
  var movieLookup: (title: String, year: Int?)? {
    guard case .movie(let year) = kind, case .movie(let fileYear) = parsed.kind else { return nil }
    let filename = (relativePath as NSString).lastPathComponent
    guard fileYear != nil || EpisodeParser.containsReleaseTag(filename) else { return nil }
    return (parsed.title, year)
  }

  /// The filename title, falling back to a local container tag, then online episode title.
  /// For movies matched on TMDB, prefers the localized catalog title.
  var effectiveTitle: String {
    if case .movie = kind, let catalogTitle = catalogMovie?.title { return catalogTitle }
    let fallback = metadata?.title ?? catalogEpisode?.title ?? ""
    if case .movie = parsed.kind, case .episode = kind { return fallback }
    return parsed.title.isEmpty ? fallback : parsed.title
  }

  /// Optional 16:9 episode still or movie artwork URL from TMDB / TVmaze.
  var catalogStillURL: String? { catalogEpisode?.stillURL ?? catalogMovie?.artworkURL }

  /// Optional localized synopsis from TMDB / TVmaze for this episode or movie.
  var catalogOverview: String? { catalogEpisode?.overview ?? catalogMovie?.overview }

  /// Show name shown in Continue Watching and Now Playing (localized when matched online).
  var displayShow: String? { catalogShowTitle ?? show }

  /// True when local container tags could still supply a missing episode title, year, or show.
  var needsMetadata: Bool {
    if metadata != nil || inCloud == true { return false }
    if case .movie = parsed.kind { return true }
    return parsed.title.isEmpty
  }

  var show: String? {
    if case .episode(let show, _, _) = kind { return show }
    return nil
  }
  var season: Int? {
    if case .episode(_, let season, _) = kind { return season }
    return nil
  }
  var episode: Int? {
    if case .episode(_, _, let episode) = kind { return episode }
    return nil
  }
  var year: Int? {
    if case .movie(let year) = kind { return year ?? catalogMovie?.year }
    return nil
  }

  /// "S01E02", or nil for a movie.
  var episodeCode: String? {
    guard let season, let episode else { return nil }
    return EpisodeParser.episodeCode(season: season, episode: episode)
  }

  /// The row title: the episode name, or its number when the file has none.
  var displayTitle: String {
    if let episode, effectiveTitle.isEmpty { return String(localized: "Episode \(episode)") }
    return effectiveTitle
  }
  /// The title shown in the player and on the Lock Screen.
  var playerTitle: String {
    guard let show = displayShow, let code = episodeCode else { return displayTitle }
    return effectiveTitle.isEmpty
      ? "\(show) · \(code)" : "\(show) · \(code) · \(effectiveTitle)"
  }
}

struct LibraryIndex: Codable, Equatable, Sendable {
  /// The last complete scan of each source.
  var snapshots: [String: [Video]] = [:]

  static func load() throws -> LibraryIndex {
    guard FileManager.default.fileExists(atPath: Storage.index.path) else { return LibraryIndex() }
    return try JSONDecoder().decode(LibraryIndex.self, from: Data(contentsOf: Storage.index))
  }
}

struct Season: Identifiable, Equatable {
  let number: Int
  let episodes: [Video]
  var id: Int { number }
  /// Specials (season 0) follow the numbered seasons, so a show starts at its first episode.
  var order: Int { number == 0 ? .max : number }
}

struct Show: Identifiable, Equatable {
  let id: String
  let name: String
  let seasons: [Season]
  var catalog: CatalogDetails?
  var seasonNames: [Int: String] = [:]
  var episodes: [Video] { seasons.flatMap(\.episodes) }

  /// Localized show name from TMDB / TVmaze when available, otherwise the folder name.
  var displayName: String { catalog?.title ?? name }

  /// Show-level 16:9 backdrop (or poster fallback) when available.
  var artworkURL: String? { catalog?.artworkURL }
}

struct VideoSource: Identifiable, Hashable {
  let id: String
  let name: String
  let isFolder: Bool
}

enum VideoFormats {
  static let video: Set<String> = [
    "mkv", "mp4", "m4v", "mov", "avi", "wmv", "flv", "webm", "ts", "m2ts", "mts", "mpg", "mpeg",
    "vob", "ogv", "3gp", "divx", "rmvb", "asf",
  ]
  static let subtitles: Set<String> = ["srt", "ass", "ssa", "vtt", "sub"]
}

struct ScanResult: Sendable {
  var videos: [Video]
  var pending: Int
}

/// Lists a connected folder without copying anything: videos are large and play in place.
/// A scan is an authoritative snapshot of the source, never an append-only import.
actor VideoScanner {
  private let log = Logger(subsystem: Logger.subsystem, category: "Scan")

  func scan(_ root: URL, sourceID: String) throws -> ScanResult {
    let scoped = root.startAccessingSecurityScopedResource()
    defer { if scoped { root.stopAccessingSecurityScopedResource() } }
    let keys: Set<URLResourceKey> = [
      .isRegularFileKey, .fileSizeKey, .totalFileSizeKey,
      .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
    ]
    guard let isFolder = try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory else {
      throw CocoaError(.fileReadUnknown)
    }
    var urls: [URL] = []
    if isFolder {
      var enumerationError: Error?
      guard
        let enumerator = FileManager.default.enumerator(
          at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles],
          errorHandler: { _, error in
            enumerationError = error
            return false
          })
      else { throw CocoaError(.fileReadNoPermission) }
      while let url = enumerator.nextObject() as? URL { urls.append(url) }
      // An incomplete listing is not evidence that the missing videos were deleted.
      if let enumerationError { throw enumerationError }
    } else {
      urls = [root]
    }

    let rootComponents = root.standardizedFileURL.pathComponents
    func relative(_ url: URL) -> [String] {
      isFolder
        ? Array(url.standardizedFileURL.pathComponents.dropFirst(rootComponents.count))
        : [url.lastPathComponent]
    }
    let subtitleFiles = urls.filter {
      VideoFormats.subtitles.contains($0.pathExtension.lowercased())
    }
    .map(relative)
    var result = ScanResult(videos: [], pending: 0)
    for url in urls where VideoFormats.video.contains(url.pathExtension.lowercased()) {
      do {
        let values = try url.resourceValues(forKeys: keys)
        guard values.isRegularFile == true else { continue }
        if values.isCloudPlaceholder { result.pending += 1 }
        let components = relative(url)
        // The connected folder's name helps when it is a single show's folder.
        let context = isFolder ? [root.lastPathComponent] + components : components
        let relativePath = components.joined(separator: "/")
        result.videos.append(
          Video(
            id: Self.digest(sourceID + "/" + relativePath), sourceID: sourceID,
            relativePath: relativePath, sourcePath: Storage.path(url),
            size: Int64(values.totalFileSize ?? values.fileSize ?? 0),
            parsed: EpisodeParser.parse(context),
            subtitles: Self.subtitles(for: components, among: subtitleFiles),
            inCloud: values.isCloudPlaceholder))
      } catch {
        log.error("Reading \(url.path, privacy: .public) failed: \(error, privacy: .public)")
        throw error
      }
    }
    result.videos.sort {
      $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
    }
    return result
  }

  /// Subtitles named after the video, beside it or in a Subs folder beside it, such as
  /// `Episode.en.srt` or `Subs/Episode/2_English.srt`.
  static func subtitles(for video: [String], among files: [[String]]) -> [String] {
    let folder = video.dropLast()
    let stem = ((video.last ?? "") as NSString).deletingPathExtension.lowercased()
    return files.filter { file in
      guard let name = file.last?.lowercased() else { return false }
      let directory = file.dropLast()
      if Array(directory) == Array(folder) { return isSubtitle(name, of: stem) }
      guard directory.count > folder.count, Array(directory.prefix(folder.count)) == Array(folder)
      else { return false }
      let extra = directory.dropFirst(folder.count).map { $0.lowercased() }
      guard let first = extra.first, ["subs", "subtitles", "sub"].contains(first) else {
        return false
      }
      return extra.count == 2 ? extra[1] == stem : extra.count == 1 && isSubtitle(name, of: stem)
    }.map { $0.joined(separator: "/") }.sorted()
  }

  /// True for the video's own name, alone or followed by a language, a subtitle label or a release
  /// tag. `Lesson 10.srt` and `Dune Part Two.en.srt` belong to other videos than `Lesson 1` and
  /// `Dune`. Both names are lowercased.
  private static func isSubtitle(_ name: String, of stem: String) -> Bool {
    guard name.hasPrefix(stem) else { return false }
    let rest = (name as NSString).deletingPathExtension.dropFirst(stem.count)
    guard let separator = rest.first else { return true }
    guard !separator.isLetter, !separator.isNumber,
      let word = rest.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first
    else { return false }
    return subtitleWords.contains(String(word)) || EpisodeParser.containsReleaseTag(String(word))
  }

  /// Two- and three-letter language codes, language names in English and in the language itself,
  /// and the labels subtitle files carry.
  private static let subtitleWords: Set<String> = {
    var words: Set<String> = [
      "forced", "sdh", "cc", "hi", "full", "sub", "subs", "subtitle", "subtitles", "default",
      "commentary", "signs", "songs", "web", "brazilian", "latin", "simplified", "traditional",
      "chs", "cht",
      // Bibliographic ISO 639-2 codes, which Locale does not list.
      "alb", "arm", "baq", "bur", "chi", "cze", "dut", "fre", "geo", "ger", "gre", "ice", "mac",
      "may", "per", "rum", "slo", "wel",
    ]
    let english = Locale(identifier: "en")
    // Only languages with a two-letter code: the rest include codes that read as words.
    for language in Locale.LanguageCode.isoLanguageCodes {
      guard let short = language.identifier(.alpha2) else { continue }
      words.insert(short)
      if let long = language.identifier(.alpha3) { words.insert(long) }
      for locale in [english, Locale(identifier: short)] {
        let name = locale.localizedString(forLanguageCode: short)?.lowercased()
        if let word = name?.split(whereSeparator: { !$0.isLetter }).first {
          words.insert(String(word))
        }
      }
    }
    return words
  }()

  static func digest(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
  }
}

@MainActor @Observable
final class VideoLibrary {
  private struct SavedSource: Codable, Equatable {
    let id: String
    var bookmark: Data
    var name: String?
    var isFolder: Bool?
  }
  private struct Source {
    var saved: SavedSource
    var url: URL?
  }

  private(set) var videos: [Video] = []
  private(set) var shows: [Show] = []
  private(set) var movies: [Video] = []
  private(set) var isRefreshing = false
  private(set) var status: String?
  var errorMessage: String?
  private var sources: [Source] = []
  private var index = LibraryIndex()
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let scanner = VideoScanner()
  @ObservationIgnored private let log = Logger(subsystem: Logger.subsystem, category: "Library")
  @ObservationIgnored private var refreshRequested = false
  @ObservationIgnored private var observing = false
  @ObservationIgnored private var observers: [String: SourceObserver] = [:]
  @ObservationIgnored private var changeTask: Task<Void, Never>?
  @ObservationIgnored private var metadataTask: Task<Void, Never>?
  @ObservationIgnored private var catalogTask: Task<Void, Never>?
  @ObservationIgnored private let catalog: ShowCatalog
  private static let sourcesKey = "videoSources"
  private static let selectedFolderKey = "selectedFolder"
  private static let onlineMetadataKey = "onlineMetadataEnabled"

  /// True when the app was built with a TMDB read token; otherwise TVmaze is used.
  var usesTMDB: Bool { catalog.usesTMDB }

  /// When true, recognized show and movie names are looked up online for titles and stills.
  var onlineMetadataEnabled: Bool {
    didSet {
      guard onlineMetadataEnabled != oldValue else { return }
      defaults.set(onlineMetadataEnabled, forKey: Self.onlineMetadataKey)
      if onlineMetadataEnabled {
        publish()
        startCatalogFetch()
      } else {
        catalogTask?.cancel()
        catalogTask = nil
        publish()
      }
    }
  }

  /// The connected folder the library shows on its own, as a Foldertone playlist does; nil, or
  /// a folder no longer connected, shows every video.
  var selectedFolderID: String? {
    didSet {
      guard selectedFolderID != oldValue else { return }
      defaults.set(selectedFolderID, forKey: Self.selectedFolderKey)
      publish()
    }
  }
  /// Folders can be shown on their own; a single connected file appears only among all videos.
  var folders: [VideoSource] { connections.filter(\.isFolder) }
  var selectedFolder: VideoSource? { folders.first { $0.id == selectedFolderID } }

  var connections: [VideoSource] {
    sources.map {
      VideoSource(
        id: $0.saved.id, name: $0.saved.name ?? String(localized: "Video folder"),
        isFolder: $0.saved.isFolder == true)
    }
  }
  var isEmpty: Bool { sources.isEmpty && videos.isEmpty }

  init(defaults: UserDefaults = .standard, catalog: ShowCatalog? = nil) {
    self.defaults = defaults
    self.catalog = catalog ?? ShowCatalog()
    selectedFolderID = defaults.string(forKey: Self.selectedFolderKey)
    onlineMetadataEnabled = defaults.object(forKey: Self.onlineMetadataKey) as? Bool ?? true
    do { index = try LibraryIndex.load() } catch {
      log.error("Loading the library index failed: \(error, privacy: .public)")
      errorMessage = String(
        localized: "The saved library could not be read. It will rebuild from your folders.")
    }
    if let data = defaults.data(forKey: Self.sourcesKey) {
      do {
        sources = try JSONDecoder().decode([SavedSource].self, from: data).map {
          Source(saved: $0, url: nil)
        }
      } catch {
        log.error("Loading saved sources failed: \(error, privacy: .public)")
        errorMessage = String(localized: "Saved folders could not be read. Add them again.")
      }
    }
    resolveSources()
    publish()
  }

  // MARK: - Locating originals

  /// The connected folder holding a video, whose security scope must stay open while it plays.
  func access(for video: Video) -> (root: URL, file: URL)? {
    guard let source = sources.first(where: { $0.saved.id == video.sourceID }),
      let root = source.url
    else { return nil }
    return (root, source.saved.isFolder == true ? root.appending(path: video.relativePath) : root)
  }

  func subtitleURLs(for video: Video) -> [URL] {
    guard let root = access(for: video)?.root else { return [] }
    return video.subtitles.map { root.appending(path: $0) }
  }

  /// The episode after this one in its show, crossing into the next season.
  func nextEpisode(after video: Video) -> Video? {
    guard let show = video.show,
      let episodes = shows.first(where: { $0.id == EpisodeParser.showKey(show) })?.episodes,
      let position = episodes.firstIndex(where: { $0.id == video.id }),
      episodes.indices.contains(position + 1)
    else { return nil }
    return episodes[position + 1]
  }

  // MARK: - Publishing

  private func publish() {
    var seen = Set<String>()
    var merged: [Video] = []
    let selected = selectedFolder?.id
    var grouped: [String: [Video]] = [:]
    var films: [Video] = []
    for source in sources where selected == nil || source.saved.id == selected {
      for var video in index.snapshots[source.saved.id] ?? []
      where seen.insert(video.sourcePath).inserted {
        video.catalogShowTitle = nil
        video.catalogEpisode = nil
        video.catalogMovie = nil
        if let show = video.show {
          let key = EpisodeParser.showKey(show)
          if onlineMetadataEnabled, let cached = catalog.cachedShow(forKey: key) {
            video.catalogShowTitle = cached.info?.title
            if let code = video.episodeCode {
              video.catalogEpisode = cached.episodes[code]
            }
          }
          grouped[key, default: []].append(video)
        } else {
          if onlineMetadataEnabled, let lookup = video.movieLookup {
            video.catalogMovie = catalog.movie(title: lookup.title, year: lookup.year)
          }
          films.append(video)
        }
        merged.append(video)
      }
    }
    videos = merged
    shows = grouped.map { key, episodes in
      // The most common spelling names the show.
      let names = Dictionary(grouping: episodes.compactMap(\.show), by: { $0 })
      let name =
        names.max {
          $0.value.count == $1.value.count ? $0.key > $1.key : $0.value.count < $1.value.count
        }?.key
        ?? key
      let seasons = Dictionary(grouping: episodes, by: { $0.season ?? 0 }).map { number, items in
        Season(
          number: number,
          episodes: items.sorted {
            ($0.episode ?? 0, $0.relativePath) < ($1.episode ?? 0, $1.relativePath)
          })
      }.sorted { $0.order < $1.order }
      let cached = onlineMetadataEnabled ? catalog.cachedShow(forKey: key) : nil
      return Show(
        id: key, name: name, seasons: seasons, catalog: cached?.info,
        seasonNames: cached?.seasonNames ?? [:])
    }.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    movies = films.sorted {
      $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending
    }
  }

  // MARK: - Sources

  func addSources(_ urls: [URL]) throws {
    var updated = sources
    var addedFolder: String?
    for url in urls {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      let bookmark = try Self.bookmark(url)
      let existing = updated.first { $0.url.map(Storage.path) == Storage.path(url) }
      let isFolder = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
      let saved = SavedSource(
        id: existing?.saved.id ?? UUID().uuidString, bookmark: bookmark,
        name: Self.sourceName(url), isFolder: isFolder)
      updated.removeAll { $0.saved.id == saved.id }
      updated.append(Source(saved: saved, url: url))
      if existing == nil, isFolder { addedFolder = saved.id }
    }
    try persist(updated)
    sources = updated
    // What was just added must be visible: with one folder on screen, show the new one, or
    // everything when only files were added.
    if selectedFolder != nil { selectedFolderID = addedFolder }
    errorMessage = nil
    if observing { rebuildObservers() }
  }

  func disconnectSource(id: String) async throws {
    let updated = sources.filter { $0.saved.id != id }
    try persist(updated)
    sources = updated
    index.snapshots[id] = nil
    pruneThumbnails()
    try saveIndex()
    publish()
    if observing { rebuildObservers() }
    // Its "unavailable" or iCloud status goes with it.
    if status != nil || isRefreshing { await refresh() }
  }

  private static func sourceName(_ url: URL) -> String {
    let name =
      (try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName) ?? url.lastPathComponent
    return name == "File Provider Storage"
      ? String(localized: "Files", comment: "The name of the iOS Files app") : name
  }

  private static func bookmark(_ url: URL) throws -> Data {
    try url.bookmarkData(
      options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
  }

  private func persist(_ sources: [Source]) throws {
    defaults.set(try JSONEncoder().encode(sources.map(\.saved)), forKey: Self.sourcesKey)
  }

  private func saveIndex() throws {
    try Storage.writeIndex(JSONEncoder().encode(index))
  }

  /// Removes previews and catalog entries for videos and shows that left the library.
  private func pruneThumbnails() {
    let allVideos = Array(index.snapshots.values.joined())
    var showKeys = Set<String>()
    var movieKeys = Set<String>()
    var wanted = Set<String>()
    func keepStill(_ url: String?) {
      if let url { wanted.insert(Storage.stillThumbnail(for: url).lastPathComponent) }
    }
    for video in allVideos {
      wanted.insert(Storage.thumbnail(for: video).lastPathComponent)
      if let show = video.show {
        let key = EpisodeParser.showKey(show)
        let cached = catalog.cachedShow(forKey: key)
        if showKeys.insert(key).inserted, let info = cached?.info {
          for art in info.artworkURLs { keepStill(art) }
        }
        if let code = video.episodeCode {
          keepStill(cached?.episodes[code]?.stillURL)
        }
      } else if let lookup = video.movieLookup {
        let key = ShowCatalog.movieKey(title: lookup.title, year: lookup.year)
        movieKeys.insert(key)
        if let movie = catalog.movie(forKey: key) {
          for art in movie.artworkURLs { keepStill(art) }
        }
      }
    }
    catalog.prune(keepingShows: showKeys, keepingMovies: movieKeys)
    let saved = try? FileManager.default.contentsOfDirectory(
      at: Storage.thumbnails, includingPropertiesForKeys: nil)
    for url in saved ?? [] where !wanted.contains(url.lastPathComponent) {
      try? FileManager.default.removeItem(at: url)
    }
  }

  private func resolveSources() {
    let saved = sources.map(\.saved)
    for i in sources.indices {
      do {
        var stale = false
        let url = try URL(
          resolvingBookmarkData: sources[i].saved.bookmark, options: [], bookmarkDataIsStale: &stale
        )
        sources[i].url = url
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        sources[i].saved.name = Self.sourceName(url)
        if stale { sources[i].saved.bookmark = try Self.bookmark(url) }
      } catch {
        log.error("Restoring a source failed: \(error, privacy: .public)")
      }
    }
    guard sources.map(\.saved) != saved else { return }
    do { try persist(sources) } catch {
      log.error("Saving source bookmarks failed: \(error, privacy: .public)")
    }
  }

  // MARK: - Synchronization

  func refresh() async {
    if isRefreshing {
      refreshRequested = true
      return
    }
    guard !sources.isEmpty else {
      status = nil
      return
    }
    isRefreshing = true
    defer { isRefreshing = false }
    repeat {
      refreshRequested = false
      resolveSources()
      let previous = index
      var failures = 0
      var pending = 0
      for source in sources {
        guard let url = source.url else {
          failures += 1
          continue
        }
        do {
          let result = try await scanner.scan(url, sourceID: source.saved.id)
          let prior = Dictionary(
            (previous.snapshots[source.saved.id] ?? []).compactMap { video in
              video.metadata.map { ("\(video.id)-\(video.size)", $0) }
            },
            uniquingKeysWith: { _, last in last })
          var scanned = result.videos
          for i in scanned.indices where scanned[i].inCloud != true {
            scanned[i].metadata = prior["\(scanned[i].id)-\(scanned[i].size)"]
          }
          index.snapshots[source.saved.id] = scanned
          pending += result.pending
        } catch {
          // The last complete snapshot stays until the folder can be read again.
          failures += 1
          log.error("Scanning \(url.path, privacy: .public) failed: \(error, privacy: .public)")
        }
      }
      index.snapshots = index.snapshots.filter { id, _ in sources.contains { $0.saved.id == id } }
      // An unchanged folder costs no index write and no regrouping.
      if index != previous {
        do { try saveIndex() } catch {
          log.error("Saving the library index failed: \(error, privacy: .public)")
        }
        publish()
      }
      if failures == 0 { pruneThumbnails() }
      status =
        failures > 0
        ? String(localized: "Some folders are unavailable. Pull to retry.")
        : pending > 0
          ? String(localized: "\(pending) videos are in iCloud and download when played.") : nil
    } while refreshRequested && !Task.isCancelled
    startMetadataEnrichment()
    startCatalogFetch()
  }

  func waitForMetadata() async {
    await metadataTask?.value
  }

  func waitForCatalog() async {
    await catalogTask?.value
  }

  private func startCatalogFetch() {
    catalogTask?.cancel()
    guard onlineMetadataEnabled else { return }
    catalogTask = Task { [weak self] in
      await self?.fetchCatalog()
    }
  }

  /// Fetches TMDB or TVmaze metadata once per show (and per movie when TMDB is active),
  /// prioritizing the active folder.
  private func fetchCatalog() async {
    defer { catalog.flush() }

    let trackSeasons = catalog.usesTMDB
    var seasonsByShow: [String: Set<Int>] = [:]
    var orderedShows: [(key: String, name: String)] = []
    var seenShows = Set<String>()
    for show in shows where seenShows.insert(show.id).inserted {
      orderedShows.append((show.id, show.name))
      if trackSeasons {
        seasonsByShow[show.id] = Set(show.seasons.map(\.number))
      }
    }

    var orderedMovies: [(title: String, year: Int?)] = []
    var seenMovies = Set<String>()
    func enqueueMovie(_ video: Video) {
      guard let lookup = video.movieLookup else { return }
      let key = ShowCatalog.movieKey(title: lookup.title, year: lookup.year)
      if seenMovies.insert(key).inserted {
        orderedMovies.append(lookup)
      }
    }
    if catalog.usesTMDB {
      for video in movies { enqueueMovie(video) }
    }

    if let selected = selectedFolder?.id {
      for (sourceID, snapshot) in index.snapshots where sourceID != selected {
        for video in snapshot {
          if let show = video.show {
            let key = EpisodeParser.showKey(show)
            if trackSeasons, let season = video.season {
              seasonsByShow[key, default: []].insert(season)
            }
            if seenShows.insert(key).inserted {
              orderedShows.append((key, show))
            }
          } else if catalog.usesTMDB {
            enqueueMovie(video)
          }
        }
      }
    }

    let pendingShows = orderedShows.compactMap {
      item -> (key: String, name: String, seasons: Set<Int>)? in
      let seasons = seasonsByShow[item.key] ?? []
      return catalog.needsFetch(showKey: item.key, seasons: seasons)
        ? (item.key, item.name, seasons) : nil
    }
    await fetchCatalogBatch(pendingShows, pauseMilliseconds: 250) { item in
      await catalog.fetchIfNeeded(
        showKey: item.key, showName: item.name, seasons: item.seasons, persist: false)
    }

    guard catalog.usesTMDB else { return }
    let pendingMovies = orderedMovies.filter {
      catalog.needsMovieFetch(title: $0.title, year: $0.year)
    }
    await fetchCatalogBatch(pendingMovies, pauseMilliseconds: 150) { item in
      await catalog.fetchMovieIfNeeded(title: item.title, year: item.year, persist: false)
    }
  }

  private func fetchCatalogBatch<T>(
    _ items: [T], pauseMilliseconds: Int, fetch: (T) async -> Bool
  ) async {
    for (index, item) in items.enumerated() {
      if Task.isCancelled || !onlineMetadataEnabled { break }
      if await fetch(item) { publish() }
      if index + 1 < items.count {
        try? await Task.sleep(for: .milliseconds(pauseMilliseconds))
      }
    }
  }

  private func startMetadataEnrichment() {
    metadataTask?.cancel()
    metadataTask = Task { [weak self] in
      await self?.enrichMetadata()
    }
  }

  /// Reads container tags one local file at a time after scanning so large folders stay fast and
  /// iCloud placeholders never start downloading.
  private func enrichMetadata() async {
    let selected = selectedFolder?.id
    let orderedSourceIDs =
      sources.map(\.saved.id).sorted { ($0 == selected ? 0 : 1) < ($1 == selected ? 0 : 1) }
    var pending: [(sourceID: String, video: Video)] = []
    for sourceID in orderedSourceIDs {
      for video in index.snapshots[sourceID] ?? [] where video.needsMetadata {
        pending.append((sourceID, video))
      }
    }
    guard !pending.isEmpty else { return }

    var indexDirty = false
    var unpublishedChanges = 0
    for (sourceID, video) in pending {
      if Task.isCancelled { break }
      guard let access = access(for: video) else { continue }
      let scoped = access.root.startAccessingSecurityScopedResource()
      defer { if scoped { access.root.stopAccessingSecurityScopedResource() } }
      guard await Storage.isLocal(access.file) else { continue }

      let raw = await MediaMetadata.read(from: access.file)
      if Task.isCancelled { break }
      let cleaned = MediaMetadata.clean(
        raw, filename: access.file.lastPathComponent, parsed: video.parsed)

      guard var snapshot = index.snapshots[sourceID],
        let pos = snapshot.firstIndex(where: { $0.id == video.id && $0.size == video.size })
      else { continue }
      snapshot[pos].metadata = cleaned
      index.snapshots[sourceID] = snapshot
      indexDirty = true
      if !cleaned.isEmpty {
        unpublishedChanges += 1
        if unpublishedChanges >= 10 {
          publish()
          unpublishedChanges = 0
        }
      }
    }
    if unpublishedChanges > 0 { publish() }
    if indexDirty {
      do { try saveIndex() } catch {
        log.error("Saving container metadata failed: \(error, privacy: .public)")
      }
    }
  }

  func activate() async {
    observing = true
    resolveSources()
    rebuildObservers()
    await refresh()
  }

  func stopObserving() {
    observing = false
    refreshRequested = false
    changeTask?.cancel()
    changeTask = nil
    metadataTask?.cancel()
    metadataTask = nil
    catalogTask?.cancel()
    catalogTask = nil
    for observer in observers.values { observer.stop() }
    observers.removeAll()
  }

  private func rebuildObservers() {
    let expected = Dictionary(
      sources.compactMap { source in source.url.map { (source.saved.id, $0) } },
      uniquingKeysWith: { _, last in last })
    for (id, observer) in observers
    where expected[id].map(Storage.path) != observer.presentedItemURL.map(Storage.path) {
      observer.stop()
      observers.removeValue(forKey: id)
    }
    for (id, url) in expected where observers[id] == nil {
      let observer = SourceObserver(url: url) { [weak self] change in
        Task { @MainActor in
          guard let self, self.observing else { return }
          if case .moved(let url) = change { self.sourceMoved(id: id, to: url) }
          self.scheduleRefresh()
        }
      }
      observers[id] = observer
      observer.start()
    }
  }

  private func sourceMoved(id: String, to url: URL) {
    guard let i = sources.firstIndex(where: { $0.saved.id == id }) else { return }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      sources[i].saved.bookmark = try Self.bookmark(url)
      sources[i].saved.name = Self.sourceName(url)
      sources[i].url = url
      try persist(sources)
    } catch { log.error("Updating a moved source failed: \(error, privacy: .public)") }
  }

  /// Coalesces a burst of file events into one scan.
  private func scheduleRefresh() {
    changeTask?.cancel()
    changeTask = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
      guard let self, self.observing else { return }
      self.changeTask = nil
      await self.refresh()
    }
  }
}
