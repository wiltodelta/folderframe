import Foundation
import OSLog

/// Episode title and optional 16:9 still URL retrieved from TVmaze.
struct CatalogEpisode: Codable, Equatable, Sendable {
  let title: String
  let stillURL: String?
}

/// Cached TVmaze lookup result for a show, including negative hits so home videos are not
/// queried on every launch.
struct CachedShow: Codable, Equatable, Sendable {
  /// Keyed by `"S01E02"` (`EpisodeParser.episodeCode`).
  let episodes: [String: CatalogEpisode]
  let fetchedAt: Date
}

/// Looks up show and episode metadata on TVmaze (keyless, CC BY-SA 4.0) and caches results on
/// disk. Only recognized show names are sent; movies and unrecognized folders are never queried.
@MainActor
final class ShowCatalog {
  typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

  struct ShowQuery: Equatable {
    let title: String
    let year: Int?
    let country: String?
  }

  struct SearchCandidate: Decodable, Equatable, Sendable {
    let score: Double
    let show: TVMazeShow
  }

  struct TVMazeShow: Decodable, Equatable, Sendable {
    struct Country: Decodable, Equatable, Sendable {
      let code: String?
    }
    struct Network: Decodable, Equatable, Sendable {
      let country: Country?
    }
    let id: Int
    let name: String
    let premiered: String?
    let network: Network?
    let webChannel: Network?

    var countryCode: String? {
      network?.country?.code ?? webChannel?.country?.code
    }
  }

  struct TVMazeEpisode: Decodable, Equatable, Sendable {
    struct ImageSet: Decodable, Equatable, Sendable {
      let medium: String?
      let original: String?
    }
    let season: Int
    let number: Int?
    let name: String
    let image: ImageSet?
  }

