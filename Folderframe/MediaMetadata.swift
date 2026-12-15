import Foundation
import MobileVLCKit

/// Container tags read locally from a video file (MKV, MP4, etc.) once it is on the device.
struct EmbeddedMetadata: Codable, Equatable, Sendable {
  var title: String?
  var showName: String?
  var season: Int?
  var episode: Int?
  var year: Int?

  var isEmpty: Bool {
    title == nil && showName == nil && season == nil && episode == nil && year == nil
  }
}

/// Unfiltered tags returned by VLC before filename/junk filtering.
struct RawMediaMetadata: Equatable, Sendable {
  var title: String?
  var showName: String?
  var season: Int?
  var episode: Int?
  var date: String?
}

/// Reads container metadata locally through VLC without touching the network or iCloud
/// placeholders, and filters out release-name or filename-fallback tags.
enum MediaMetadata {
  @MainActor
  static func read(from url: URL) async -> RawMediaMetadata? {
    await withCheckedContinuation { continuation in
      ParseRequest(continuation: continuation).start(url)
    }
  }

  static func clean(
    _ raw: RawMediaMetadata?, filename: String, parsed: ParsedVideo
  ) -> EmbeddedMetadata {
    guard let raw else { return EmbeddedMetadata() }
    let showFromMeta = cleanShowName(raw.showName)
    let episodeFromMeta = raw.episode.flatMap { $0 > 0 ? $0 : nil }
    let seasonFromMeta = raw.season.flatMap { $0 > 0 ? $0 : nil }
    let showName: String? =
      switch parsed.kind {
      case .episode(let show, _, _): show
      case .movie: episodeFromMeta != nil ? showFromMeta : nil
      }
    let title = cleanTitle(raw.title, filename: filename, show: showName)
    let year = raw.date.flatMap(EpisodeParser.year(in:))
    return EmbeddedMetadata(
      title: title, showName: showFromMeta, season: seasonFromMeta, episode: episodeFromMeta,
      year: year)
  }

  private static let domainPattern = try! NSRegularExpression(
    pattern: #"(?i)^[a-z0-9.-]+\.(?:com|org|net|ru|tv|me|io|cc|to|info|biz)(?:/.*)?$"#)
  private static let genericEpisodePattern = try! NSRegularExpression(
    pattern: #"(?i)^(?:episode|ep\.?|e|серия|эпизод|title|track)\s*#?\d+$"#)
  private static let genericTitlePattern = try! NSRegularExpression(
    pattern: #"(?i)^(?:title\s*\d+|untitled|video\s*\d*)$"#)

  private static func isURLOrDomain(_ text: String) -> Bool {
    let lower = text.lowercased()
    if lower.contains("://") || lower.hasPrefix("www.") { return true }
    let range = NSRange(text.startIndex..., in: text)
    return domainPattern.firstMatch(in: text, range: range) != nil
  }

  private static func cleanShowName(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !isURLOrDomain(trimmed) else { return nil }
    return trimmed
  }

  private static func cleanTitle(_ raw: String?, filename: String, show: String?) -> String? {
    guard let trimmed = cleanShowName(raw) else { return nil }

    // libVLC falls back to the filename when a container has no title tag.
    let stem = (filename as NSString).deletingPathExtension
    let decodedFilename = filename.removingPercentEncoding ?? filename
    let decodedStem = stem.removingPercentEncoding ?? stem
    for fallback in [filename, stem, decodedFilename, decodedStem] {
      if trimmed.caseInsensitiveCompare(fallback) == .orderedSame { return nil }
    }

    var candidate: String
    if let afterMarker = EpisodeParser.episodeTitle(in: trimmed) {
      candidate = afterMarker
    } else {
      candidate = stripLeadingShow(trimmed, show: show)
      // Dot/underscore-packed release strings (e.g. "Beach.House.1080p.WEB-DL") are cleaned,
      // while ordinary titles with spaces ("Dr. No", "Caught in the Web") keep their words intact.
      if !candidate.contains(where: \.isWhitespace) {
        let ext = (candidate as NSString).pathExtension.lowercased()
        let hadVideoExt = VideoFormats.video.contains(ext)
        if hadVideoExt { candidate = (candidate as NSString).deletingPathExtension }
        if hadVideoExt || EpisodeParser.containsReleaseTag(candidate) {
          candidate = EpisodeParser.clean(candidate)
        }
      }
    }

    candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !candidate.isEmpty, !isURLOrDomain(candidate) else { return nil }

    let range = NSRange(candidate.startIndex..., in: candidate)
    if genericTitlePattern.firstMatch(in: candidate, range: range) != nil { return nil }

    if let show {
      if candidate.allSatisfy(\.isNumber) { return nil }
      if genericEpisodePattern.firstMatch(in: candidate, range: range) != nil { return nil }
      if EpisodeParser.showKey(candidate) == EpisodeParser.showKey(show) { return nil }
    }

    return candidate
  }

  /// Drops a redundant `"Show Name - "` or `"Show Name: "` prefix from an episode tag.
  private static func stripLeadingShow(_ text: String, show: String?) -> String {
    guard let show else { return text }
    let targetKey = EpisodeParser.showKey(show)
    guard !targetKey.isEmpty else { return text }
    for separator in [" - ", " – ", " — ", ": "] {
      if let range = text.range(of: separator) {
        let prefix = String(text[..<range.lowerBound])
        if EpisodeParser.showKey(prefix) == targetKey {
          return String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
      }
    }
    return text
  }
}

/// Bridges VLCMedia's async local parser to one continuation.
private final class ParseRequest: NSObject, VLCMediaDelegate {
  private var continuation: CheckedContinuation<RawMediaMetadata?, Never>?
  private var media: VLCMedia?
  private var timeoutWork: DispatchWorkItem?
  /// VLCMedia holds its delegate weakly, so the request keeps itself alive until parsing finishes.
  private var keepAlive: ParseRequest?

  init(continuation: CheckedContinuation<RawMediaMetadata?, Never>) {
    self.continuation = continuation
  }

  @MainActor
  func start(_ url: URL) {
    let media = VLCMedia(url: url)
    media.delegate = self
    self.media = media
    keepAlive = self
    let timeout = DispatchWorkItem { [weak self] in
      Task { @MainActor in
        self?.finish(nil)
      }
    }
    timeoutWork = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(3), execute: timeout)
    // Empty options = VLCMediaParseLocal (0x00): local container headers only, never network.
    if media.parse(options: [], timeout: 3000) != 0 {
      finish(nil)
    }
  }

  @MainActor
  private func finish(_ raw: RawMediaMetadata?) {
    timeoutWork?.cancel()
    timeoutWork = nil
    media?.delegate = nil
    continuation?.resume(returning: raw)
    continuation = nil
    media = nil
    keepAlive = nil
  }

  func mediaDidFinishParsing(_ aMedia: VLCMedia) {
    let raw: RawMediaMetadata?
    if aMedia.parsedStatus == .done {
      let meta = aMedia.metaData
      meta.prefetch()
      raw = RawMediaMetadata(
        title: meta.title,
        showName: meta.showName,
        season: meta.season > 0 ? Int(meta.season) : nil,
        episode: meta.episode > 0 ? Int(meta.episode) : nil,
        date: meta.date)
    } else {
      raw = nil
    }
    DispatchQueue.main.async { self.finish(raw) }
  }
}
