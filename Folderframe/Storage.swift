import Foundation
import OSLog

extension Logger {
  /// The bundle identifier, so a rename touches only the build setting.
  static let subsystem = Bundle.main.bundleIdentifier ?? "com.wiltodelta.folderframe"
}

enum Storage {
  /// UI tests launch with --isolated-storage, so a run on a real iPhone keeps the owner's
  /// sources, index and watch progress untouched.
  static let isolated: Bool = {
    #if DEBUG
      ProcessInfo.processInfo.arguments.contains("--isolated-storage")
    #else
      false
    #endif
  }()
  private static let suite = "\(Logger.subsystem).uitests"
  static let defaults = isolated ? UserDefaults(suiteName: suite)! : .standard

  /// Every isolated launch starts empty, so UI tests do not depend on an earlier run. The app
  /// calls this before anything reads storage.
  static func resetIfIsolated() {
    guard isolated else { return }
    UserDefaults().removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: directory)
    try? FileManager.default.removeItem(at: thumbnails)
    try? FileManager.default.removeItem(at: catalog)
  }
  static var directory: URL {
    URL.applicationSupportDirectory.appendingPathComponent(
      isolated ? "UITestLibrary" : "Library", isDirectory: true)
  }
  /// Preview frames are a cache: the system may purge them, and they rebuild from the files.
  static var thumbnails: URL {
    URL.cachesDirectory.appendingPathComponent(
      isolated ? "UITestThumbnails" : "Thumbnails", isDirectory: true)
  }
  /// Named after the file's identity, size, and preview format version, so replaced files and
  /// upgraded frame selection rebuild cleanly.
  static func thumbnail(for video: Video) -> URL {
    thumbnails.appendingPathComponent("\(video.id)-\(video.size)-v2.jpg")
  }
  /// Cached remote episode still keyed by its URL digest, kept separate from VLC frames.
  static func stillThumbnail(for urlString: String) -> URL {
    thumbnails.appendingPathComponent("still-\(VideoScanner.digest(urlString)).jpg")
  }
  /// Cached online show and episode metadata from TMDB or TVmaze.
  static var catalog: URL {
    URL.cachesDirectory.appendingPathComponent(
      isolated ? "UITestShowCatalog.json" : "show-catalog.json")
  }
  static var index: URL { directory.appendingPathComponent("library.json") }
  static var progress: URL { directory.appendingPathComponent("progress.json") }

  static func prepareDirectory() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  /// The index rebuilds from the originals in Files, so it skips iCloud Backup. Watch progress
  /// is the person's own data and is backed up.
  static func writeIndex(_ data: Data) throws {
    try prepareDirectory()
    try data.write(to: index, options: .atomic)
    var url = index
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try url.setResourceValues(values)
  }

  static func path(_ url: URL) -> String {
    url.resolvingSymlinksInPath().standardizedFileURL.absoluteString
  }

  /// True when `url` is already on the device rather than an undownloaded iCloud placeholder.
  nonisolated static func isLocal(_ url: URL) async -> Bool {
    let values = try? url.resourceValues(forKeys: [
      .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
    ])
    return values?.isCloudPlaceholder == false
  }

  /// Creates parent folders as needed and writes `data` atomically.
  nonisolated static func writeAtomically(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
  }

  /// Shared request configuration for online metadata and artwork downloads.
  nonisolated static func httpRequest(for url: URL) -> URLRequest {
    var request = URLRequest(url: url)
    request.timeoutInterval = 10
    request.setValue("Folderframe", forHTTPHeaderField: "User-Agent")
    return request
  }
}

extension URLResourceValues {
  /// An iCloud file whose current version is not on the device. Reading needs the
  /// `isUbiquitousItem` and `ubiquitousItemDownloadingStatus` keys.
  var isCloudPlaceholder: Bool {
    isUbiquitousItem == true && ubiquitousItemDownloadingStatus != .current
  }
}