  private static let ttl: TimeInterval = 7 * 24 * 60 * 60
  private static let trailingYearPattern = try! NSRegularExpression(
    pattern: #"(?:\s*\(((?:19|20)\d{2})\)|\s+((?:19|20)\d{2}))\s*$"#)
  private static let trailingCountryPattern = try! NSRegularExpression(
    pattern: #"(?i)(?:\s*\((US|UK)\)|\s+(US|UK))\s*$"#)

  private var entries: [String: CachedShow] = [:]
  private var dirty = false
  private let url: URL
  private let transport: Transport
  private let now: () -> Date
  private let log = Logger(subsystem: Logger.subsystem, category: "ShowCatalog")

  init(
    url: URL = Storage.catalog,
    transport: @escaping Transport = { try await URLSession.shared.data(for: $0) },
    now: @escaping () -> Date = Date.init
  ) {
    self.url = url
    self.transport = transport
    self.now = now
    load()
  }

  func episode(forShowKey showKey: String, code: String) -> CatalogEpisode? {
    entries[showKey]?.episodes[code]
  }

  /// True when the show has no cached entry or its entry is older than the refresh window.
  func needsFetch(showKey: String) -> Bool {
    guard let cached = entries[showKey] else { return true }
    return now().timeIntervalSince(cached.fetchedAt) >= Self.ttl
  }

  /// Drops cache entries for shows no longer in the library.
  func prune(keeping showKeys: Set<String>) {
    let before = entries.count
    entries = entries.filter { showKeys.contains($0.key) }
    if entries.count != before {
      dirty = true
      flush()
    }
  }

  /// Writes pending catalog updates to disk once after a batch of lookups.
  func flush() {
    guard dirty else { return }
    dirty = false
    save()
  }

  /// Fetches TVmaze metadata for one show if missing or stale. Returns true when cache data
  /// changed in a way that could update displayed episode titles or stills.
  @discardableResult
  func fetchIfNeeded(showKey: String, showName: String, persist: Bool = true) async -> Bool {
    guard needsFetch(showKey: showKey) else { return false }
    let query = Self.parseQuery(showName)
    guard !query.title.isEmpty else { return false }

    do {
      guard let searchURL = Self.searchURL(for: query.title) else { return false }
      let candidates: [SearchCandidate] = try await requestJSON(searchURL)
      if Task.isCancelled { return false }
      guard let match = Self.pickMatch(from: candidates, query: query) else {
        let miss = CachedShow(episodes: [:], fetchedAt: now())
        let changed = entries[showKey]?.episodes.isEmpty == false
        entries[showKey] = miss
        dirty = true
        if persist { flush() }
        return changed
      }

      guard let episodesURL = URL(string: "https://api.tvmaze.com/shows/\(match.id)/episodes")
      else { return false }
      let rawEpisodes: [TVMazeEpisode] = try await requestJSON(episodesURL)
      if Task.isCancelled { return false }

      var map: [String: CatalogEpisode] = [:]
      for ep in rawEpisodes {
        guard let number = ep.number, ep.season >= 0, number > 0 else { continue }
        let title = ep.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { continue }
        let code = EpisodeParser.episodeCode(season: ep.season, episode: number)
        let still = ep.image?.medium ?? ep.image?.original
        map[code] = CatalogEpisode(title: title, stillURL: still)
      }
      let updated = CachedShow(episodes: map, fetchedAt: now())
      let changed = entries[showKey]?.episodes != updated.episodes
      entries[showKey] = updated
      dirty = true
      if persist { flush() }
      return changed
    } catch is CancellationError {
      return false
    } catch {
      log.warning(
        "TVmaze lookup for \(showName, privacy: .public) failed: \(error, privacy: .public)")
      return false
    }
  }

  // MARK: - Pure query and matching helpers

  static func parseQuery(_ raw: String) -> ShowQuery {
    var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    var year: Int?
    var country: String?

    // Extract optional trailing year or country tag (in either order) when text remains before it.
    for _ in 0..<2 {
      if year == nil, let matched = stripTrailingTag(&working, matching: trailingYearPattern) {
        year = Int(matched)
        continue
      }
      if country == nil, let matched = stripTrailingTag(&working, matching: trailingCountryPattern)
      {
        let upper = matched.uppercased()
        country = upper == "UK" ? "GB" : upper
        continue
      }
      break
    }

    return ShowQuery(title: working, year: year, country: country)
  }

  private static func stripTrailingTag(
    _ working: inout String, matching pattern: NSRegularExpression
  ) -> String? {
    let range = NSRange(working.startIndex..., in: working)
    guard let match = pattern.firstMatch(in: working, range: range),
      let whole = Range(match.range, in: working)
    else { return nil }
    let prefix = String(working[..<whole.lowerBound]).trimmingCharacters(
      in: .whitespacesAndNewlines)
    guard !prefix.isEmpty else { return nil }
    let captured =
      Range(match.range(at: 1), in: working) ?? Range(match.range(at: 2), in: working)
    guard let captured else { return nil }
    let value = String(working[captured])
    working = prefix
    return value
  }

  /// Picks a confident show match, rejecting unrelated fuzzy hits (such as synthetic test names).
  static func pickMatch(from candidates: [SearchCandidate], query: ShowQuery) -> TVMazeShow? {
    let targetKey = EpisodeParser.showKey(query.title)
    guard !targetKey.isEmpty else { return nil }

    let exact = candidates.filter { EpisodeParser.showKey($0.show.name) == targetKey }
    if !exact.isEmpty {
      return chooseBest(from: exact, year: query.year, country: query.country)
    }

    let prefixMatches = candidates.filter { candidate in
      guard candidate.score >= 0.85 else { return false }
      let key = EpisodeParser.showKey(candidate.show.name)
      return key.hasPrefix(targetKey + " ") || targetKey.hasPrefix(key + " ")
    }
    return chooseBest(from: prefixMatches, year: query.year, country: query.country)
  }

  private static func chooseBest(
    from candidates: [SearchCandidate], year: Int?, country: String?
  ) -> TVMazeShow? {
    guard !candidates.isEmpty else { return nil }
    var pool = candidates
    if let year {
      let byYear = pool.filter { $0.show.premiered?.hasPrefix("\(year)") == true }
      if !byYear.isEmpty { pool = byYear }
    }
    if let country {
      let byCountry = pool.filter {
        $0.show.countryCode?.caseInsensitiveCompare(country) == .orderedSame
      }
      if !byCountry.isEmpty { pool = byCountry }
    }
    return pool.max { $0.score < $1.score }?.show
  }

  private static func searchURL(for query: String) -> URL? {
    var components = URLComponents(string: "https://api.tvmaze.com/search/shows")
    components?.queryItems = [URLQueryItem(name: "q", value: query)]
    return components?.url
  }

  // MARK: - HTTP and persistence

  private enum FetchError: Error {
    case httpStatus(Int)
  }

  private func requestJSON<T: Decodable>(_ url: URL) async throws -> T {
    let request = Storage.httpRequest(for: url)
    log.info("TVmaze request GET \(url.absoluteString, privacy: .public)")
    let (data, response) = try await transport(request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    log.info(
      "TVmaze response \(status, privacy: .public) for \(url.path, privacy: .public) (\(data.count, privacy: .public) bytes)"
    )
    guard (200..<300).contains(status) else {
      throw FetchError.httpStatus(status)
    }
    return try JSONDecoder().decode(T.self, from: data)
  }

  private func load() {
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    do {
      entries = try JSONDecoder().decode([String: CachedShow].self, from: Data(contentsOf: url))
    } catch {
      log.warning("Loading show catalog failed: \(error, privacy: .public)")
    }
  }

  private func save() {
    do {
      try Storage.writeAtomically(JSONEncoder().encode(entries), to: url)
    } catch {
      log.warning("Saving show catalog failed: \(error, privacy: .public)")
    }
  }
}
