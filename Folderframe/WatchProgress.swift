import Foundation
import OSLog
import Observation

/// Where the person stopped in each video and which ones they finished, keyed by
/// `Video.progressKey` so the record survives renames, moves and reconnections.
@MainActor @Observable
final class WatchProgress {
  struct Entry: Codable, Equatable, Sendable {
    var position: Double
    var duration: Double
    var watched: Bool
    var updated: Date
  }

  /// A video counts as finished once the remaining part is mostly credits.
  static let finishedFraction = 0.92
  /// Positions closer to the start than this restart from the beginning.
  static let minimumResume = 30.0

  private(set) var entries: [String: Entry] = [:]
  @ObservationIgnored private let url: URL
  @ObservationIgnored private let log = Logger(subsystem: Logger.subsystem, category: "Progress")

  init(url: URL = Storage.progress) {
    self.url = url
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    do {
      entries = try JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: url))
    } catch {
      log.error("Loading watch progress failed: \(error, privacy: .public)")
      // The next save would overwrite the only copy of the history.
      let aside = url.appendingPathExtension("unreadable")
      try? FileManager.default.removeItem(at: aside)
      do { try FileManager.default.moveItem(at: url, to: aside) } catch {
        log.error("Setting unreadable progress aside failed: \(error, privacy: .public)")
      }
    }
  }

  func entry(for video: Video) -> Entry? { entries[video.progressKey] }
  func isWatched(_ video: Video) -> Bool { entries[video.progressKey]?.watched == true }

  /// The first episode not yet watched, or the first episode once all are.
  func nextUp(in show: Show) -> Video? {
    nextUp(in: show.episodes)
  }

  /// The first episode not yet watched in a pre-flattened episode list, or the first once all are.
  func nextUp(in episodes: [Video]) -> Video? {
    episodes.first { !isWatched($0) } ?? episodes.first
  }

  /// The entry of a video that is started but not finished.
  private func inProgress(_ video: Video) -> Entry? {
    guard let entry = entries[video.progressKey], !entry.watched,
      entry.position >= Self.minimumResume
    else { return nil }
    return entry
  }

  /// The position to resume from, or nil to start at the beginning.
  func resumePosition(for video: Video) -> Double? { inProgress(video)?.position }

  /// The fraction watched, for the row's progress bar; nil when not started or finished.
  func fraction(for video: Video) -> Double? {
    guard let entry = inProgress(video), entry.duration > 0 else { return nil }
    return min(entry.position / entry.duration, 1)
  }

  func record(_ video: Video, position: Double, duration: Double, now: Date = .now) {
    guard position.isFinite, duration.isFinite, duration > 0 else { return }
    let finished = position / duration >= Self.finishedFraction
    let previous = entries[video.progressKey]
    entries[video.progressKey] = Entry(
      position: finished ? 0 : position, duration: duration,
      // Rewatching part of a finished video keeps its mark.
      watched: finished || previous?.watched == true,
      updated: now)
    save()
  }

  func setWatched(_ video: Video, _ watched: Bool, now: Date = .now) {
    var entry =
      entries[video.progressKey] ?? Entry(position: 0, duration: 0, watched: false, updated: now)
    entry.watched = watched
    entry.position = 0
    entry.updated = now
    entries[video.progressKey] = entry
    save()
  }

  /// Videos to offer first: unfinished ones, then the next unwatched episode of each show the
  /// person has been watching, most recent first.
  func continueWatching(in library: VideoLibrary) -> [Video] {
    var picks: [(Video, Date)] = []
    var coveredShows = Set<String>()
    for video in library.videos {
      guard let entry = inProgress(video) else { continue }
      picks.append((video, entry.updated))
      if let show = video.show { coveredShows.insert(EpisodeParser.showKey(show)) }
    }
    for show in library.shows where !coveredShows.contains(show.id) {
      let episodes = show.episodes
      let watched = episodes.indices.compactMap { i in
        entries[episodes[i].progressKey].flatMap { $0.watched ? (i, $0.updated) : nil }
      }
      guard let (last, updated) = watched.max(by: { $0.1 < $1.1 }),
        let next = episodes[(last + 1)...].first(where: { !isWatched($0) })
      else { continue }
      picks.append((next, updated))
    }
    return picks.sorted { $0.1 > $1.1 }.map(\.0)
  }

  private func save() {
    do {
      try Storage.prepareDirectory()
      try JSONEncoder().encode(entries).write(to: url, options: .atomic)
    } catch {
      log.error("Saving watch progress failed: \(error, privacy: .public)")
    }
  }
}
