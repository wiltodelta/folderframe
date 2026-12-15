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

  /// Watch progress follows the file's exact byte size, so renaming, moving or reconnecting the
  /// same file keeps its position. Two different video files of identical size are unlikely.
  var progressKey: String { "\(size)" }

  var show: String? {
    if case .episode(let show, _, _) = parsed.kind { return show }
    return nil
  }
  var season: Int? {
    if case .episode(_, let season, _) = parsed.kind { return season }
    return nil
  }
  var episode: Int? {
    if case .episode(_, _, let episode) = parsed.kind { return episode }
    return nil
  }

  /// "S01E02", or nil for a movie.
  var episodeCode: String? {
    guard let season, let episode else { return nil }
    return String(format: "S%02dE%02d", season, episode)
  }

  /// The row title: the episode name, or its number when the file has none.
  var displayTitle: String {
    if let episode, parsed.title.isEmpty { return String(localized: "Episode \(episode)") }
    return parsed.title
  }
  /// The title shown in the player and on the Lock Screen.
  var playerTitle: String {
    guard let show, let code = episodeCode else { return parsed.title }
    return parsed.title.isEmpty ? "\(show) · \(code)" : "\(show) · \(code) · \(parsed.title)"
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
}

struct Show: Identifiable, Equatable {
  let id: String
  let name: String
  let seasons: [Season]
  var episodes: [Video] { seasons.flatMap(\.episodes) }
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
      if Array(directory) == Array(folder) { return name.hasPrefix(stem) }
      guard directory.count > folder.count, Array(directory.prefix(folder.count)) == Array(folder)
      else { return false }
      let extra = directory.dropFirst(folder.count).map { $0.lowercased() }
      guard let first = extra.first, ["subs", "subtitles", "sub"].contains(first) else {
        return false
      }
      return extra.count == 2 ? extra[1] == stem : extra.count == 1 && name.hasPrefix(stem)
    }.map { $0.joined(separator: "/") }.sorted()
  }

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
  private static let sourcesKey = "videoSources"
  private static let selectedFolderKey = "selectedFolder"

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

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    selectedFolderID = defaults.string(forKey: Self.selectedFolderKey)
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
    for source in sources where selected == nil || source.saved.id == selected {
      for video in index.snapshots[source.saved.id] ?? []
      where seen.insert(video.sourcePath).inserted {
        merged.append(video)
      }
    }
    videos = merged
    var grouped: [String: [Video]] = [:]
    var films: [Video] = []
    for video in merged {
      if let show = video.show {
        grouped[EpisodeParser.showKey(show), default: []].append(video)
      } else {
        films.append(video)
      }
    }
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
      }.sorted { $0.number < $1.number }
      return Show(id: key, name: name, seasons: seasons)
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    movies = films.sorted {
      $0.parsed.title.localizedStandardCompare($1.parsed.title) == .orderedAscending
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

  /// Removes the previews of videos that left the library or were replaced.
  private func pruneThumbnails() {
    let wanted = Set(
      index.snapshots.values.joined().map { Storage.thumbnail(for: $0).lastPathComponent })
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
    guard !sources.isEmpty else { return }
    if isRefreshing {
      refreshRequested = true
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
          index.snapshots[source.saved.id] = result.videos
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
        pruneThumbnails()
        publish()
      }
      status =
        failures > 0
        ? String(localized: "Some folders are unavailable. Pull to retry.")
        : pending > 0
          ? String(localized: "\(pending) videos are in iCloud and download when played.") : nil
    } while refreshRequested && !Task.isCancelled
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
