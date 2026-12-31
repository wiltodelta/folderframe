import Foundation
import OSLog

/// Show- or movie-level artwork and summary retrieved from TMDB or TVmaze.
struct CatalogDetails: Codable, Equatable, Sendable {
  let title: String?
  let overview: String?
  let year: Int?
  let rating: Double?
  let backdropURL: String?
  let posterURL: String?

  /// Preferred 16:9 backdrop, falling back to vertical poster when no backdrop exists.
  var artworkURL: String? { backdropURL ?? posterURL }

  /// All artwork URLs referenced by this entry, for cache retention during pruning.
  var artworkURLs: [String] { [backdropURL, posterURL].compactMap { $0 } }

  var hasHeaderContent: Bool {
    artworkURL != nil || year != nil || rating != nil || overview != nil
  }
}

/// Episode title, optional 16:9 still URL, synopsis, and runtime retrieved from TMDB or TVmaze.
struct CatalogEpisode: Codable, Equatable, Sendable {
  let title: String
  let stillURL: String?
  let overview: String?
  let runtime: Int?

  init(title: String, stillURL: String? = nil, overview: String? = nil, runtime: Int? = nil) {
    self.title = title
    self.stillURL = stillURL
    self.overview = overview
    self.runtime = runtime
  }
}

/// Online metadata provider used for a cached entry.
enum CatalogProvider: String, Codable, Sendable {
  case tmdb
  case tvmaze

  var displayName: String { self == .tmdb ? "TMDB" : "TVmaze" }
}

/// Cached online lookup result for a show, including negative hits so home videos are not
/// queried on every launch.
struct CachedShow: Codable, Equatable, Sendable {
  /// Matched show ID on the provider, or nil for a negative hit.
  let showID: Int?
  /// Show-level artwork, localized title, year, rating, and overview.
  let info: CatalogDetails?
  /// Custom season names (keyed by season number) when a season has a distinctive title.
  let seasonNames: [Int: String]
  /// Keyed by `"S01E02"` (`EpisodeParser.episodeCode`).
  let episodes: [String: CatalogEpisode]
  /// Season numbers already fetched, or nil when the provider returns all seasons at once.
  let fetchedSeasons: Set<Int>?
  /// Language tag when fetched, so switching device language refreshes localized titles.
  let language: String
  let source: CatalogProvider
  let fetchedAt: Date
}

/// Cached TMDB lookup result for a movie.
struct CachedMovie: Codable, Equatable, Sendable {
  let movie: CatalogDetails?
  let language: String
  let fetchedAt: Date
}

/// Looks up localized show, episode, and movie metadata on TMDB when a build-time token is
/// present, falling back to keyless TVmaze (CC BY-SA 4.0) for open-source builds without a token.
@MainActor
final class ShowCatalog {
  typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

  struct ShowQuery: Equatable {
    let title: String
    let year: Int?
    let country: String?
  }

  // MARK: - TMDB payloads

  private struct TMDBSearchResponse<Item: Decodable & Sendable>: Decodable, Sendable {
    let results: [Item]
  }

  struct TMDBTVShow: Decodable, Equatable, Sendable {
    let id: Int
    let name: String
    let originalName: String?
    let firstAirDate: String?
    let originCountry: [String]?
    let overview: String?
    let backdropPath: String?
    let posterPath: String?
    let voteAverage: Double?
    let popularity: Double

    init(
      id: Int, name: String, originalName: String? = nil, firstAirDate: String? = nil,
      originCountry: [String]? = nil, overview: String? = nil, backdropPath: String? = nil,
      posterPath: String? = nil, voteAverage: Double? = nil, popularity: Double
    ) {
      self.id = id
      self.name = name
      self.originalName = originalName
      self.firstAirDate = firstAirDate
      self.originCountry = originCountry
      self.overview = overview
      self.backdropPath = backdropPath
      self.posterPath = posterPath
      self.voteAverage = voteAverage
      self.popularity = popularity
    }

