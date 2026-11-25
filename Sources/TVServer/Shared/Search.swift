import Foundation

// One filter for GraphQL and MCP searches.
enum SortDirection: String, CaseIterable, Decodable, Sendable {
  case ascending = "ASC"
  case descending = "DESC"
}
// What movies and episodes sort by. Movies cannot use episodeOrder.
enum VideoSortField: String, CaseIterable, Decodable, Sendable {
  case episodeOrder = "EPISODE_ORDER"
  case title = "TITLE"
  case releaseDate = "RELEASE_DATE"
  case addedDate = "ADDED_DATE"
  case lastPlayedDate = "LAST_PLAYED_DATE"
  case duration = "DURATION"
  case playCount = "PLAY_COUNT"

  static let forMovies = allCases.filter { $0 != .episodeOrder }
}
enum ShowSortField: String, CaseIterable, Decodable, Sendable {
  case title = "TITLE"
  case addedDate = "ADDED_DATE"
  case lastPlayedDate = "LAST_PLAYED_DATE"
  case episodeCount = "EPISODE_COUNT"
  case unplayedEpisodeCount = "UNPLAYED_EPISODE_COUNT"
}

struct Search: Sendable {
  var direction = SortDirection.ascending
  var videoOrder: VideoSortField?
  var showOrder: ShowSortField?
  var query: String?
  var genres: [String]?
  // Movie and episode criteria. Each date bound is a timestamp or YYYY-MM-DD.
  var playStatuses: [PlayStatus]?
  var kinds: [VideoKind]?
  var hd, downloaded: Bool?
  var releasedFrom, releasedBefore, addedFrom, addedBefore, playedFrom, playedBefore: String?
  // Episode criteria. Season 0 matches episodes without a season number.
  var showIds: [String]?
  var seasonNumbers: [Int]?
  // Show criteria.
  var hasUnplayedEpisodes: Bool?

  private func matcher() throws -> (VideoRecord) -> Bool {
    let text = query?.lowercased()
    let genres = genres.map { Set($0.map { $0.lowercased() }) }
    let released = try DateRange(from: releasedFrom, before: releasedBefore, name: "released")
    let added = try DateRange(from: addedFrom, before: addedBefore, name: "added")
    let played = try DateRange(from: playedFrom, before: playedBefore, name: "played")
    return { item in
      (playStatuses == nil || playStatuses!.contains(item.playStatus))
        && (kinds == nil || kinds!.contains(item.kind))
        && (hd == nil || hd == item.hd)
        && (downloaded == nil || downloaded == (item.locationType == .file))
        && (genres == nil || item.genre.map { genres!.contains($0.lowercased()) } == true)
        && released.contains(item.releaseDate) && added.contains(item.addedDate)
        && played.contains(item.lastPlayedDate)
        && (showIds == nil || item.showId.map(showIds!.contains) == true)
        && (seasonNumbers == nil || seasonNumbers!.contains(item.seasonNumber ?? 0))
        && (text == nil || text!.isEmpty || item.title.lowercased().contains(text!)
          || (item.showTitle ?? "").lowercased().contains(text!)
          || (item.summary ?? "").lowercased().contains(text!))
    }
  }

  // Matching movies, by title unless ordered otherwise.
  func movies(_ data: LibraryData) throws -> [VideoRecord] {
    guard videoOrder != .episodeOrder else {
      throw ServerError.invalidArgument("movies cannot be ordered by EPISODE_ORDER")
    }
    return order(data.movies.filter(try matcher()), by: videoOrder ?? .title)
  }
  // Matching episodes, in show, season, and episode order unless ordered otherwise.
  // `showID` and `season` restrict to one show or one of its seasons.
  func episodes(_ data: LibraryData, showID: String? = nil, season: Int? = nil) throws
    -> [VideoRecord]
  {
    let matches = try matcher()
    let items = data.episodes.filter {
      (showID == nil || $0.showId == showID) && (season == nil || ($0.seasonNumber ?? 0) == season)
        && matches($0)
    }
    return order(items, by: videoOrder ?? .episodeOrder)
  }

  private func order(_ items: [VideoRecord], by field: VideoSortField) -> [VideoRecord] {
    let descending = direction == .descending
    func compare<T: Comparable>(_ a: T?, _ b: T?) -> Bool? {
      if a == b { return nil }
      guard let a else { return false }
      guard let b else { return true }
      return descending ? a > b : a < b
    }
    func episodeOrder(_ a: VideoRecord, _ b: VideoRecord) -> Bool? {
      compare(
        (a.sortShowTitle ?? a.showTitle)?.lowercased(),
        (b.sortShowTitle ?? b.showTitle)?.lowercased())
        ?? compare(a.seasonNumber ?? 0, b.seasonNumber ?? 0)
        ?? compare(a.episodeNumber, b.episodeNumber) ?? compare(a.releaseDate, b.releaseDate)
    }
    return items.sorted { a, b in
      let result: Bool?
      switch field {
      case .episodeOrder: result = episodeOrder(a, b)
      case .title: result = compare(a.titleKey, b.titleKey)
      case .releaseDate: result = compare(a.releaseDate, b.releaseDate)
      case .addedDate: result = compare(a.addedDate, b.addedDate)
      case .lastPlayedDate: result = compare(a.lastPlayedDate, b.lastPlayedDate)
      case .duration: result = compare(a.duration, b.duration)
      case .playCount: result = compare(a.playCount, b.playCount)
      }
      // Ties fall back to title, then identifier, so pages are stable.
      return result ?? (a.titleKey == b.titleKey ? a.id < b.id : a.titleKey < b.titleKey)
    }
  }

  // Matching shows, by title unless ordered otherwise.
  func shows(_ data: LibraryData) -> [ShowRecord] {
    let text = query?.lowercased()
    let genres = genres.map { Set($0.map { $0.lowercased() }) }
    let descending = direction == .descending
    func compare<T: Comparable>(_ a: T?, _ b: T?) -> Bool? {
      if a == b { return nil }
      guard let a else { return false }
      guard let b else { return true }
      return descending ? a > b : a < b
    }
    return data.shows.filter {
      (text == nil || text!.isEmpty || $0.title.lowercased().contains(text!))
        && (genres == nil || $0.genre.map { genres!.contains($0.lowercased()) } == true)
        && (hasUnplayedEpisodes == nil || hasUnplayedEpisodes == ($0.unplayedEpisodeCount > 0))
    }.sorted { a, b in
      let result: Bool?
      switch showOrder ?? .title {
      case .title: result = compare(a.titleKey, b.titleKey)
      case .addedDate: result = compare(a.addedDate, b.addedDate)
      case .lastPlayedDate: result = compare(a.lastPlayedDate, b.lastPlayedDate)
      case .episodeCount: result = compare(a.episodeCount, b.episodeCount)
      case .unplayedEpisodeCount:
        result = compare(a.unplayedEpisodeCount, b.unplayedEpisodeCount)
      }
      return result ?? (a.titleKey == b.titleKey ? a.id < b.id : a.titleKey < b.titleKey)
    }
  }
}

// A half-open range of instants; a video without the date matches only an unbounded range.
private struct DateRange {
  let from, before: Date?
  init(from: String?, before: String?, name: String) throws {
    self.from = try from.map(parseBound)
    self.before = try before.map(parseBound)
    if let lower = self.from, let upper = self.before, lower >= upper {
      throw ServerError.invalidArgument("\(name)From must precede \(name)Before")
    }
  }
  func contains(_ date: Date?) -> Bool {
    if from == nil && before == nil { return true }
    guard let date else { return false }
    return (from == nil || date >= from!) && (before == nil || date < before!)
  }
}
