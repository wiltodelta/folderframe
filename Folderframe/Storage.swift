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
  }
  static var directory: URL {
    URL.applicationSupportDirectory.appendingPathComponent(
      isolated ? "UITestLibrary" : "Library", isDirectory: true)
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
}