    private enum CodingKeys: String, CodingKey {
      case id, name, overview, popularity
      case originalName = "original_name"
      case firstAirDate = "first_air_date"
      case originCountry = "origin_country"
      case backdropPath = "backdrop_path"
      case posterPath = "poster_path"
      case voteAverage = "vote_average"
    }
  }

  struct TMDBSeasonResponse: Decodable, Sendable {
    struct Episode: Decodable, Sendable {
      let seasonNumber: Int
      let episodeNumber: Int
      let name: String
      let overview: String?
      let runtime: Int?
      let stillPath: String?

      private enum CodingKeys: String, CodingKey {
        case name, overview, runtime
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case stillPath = "still_path"
      }
    }
    let name: String?
    let episodes: [Episode]
  }

  struct TMDBMovie: Decodable, Equatable, Sendable {
    let id: Int
    let title: String
    let originalTitle: String?
    let releaseDate: String?
    let overview: String?
    let backdropPath: String?
    let posterPath: String?
    let voteAverage: Double?
    let popularity: Double

    init(
      id: Int, title: String, originalTitle: String? = nil, releaseDate: String? = nil,
      overview: String? = nil, backdropPath: String? = nil, posterPath: String? = nil,
      voteAverage: Double? = nil, popularity: Double
    ) {
      self.id = id
      self.title = title
      self.originalTitle = originalTitle
      self.releaseDate = releaseDate
      self.overview = overview
      self.backdropPath = backdropPath
      self.posterPath = posterPath
      self.voteAverage = voteAverage
      self.popularity = popularity
    }

    private enum CodingKeys: String, CodingKey {
      case id, title, overview, popularity
      case originalTitle = "original_title"
      case releaseDate = "release_date"
      case backdropPath = "backdrop_path"
      case posterPath = "poster_path"
      case voteAverage = "vote_average"
    }
  }

  // MARK: - TVmaze payloads

  struct SearchCandidate: Decodable, Equatable, Sendable {
    let score: Double
    let show: TVMazeShow
  }

  struct TVMazeImageSet: Decodable, Equatable, Sendable {
    let medium: String?
    let original: String?
  }

  struct TVMazeShow: Decodable, Equatable, Sendable {
    struct Country: Decodable, Equatable, Sendable {
      let code: String?
    }
    struct Network: Decodable, Equatable, Sendable {
      let country: Country?
    }
    struct Rating: Decodable, Equatable, Sendable {
      let average: Double?
    }
    let id: Int
    let name: String
    let premiered: String?
    let summary: String?
    let image: TVMazeImageSet?
    let rating: Rating?
    let network: Network?
    let webChannel: Network?

    init(
      id: Int, name: String, premiered: String? = nil, summary: String? = nil,
      image: TVMazeImageSet? = nil, rating: Rating? = nil, network: Network? = nil,
      webChannel: Network? = nil
    ) {
      self.id = id
      self.name = name
      self.premiered = premiered
      self.summary = summary
      self.image = image
      self.rating = rating
      self.network = network
      self.webChannel = webChannel
    }

    var countryCode: String? {
      network?.country?.code ?? webChannel?.country?.code
    }
  }

  struct TVMazeEpisode: Decodable, Equatable, Sendable {
    let season: Int
    let number: Int?
    let name: String
    let runtime: Int?
    let summary: String?
    let image: TVMazeImageSet?
  }

  private struct Store: Codable {
    static let currentVersion = 2
    var version: Int = Store.currentVersion
    var shows: [String: CachedShow] = [:]
    var movies: [String: CachedMovie] = [:]
  }

