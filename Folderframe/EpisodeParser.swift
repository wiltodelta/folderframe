import Foundation

/// What a video's path says about it: an episode of a show, or a standalone film.
struct ParsedVideo: Codable, Equatable, Sendable {
  enum Kind: Codable, Equatable, Sendable {
    case episode(show: String, season: Int, episode: Int)
    case movie(year: Int?)
  }
  var kind: Kind
  /// The episode or film title, without release tags; may be empty for an episode.
  var title: String
}

/// Reads shows, seasons and episodes from file and folder names, the way people already name
/// them: `Show.S01E02.Title.1080p.mkv`, `Show 1x02`, or `Show/Season 1/02 - Title.mkv`.
/// Nothing is fetched from the network.
enum EpisodeParser {
  /// `components` is the path below the connected folder, ending with the filename. The connected
  /// folder's own name comes first when the source is a single show's folder.
  static func parse(_ components: [String]) -> ParsedVideo {
    guard let filename = components.last else {
      return ParsedVideo(kind: .movie(year: nil), title: "")
    }
    let stem = (filename as NSString).deletingPathExtension
    let folders = Array(components.dropLast())

    if let match = firstMatch(in: stem, patterns: episodePatterns) {
      let before = clean(String(stem[..<match.range.lowerBound]))
      let after = clean(String(stem[match.range.upperBound...]))
      let show = before.isEmpty ? showName(from: folders) : before
      if let show, !show.isEmpty {
        return ParsedVideo(
          kind: .episode(show: show, season: match.season, episode: match.episode), title: after)
      }
    }

    if let (seasonIndex, season) = folders.indices.reversed().lazy
      .compactMap({ i in seasonNumber(in: folders[i]).map { (i, $0) } }).first,
      let numbered = leadingEpisode(in: stem)
    {
      // "Mr Robot Season 4" names its show; a bare "Season 4" defers to the folder above.
      let show =
        Self.show(in: folders[seasonIndex], before: seasonFolder)
        ?? (seasonIndex > 0 ? clean(folders[seasonIndex - 1]) : "")
      if !show.isEmpty {
        return ParsedVideo(
          kind: .episode(show: show, season: season, episode: numbered.episode),
          title: clean(numbered.rest))
      }
    }

    let (title, year) = movieTitle(stem)
    return ParsedVideo(kind: .movie(year: year), title: title.isEmpty ? stem : title)
  }

  // MARK: - Episode markers

  private struct Match {
    let range: Range<String.Index>
    let season: Int
    let episode: Int
  }

  /// Ordered from most to least specific. Each has exactly two capture groups: season, episode.
  private static let episodePatterns: [NSRegularExpression] = [
    #"(?i)(?<![a-z0-9])s(\d{1,2})[ ._-]?e(\d{1,3})(?:[ ._-]?e\d{1,3})*(?![0-9])"#,
    #"(?i)(?<![a-z0-9])(\d{1,2})x(\d{2,3})(?![0-9])"#,
    #"(?i)(?<![a-z])(?:season|сезон)[ ._-]*(\d{1,2})[ ._,-]*(?:episode|серия|эпизод)[ ._-]*(\d{1,3})(?![0-9])"#,
  ].map { try! NSRegularExpression(pattern: $0) }

  private static func firstMatch(in text: String, patterns: [NSRegularExpression]) -> Match? {
    let range = NSRange(text.startIndex..., in: text)
    for pattern in patterns {
      guard let result = pattern.firstMatch(in: text, range: range),
        let whole = Range(result.range, in: text),
        let seasonRange = Range(result.range(at: 1), in: text),
        let episodeRange = Range(result.range(at: 2), in: text),
        let season = Int(text[seasonRange]), let episode = Int(text[episodeRange])
      else { continue }
      return Match(range: whole, season: season, episode: episode)
    }
    return nil
  }