  private static let ttl: TimeInterval = 7 * 24 * 60 * 60
  private static let tmdbStillBase = "https://image.tmdb.org/t/p/w300"
  private static let tmdbBackdropBase = "https://image.tmdb.org/t/p/w780"
  private static let tmdbPosterBase = "https://image.tmdb.org/t/p/w342"
  private static let trailingYearPattern = try! NSRegularExpression(
    pattern: #"(?:\s*\(((?:19|20)\d{2})\)|\s+((?:19|20)\d{2}))\s*$"#)
  private static let trailingCountryPattern = try! NSRegularExpression(
    pattern: #"(?i)(?:\s*\((US|UK)\)|\s+(US|UK))\s*$"#)
  private static let blockTagPattern = try! NSRegularExpression(
    pattern: #"(?i)</?(?:p|br|div|li|h[1-6])\b[^>]*>"#)
  private static let htmlTagPattern = try! NSRegularExpression(pattern: #"<[^>]+>"#)
  private static let htmlEntities: [(String, String)] = [
    ("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
    ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "),
  ]

  private var store = Store()
  private var dirty = false
  private let url: URL
  private let tmdbToken: String?
  private let provider: CatalogProvider
  private let language: String
  private let transport: Transport
  private let now: () -> Date
  private let log = Logger(subsystem: Logger.subsystem, category: "ShowCatalog")

  var usesTMDB: Bool { provider == .tmdb }

  init(
    url: URL = Storage.catalog,
    tmdbToken: String? = ShowCatalog.bundleTMDBToken(),
    language: String = Locale.preferredLanguages.first ?? "en-US",
    transport: @escaping Transport = { try await URLSession.shared.data(for: $0) },
    now: @escaping () -> Date = Date.init
  ) {
    self.url = url
    let cleanedToken = tmdbToken?.trimmingCharacters(in: .whitespacesAndNewlines)
    let token = cleanedToken?.isEmpty == false ? cleanedToken : nil
    self.tmdbToken = token
    self.provider = token != nil ? .tmdb : .tvmaze
    self.language = token != nil ? Self.tmdbLanguage(language) : "en"
    self.transport = transport
    self.now = now
    load()
  }

  /// TMDB knows Chinese by region only and answers `zh-Hant-TW` in Simplified Chinese.
  static func tmdbLanguage(_ identifier: String) -> String {
    let language = Locale(identifier: identifier).language
    guard language.languageCode == .chinese else { return identifier }
    guard language.script == .hanTraditional else { return "zh-CN" }
    return language.region == .hongKong ? "zh-HK" : "zh-TW"
  }

  nonisolated private static func bundleTMDBToken() -> String? {
    Bundle.main.object(forInfoDictionaryKey: "TMDBReadToken") as? String
  }

  func cachedShow(forKey showKey: String) -> CachedShow? {
    store.shows[showKey]
  }

  func episode(forShowKey showKey: String, code: String) -> CatalogEpisode? {
    store.shows[showKey]?.episodes[code]
  }

  func movie(forKey key: String) -> CatalogDetails? {
    guard !store.movies.isEmpty else { return nil }
    return store.movies[key]?.movie
  }

  func movie(title: String, year: Int?) -> CatalogDetails? {
    guard !store.movies.isEmpty else { return nil }
    return store.movies[Self.movieKey(title: title, year: year)]?.movie
  }

  static func movieKey(title: String, year: Int?) -> String {
    "\(EpisodeParser.showKey(title))-\(year.map(String.init) ?? "")"
  }

  private static func normalizedMovieKey(title: String, year: Int?) -> String? {
    let titleKey = EpisodeParser.showKey(title)
    guard !titleKey.isEmpty else { return nil }
    return "\(titleKey)-\(year.map(String.init) ?? "")"
  }

  private func isFresh(_ cached: CachedShow) -> Bool {
    cached.source == provider
      && cached.language == language
      && now().timeIntervalSince(cached.fetchedAt) < Self.ttl
  }

  /// True when the show has no fresh entry for the active provider, language, and seasons.
  func needsFetch(showKey: String, seasons: Set<Int> = []) -> Bool {
    guard let cached = store.shows[showKey], isFresh(cached) else { return true }
    if cached.showID != nil, let fetched = cached.fetchedSeasons, !seasons.isSubset(of: fetched) {
      return true
    }
    return false
  }

  /// True when TMDB is active and the movie has no fresh cached entry for the active language.
  func needsMovieFetch(title: String, year: Int?) -> Bool {
    guard usesTMDB, let key = Self.normalizedMovieKey(title: title, year: year) else {
      return false
    }
    return needsMovieFetch(key: key)
  }

  private func needsMovieFetch(key: String) -> Bool {
    guard let cached = store.movies[key] else { return true }
    if cached.language != language { return true }
    return now().timeIntervalSince(cached.fetchedAt) >= Self.ttl
  }

  /// Drops cache entries for shows and movies no longer in the library.
  func prune(keepingShows showKeys: Set<String>, keepingMovies movieKeys: Set<String> = []) {
    let beforeShows = store.shows.count
    let beforeMovies = store.movies.count
    store.shows = store.shows.filter { showKeys.contains($0.key) }
    store.movies = store.movies.filter { movieKeys.contains($0.key) }
    if store.shows.count != beforeShows || store.movies.count != beforeMovies {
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

  /// Fetches metadata for one show if missing or stale. Returns true when displayed data changed.
  @discardableResult
  func fetchIfNeeded(
    showKey: String, showName: String, seasons: Set<Int> = [], persist: Bool = true
  ) async -> Bool {
    guard needsFetch(showKey: showKey, seasons: seasons) else { return false }
    let query = Self.parseQuery(showName)
    guard !query.title.isEmpty else { return false }
    if usesTMDB {
      return await fetchShowFromTMDB(
        showKey: showKey, showName: showName, query: query, seasons: seasons, persist: persist)
    }
    return await fetchShowFromTVMaze(
      showKey: showKey, showName: showName, query: query, persist: persist)
  }

  /// Fetches TMDB metadata for one movie if missing or stale. Returns true when displayed data
  /// changed.
  @discardableResult
  func fetchMovieIfNeeded(title: String, year: Int?, persist: Bool = true) async -> Bool {
    guard usesTMDB, let key = Self.normalizedMovieKey(title: title, year: year),
      needsMovieFetch(key: key)
    else { return false }
    do {
      guard
        let searchURL = tmdbURL(
          "search/movie", query: [("query", title), ("year", year.map(String.init))])
      else { return false }
      let response: TMDBSearchResponse<TMDBMovie> = try await requestJSON(searchURL)
      if Task.isCancelled { return false }

      let matched = Self.pickTMDBMovie(from: response.results, title: title, year: year)
      let movie = matched.map {
        Self.tmdbDetails(
          title: $0.title, overview: $0.overview, date: $0.releaseDate, voteAverage: $0.voteAverage,
          backdropPath: $0.backdropPath, posterPath: $0.posterPath)
      }
      let updated = CachedMovie(movie: movie, language: language, fetchedAt: now())
      let changed = store.movies[key]?.movie != updated.movie
      store.movies[key] = updated
      dirty = true
      if persist { flush() }
      return changed
    } catch is CancellationError {
      return false
    } catch {
      log.warning(
        "TMDB movie lookup for \(title, privacy: .public) failed: \(error, privacy: .public)")
      return false
    }
  }

  // MARK: - Provider fetches

  private func recordShow(_ updated: CachedShow, forKey showKey: String, persist: Bool) -> Bool {
    let previous = store.shows[showKey]
    let changed =
      previous?.info != updated.info
      || (previous?.seasonNames ?? [:]) != updated.seasonNames
      || (previous?.episodes ?? [:]) != updated.episodes
    store.shows[showKey] = updated
    dirty = true
    if persist { flush() }
    return changed
  }

  private func fetchShowFromTMDB(
    showKey: String, showName: String, query: ShowQuery, seasons: Set<Int>, persist: Bool
  ) async -> Bool {
    do {
      let existing = store.shows[showKey].flatMap { isFresh($0) ? $0 : nil }
      let showID: Int
      let showInfo: CatalogDetails?
      if let cachedID = existing?.showID {
        showID = cachedID
        showInfo = existing?.info
      } else {
        guard
          let searchURL = tmdbURL(
            "search/tv",
            query: [
              ("query", query.title),
              ("first_air_date_year", query.year.map(String.init)),
            ])
        else { return false }
        let response: TMDBSearchResponse<TMDBTVShow> = try await requestJSON(searchURL)
        if Task.isCancelled { return false }
        guard let match = Self.pickTMDBShow(from: response.results, query: query) else {
          return recordShow(
            CachedShow(
              showID: nil, info: nil, seasonNames: [:], episodes: [:], fetchedSeasons: [],
              language: language, source: .tmdb, fetchedAt: now()),
            forKey: showKey, persist: persist)
        }
        showID = match.id
        showInfo = Self.tmdbDetails(
          title: match.name, overview: match.overview, date: match.firstAirDate,
          voteAverage: match.voteAverage, backdropPath: match.backdropPath,
          posterPath: match.posterPath)
      }

      var map = existing?.episodes ?? [:]
      var seasonNames = existing?.seasonNames ?? [:]
      var fetchedSeasons = existing?.fetchedSeasons ?? []
      let targetSeasons = seasons.isEmpty ? [1] : seasons.sorted()
      let missingSeasons = targetSeasons.filter { !fetchedSeasons.contains($0) }

      if !missingSeasons.isEmpty {
        let fetched = try await fetchTMDBSeasons(showID: showID, seasons: missingSeasons)
        if Task.isCancelled { return false }
        for (seasonNumber, season) in fetched {
          if let custom = Self.customSeasonName(
            season.name, seasonNumber: seasonNumber, language: language)
          {
            seasonNames[seasonNumber] = custom
          }
          for ep in season.episodes where ep.episodeNumber > 0 {
            let title = ep.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let still = ep.stillPath.map { Self.tmdbStillBase + $0 }
            let overview = Self.nonEmpty(ep.overview)
            let runtime = Self.positive(ep.runtime)
            guard !title.isEmpty || still != nil || overview != nil else { continue }
            let code = EpisodeParser.episodeCode(
              season: ep.seasonNumber, episode: ep.episodeNumber)
            map[code] = CatalogEpisode(
              title: title, stillURL: still, overview: overview, runtime: runtime)
          }
          fetchedSeasons.insert(seasonNumber)
        }
      }

      return recordShow(
        CachedShow(
          showID: showID, info: showInfo, seasonNames: seasonNames, episodes: map,
          fetchedSeasons: fetchedSeasons, language: language, source: .tmdb, fetchedAt: now()),
        forKey: showKey, persist: persist)
    } catch is CancellationError {
      return false
    } catch {
      log.warning(
        "TMDB TV lookup for \(showName, privacy: .public) failed: \(error, privacy: .public)")
      return false
    }
  }

  /// Fetches missing TMDB seasons concurrently (bounded to 4 in flight) off the main actor.
  private func fetchTMDBSeasons(
    showID: Int, seasons: [Int]
  ) async throws -> [(Int, TMDBSeasonResponse)] {
    let urls: [(Int, URL)] = seasons.compactMap { season in
      tmdbURL("tv/\(showID)/season/\(season)").map { (season, $0) }
    }
    return try await withThrowingTaskGroup(of: (Int, TMDBSeasonResponse).self) { group in
      var iterator = urls.makeIterator()
      var results: [(Int, TMDBSeasonResponse)] = []
      results.reserveCapacity(urls.count)

      func enqueueNext() {
        guard let (seasonNumber, seasonURL) = iterator.next() else { return }
        group.addTask { [self] in
          do {
            let response: TMDBSeasonResponse = try await self.requestJSON(seasonURL)
            return (seasonNumber, response)
          } catch FetchError.httpStatus(404) {
            return (seasonNumber, TMDBSeasonResponse(name: nil, episodes: []))
          }
        }
      }

      for _ in 0..<min(4, urls.count) { enqueueNext() }
      while let pair = try await group.next() {
        results.append(pair)
        enqueueNext()
      }
      return results
    }
  }

  private func fetchShowFromTVMaze(
    showKey: String, showName: String, query: ShowQuery, persist: Bool
  ) async -> Bool {
    do {
      guard let searchURL = Self.tvmazeSearchURL(for: query.title) else { return false }
      let candidates: [SearchCandidate] = try await requestJSON(searchURL)
      if Task.isCancelled { return false }
      guard let match = Self.pickMatch(from: candidates, query: query) else {
        return recordShow(
          CachedShow(
            showID: nil, info: nil, seasonNames: [:], episodes: [:], fetchedSeasons: nil,
            language: language, source: .tvmaze, fetchedAt: now()),
          forKey: showKey, persist: persist)
      }

      guard let episodesURL = URL(string: "https://api.tvmaze.com/shows/\(match.id)/episodes")
      else { return false }
      let rawEpisodes: [TVMazeEpisode] = try await requestJSON(episodesURL)
      if Task.isCancelled { return false }

      let showInfo = CatalogDetails(
        title: Self.nonEmpty(match.name),
        overview: Self.stripHTML(match.summary),
        year: match.premiered.flatMap(EpisodeParser.year(in:)),
        rating: Self.positive(match.rating?.average),
        backdropURL: nil,
        posterURL: match.image?.medium ?? match.image?.original)

      var map: [String: CatalogEpisode] = [:]
      for ep in rawEpisodes {
        guard let number = ep.number, ep.season >= 0, number > 0 else { continue }
        let title = ep.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { continue }
        let code = EpisodeParser.episodeCode(season: ep.season, episode: number)
        let still = ep.image?.medium ?? ep.image?.original
        let overview = Self.stripHTML(ep.summary)
        let runtime = Self.positive(ep.runtime)
        map[code] = CatalogEpisode(
          title: title, stillURL: still, overview: overview, runtime: runtime)
      }
      return recordShow(
        CachedShow(
          showID: match.id, info: showInfo, seasonNames: [:], episodes: map, fetchedSeasons: nil,
          language: language, source: .tvmaze, fetchedAt: now()),
        forKey: showKey, persist: persist)
    } catch is CancellationError {
      return false
    } catch {
      log.warning(
        "TVmaze lookup for \(showName, privacy: .public) failed: \(error, privacy: .public)")
      return false
    }
  }

  private static func positive<T: Comparable & Numeric>(_ value: T?) -> T? {
    value.flatMap { $0 > 0 ? $0 : nil }
  }

  private static func tmdbDetails(
    title: String?, overview: String?, date: String?, voteAverage: Double?,
    backdropPath: String?, posterPath: String?
  ) -> CatalogDetails {
    CatalogDetails(
      title: nonEmpty(title),
      overview: nonEmpty(overview),
      year: date.flatMap(EpisodeParser.year(in:)),
      rating: positive(voteAverage),
      backdropURL: backdropPath.map { tmdbBackdropBase + $0 },
      posterURL: posterPath.map { tmdbPosterBase + $0 })
  }

  private static func nonEmpty(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
    else { return nil }
    return trimmed
  }

  /// Strips HTML tags and common entities from TVmaze summaries.
  static func stripHTML(_ raw: String?) -> String? {
    guard let raw, !raw.isEmpty else { return nil }
    var text = raw
    if text.contains("<") {
      let blockRange = NSRange(text.startIndex..., in: text)
      text = blockTagPattern.stringByReplacingMatches(
        in: text, range: blockRange, withTemplate: " ")
      let tagRange = NSRange(text.startIndex..., in: text)
      text = htmlTagPattern.stringByReplacingMatches(in: text, range: tagRange, withTemplate: "")
    }
    if text.contains("&") {
      for (entity, replacement) in htmlEntities {
        text = text.replacingOccurrences(of: entity, with: replacement)
      }
    }
    let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return collapsed.isEmpty ? nil : collapsed
  }

  /// Returns a season's distinctive title, or nil when TMDB only repeated the localized or English
  /// generic label ("Season N", "Specials", etc.).
  static func customSeasonName(
    _ raw: String?, seasonNumber: Int, language: String = "en-US"
  ) -> String? {
    guard let trimmed = nonEmpty(raw) else { return nil }
    let normalized = EpisodeParser.showKey(trimmed)
    guard !normalized.isEmpty else { return nil }
    let englishGenerics = [
      "Season \(seasonNumber)",
      "Series \(seasonNumber)",
      "Specials",
      "Extras",
      String(seasonNumber),
    ]
    if englishGenerics.contains(where: { EpisodeParser.showKey($0) == normalized }) { return nil }
    if let localized = localizedSeasonLabel(seasonNumber: seasonNumber, language: language),
      EpisodeParser.showKey(localized) == normalized
    {
      return nil
    }
    return trimmed
  }

  private static func localizedSeasonLabel(seasonNumber: Int, language: String) -> String? {
    guard
      let localization = Bundle.preferredLocalizations(
        from: Bundle.main.localizations, forPreferences: [language]
      ).first,
      let path = Bundle.main.path(forResource: localization, ofType: "lproj"),
      let bundle = Bundle(path: path)
    else { return nil }
    if seasonNumber == 0 {
      return bundle.localizedString(forKey: "Specials", value: nil, table: nil)
    }
    let format = bundle.localizedString(forKey: "Season %lld", value: nil, table: nil)
    return String(format: format, Int64(seasonNumber))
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
      if country == nil,
        let matched = stripTrailingTag(&working, matching: trailingCountryPattern)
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

  /// Picks a confident TMDB TV match against either the localized or original show name.
  static func pickTMDBShow(from results: [TMDBTVShow], query: ShowQuery) -> TMDBTVShow? {
    pickShow(
      from: results, query: query, minPrefixRank: 10,
      names: { [$0.name] + ($0.originalName.map { [$0] } ?? []) },
      premiered: \.firstAirDate,
      countries: { $0.originCountry ?? [] },
      rank: \.popularity)
  }

  /// Picks an exact TMDB movie match (never fuzzy, so home videos are left alone).
  static func pickTMDBMovie(from results: [TMDBMovie], title: String, year: Int?) -> TMDBMovie? {
    let targetKey = EpisodeParser.showKey(title)
    guard !targetKey.isEmpty else { return nil }

    var pool = results.filter { item in
      EpisodeParser.showKey(item.title) == targetKey
        || item.originalTitle.map(EpisodeParser.showKey) == targetKey
    }
    if let year {
      pool = pool.filter { item in
        guard let releaseYear = item.releaseDate.flatMap(EpisodeParser.year(in:)) else {
          return false
        }
        return abs(releaseYear - year) <= 1
      }
    }
    return pool.max { $0.popularity < $1.popularity }
  }

  /// Picks a confident TVmaze match, rejecting unrelated fuzzy hits (such as synthetic test names).
  static func pickMatch(from candidates: [SearchCandidate], query: ShowQuery) -> TVMazeShow? {
    pickShow(
      from: candidates, query: query, minPrefixRank: 0.85,
      names: { [$0.show.name] },
      premiered: \.show.premiered,
      countries: { $0.show.countryCode.map { [$0] } ?? [] },
      rank: \.score)?.show
  }

  private static func pickShow<T>(
    from items: [T],
    query: ShowQuery,
    minPrefixRank: Double,
    names: (T) -> [String],
    premiered: (T) -> String?,
    countries: (T) -> [String],
    rank: (T) -> Double
  ) -> T? {
    let targetKey = EpisodeParser.showKey(query.title)
    guard !targetKey.isEmpty else { return nil }

    let exact = items.filter { item in
      names(item).contains { EpisodeParser.showKey($0) == targetKey }
    }
    if !exact.isEmpty {
      return chooseBestShow(
        from: exact, year: query.year, country: query.country, premiered: premiered,
        countries: countries, rank: rank)
    }

    let prefixMatches = items.filter { item in
      guard rank(item) >= minPrefixRank else { return false }
      return names(item).contains { name in
        let key = EpisodeParser.showKey(name)
        return key.hasPrefix(targetKey + " ") || targetKey.hasPrefix(key + " ")
      }
    }
    return chooseBestShow(
      from: prefixMatches, year: query.year, country: query.country, premiered: premiered,
      countries: countries, rank: rank)
  }

  private static func chooseBestShow<T>(
    from items: [T],
    year: Int?,
    country: String?,
    premiered: (T) -> String?,
    countries: (T) -> [String],
    rank: (T) -> Double
  ) -> T? {
    guard !items.isEmpty else { return nil }
    var pool = items
    if let year {
      let byYear = pool.filter { premiered($0)?.hasPrefix("\(year)") == true }
      if !byYear.isEmpty { pool = byYear }
    }
    if let country {
      let byCountry = pool.filter { item in
        countries(item).contains { $0.caseInsensitiveCompare(country) == .orderedSame }
      }
      if !byCountry.isEmpty { pool = byCountry }
    }
    return pool.max { rank($0) < rank($1) }
  }

  // MARK: - URLs

  private func tmdbURL(_ path: String, query: [(String, String?)] = []) -> URL? {
    var components = URLComponents(string: "https://api.themoviedb.org/3/\(path)")
    var items = query.compactMap { name, value in
      value.map { URLQueryItem(name: name, value: $0) }
    }
    items.append(URLQueryItem(name: "language", value: language))
    components?.queryItems = items
    return components?.url
  }

  private static func tvmazeSearchURL(for query: String) -> URL? {
    var components = URLComponents(string: "https://api.tvmaze.com/search/shows")
    components?.queryItems = [URLQueryItem(name: "q", value: query)]
    return components?.url
  }

  // MARK: - HTTP and persistence

  private enum FetchError: Error {
    case httpStatus(Int)
  }

  nonisolated private func requestJSON<T: Decodable>(_ url: URL) async throws -> T {
    var request = Storage.httpRequest(for: url)
    if let token = tmdbToken {
      // Never log the Authorization header or token value.
      request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
    let service = provider.displayName
    log.info("\(service, privacy: .public) request GET \(url.absoluteString, privacy: .public)")
    let (data, response) = try await transport(request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    log.info(
      "\(service, privacy: .public) response \(status, privacy: .public) for \(url.path, privacy: .public) (\(data.count, privacy: .public) bytes)"
    )
    guard (200..<300).contains(status) else {
      throw FetchError.httpStatus(status)
    }
    return try JSONDecoder().decode(T.self, from: data)
  }

  private func load() {
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    do {
      let decoded = try JSONDecoder().decode(Store.self, from: Data(contentsOf: url))
      if decoded.version == Store.currentVersion {
        store = decoded
      } else {
        log.info("Resetting show catalog cache from schema v\(decoded.version, privacy: .public)")
      }
    } catch {
      log.info("Resetting incompatible show catalog cache: \(error, privacy: .public)")
    }
  }

  private func save() {
    do {
      try Storage.writeAtomically(JSONEncoder().encode(store), to: url)
    } catch {
      log.warning("Saving show catalog failed: \(error, privacy: .public)")
    }
  }
}