  private static let seasonFolder = try! NSRegularExpression(
    pattern:
      #"(?i)(?:^|[ ._-])(?:season|series|сезон|staffel|saison|temporada)[ ._-]*(\d{1,2})(?![0-9])|^s(\d{1,2})$|^(\d{1,2})[ ._-]*(?:season|сезон)"#
  )

  static func seasonNumber(in folder: String) -> Int? {
    let range = NSRange(folder.startIndex..., in: folder)
    guard let result = seasonFolder.firstMatch(in: folder, range: range) else { return nil }
    for group in 1...3 {
      if let r = Range(result.range(at: group), in: folder), let value = Int(folder[r]) {
        return value
      }
    }
    return nil
  }

  /// The show named before the season in a folder such as `Dark Season 2`.
  private static func show(in folder: String, before season: NSRegularExpression) -> String? {
    let range = NSRange(folder.startIndex..., in: folder)
    guard let result = season.firstMatch(in: folder, range: range),
      let whole = Range(result.range, in: folder)
    else { return nil }
    let show = clean(String(folder[..<whole.lowerBound]))
    return show.isEmpty ? nil : show
  }

  /// A season inside a release folder's name, such as `Breaking.Bad.S01.1080p`. It only names the
  /// show of files with their own marker: a numbered clip in `Galaxy S10` is not an episode.
  private static let seasonPack = try! NSRegularExpression(
    pattern: #"(?i)[ ._(-]s\d{1,2}(?=[ ._)-]|$)"#)

  private static let leadingNumber = try! NSRegularExpression(
    pattern: #"(?i)^(?:e|ep|episode|серия|эпизод)?[ ._-]*(\d{1,3})(?![0-9])(.*)$"#)

  private static func leadingEpisode(in stem: String) -> (episode: Int, rest: String)? {
    let range = NSRange(stem.startIndex..., in: stem)
    guard let result = leadingNumber.firstMatch(in: stem, range: range),
      let numberRange = Range(result.range(at: 1), in: stem),
      let restRange = Range(result.range(at: 2), in: stem),
      let number = Int(stem[numberRange]), number > 0
    else { return nil }
    return (number, String(stem[restRange]))
  }

  /// The show an episode file belongs to when its name does not say: the nearest folder that is
  /// not a season folder.
  private static func showName(from folders: [String]) -> String? {
    for folder in folders.reversed() {
      if seasonNumber(in: folder) != nil {
        if let show = Self.show(in: folder, before: seasonFolder) { return show }
        continue
      }
      if let show = Self.show(in: folder, before: seasonPack) { return show }
      let name = clean(folder)
      if !name.isEmpty { return name }
    }
    return nil
  }

  // MARK: - Films and cleanup

  private static let year = try! NSRegularExpression(
    pattern: #"(?<![0-9])((?:19|20)\d{2})(?![0-9])"#)

  private static let latestYear = Calendar(identifier: .gregorian).component(.year, from: .now) + 1

  private static func movieTitle(_ stem: String) -> (String, Int?) {
    let spaced = spaced(stem)
    let range = NSRange(spaced.startIndex..., in: spaced)
    // The last plausible year is the release year: "2001 A Space Odyssey 1968". A later year than
    // the next one belongs to the title: "Blade Runner 2049".
    for result in year.matches(in: spaced, range: range).reversed() {
      guard let r = Range(result.range(at: 1), in: spaced), let value = Int(spaced[r]),
        value <= latestYear, r.lowerBound > spaced.startIndex
      else { continue }
      return (clean(String(spaced[..<r.lowerBound])), value)
    }
    return (clean(spaced), nil)
  }

  /// Words that start the release details nobody wants in a title.
  private static let releaseTags: Set<String> = [
    "2160p", "1080p", "1080i", "720p", "576p", "480p", "4k", "uhd", "hdr", "hdr10", "dv",
    "webrip", "web-dl", "webdl", "bluray", "blu-ray", "bdrip", "brrip", "dvdrip", "hdtv",
    "hdrip", "remux", "x264", "x265", "h264", "h.264", "h265", "h.265", "hevc", "avc", "xvid",
    "aac", "ac3", "dts", "ddp5", "dd5", "atmos", "repack", "amzn", "nf", "hulu",
    "dsnp", "atvp", "hmax",
  ]
  /// Release words that also occur in titles, such as "Charlotte's Web". They count as release
  /// details only right before another one.
  private static let ambiguousTags: Set<String> = [
    "web", "proper", "extended", "internal", "multi",
  ]
  /// What is left of "WEB.DL", "WEB.Rip" and "H.264" once dots become spaces.
  private static let tagRemainders: Set<String> = ["dl", "rip", "h"]

  private static func spaced(_ text: String) -> String {
    // Dots and underscores stand for spaces in release names; a dot inside "h.264" is cut later.
    text.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: " ")
  }

  private static let brackets = try! NSRegularExpression(pattern: #"\[[^\]]*\]|\{[^}]*\}"#)
  private static let wordPunctuation = CharacterSet(charactersIn: "()-")
  private static let edgePunctuation = CharacterSet.whitespaces.union(
    CharacterSet(charactersIn: "-–—:,()"))

  static func clean(_ text: String) -> String {
    var words: [Substring] = []
    let withoutBrackets = brackets.stringByReplacingMatches(
      in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
    let all = spaced(withoutBrackets).split(whereSeparator: \.isWhitespace)
    for (index, word) in all.enumerated() {
      if isReleaseTag(word) || startsReleaseTags(all[index...]) { break }
      words.append(word)
    }
    let title = words.joined(separator: " ").trimmingCharacters(in: edgePunctuation)
    // Trimming also took the bracket that closes "Shameless (2011)".
    if let open = title.lastIndex(of: "("), !title[open...].contains(")") { return title + ")" }
    return title
  }

  /// True when `words` begins with ambiguous words that lead to a certain release tag.
  private static func startsReleaseTags(_ words: ArraySlice<Substring>) -> Bool {
    let rest = words.drop { ambiguousTags.contains(bareWord($0)) }
    guard rest.count < words.count, let next = rest.first else { return false }
    let bare = bareWord(next)
    // "x264-GROUP" carries the release group.
    return isReleaseTag(next) || tagRemainders.contains(bare)
      || bare.split(separator: "-").first.map(isReleaseTag) == true
  }

  /// Canonical `"S01E02"` episode code shared by rows, player titles, and the TVmaze cache.
  static func episodeCode(season: Int, episode: Int) -> String {
    String(format: "S%02dE%02d", season, episode)
  }

  /// When `text` contains an episode marker (`S01E02`, `1x02`, ...), returns the cleaned text
  /// after it (possibly empty). Returns nil when `text` has no episode marker.
  static func episodeTitle(in text: String) -> String? {
    guard let match = firstMatch(in: text, patterns: episodePatterns) else { return nil }
    return clean(String(text[match.range.upperBound...]))
  }

  /// The last plausible four-digit year in `text`, such as from a release date tag.
  static func year(in text: String) -> Int? {
    let range = NSRange(text.startIndex..., in: text)
    guard let result = year.matches(in: text, range: range).last,
      let r = Range(result.range(at: 1), in: text)
    else { return nil }
    return Int(text[r])
  }

  /// True when any whitespace/dot/underscore-separated token is a known release tag.
  static func containsReleaseTag(_ text: String) -> Bool {
    spaced(text).split(whereSeparator: \.isWhitespace).contains(where: isReleaseTag)
  }

  private static func bareWord(_ word: Substring) -> String {
    word.lowercased().trimmingCharacters(in: wordPunctuation)
  }

  private static func isReleaseTag(_ word: Substring) -> Bool {
    let bare = bareWord(word)
    return releaseTags.contains(bare) || (bare.hasPrefix("ddp") && bare.count <= 6)
  }

  /// Groups spellings of the same show: "The.Office", "the office" and "The Office (US)" differ
  /// only in case and punctuation for the first two.
  static func showKey(_ show: String) -> String {
    show.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
      .joined(separator: " ")
  }
}
