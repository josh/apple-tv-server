import Foundation

// Typed tool arguments. Each rejects keys its tool does not declare. MCP rejects
// explicit nulls before decoding, so optional fields are plain optionals.

struct IDArguments: Decodable {
  let id: String
  enum CodingKeys: String, CodingKey, CaseIterable { case id }
  init(from decoder: Decoder) throws {
    id = try decoder.inputContainer(keyedBy: CodingKeys.self).decode(String.self, forKey: .id)
    guard !id.isEmpty else { throw ServerError.invalidArgument("id required") }
  }
}

struct PatchArguments<Patch: Decodable>: Decodable {
  let id: String
  let patch: Patch
  enum CodingKeys: String, CodingKey, CaseIterable { case id, patch }
  init(from decoder: Decoder) throws {
    let c = try decoder.inputContainer(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    guard !id.isEmpty else { throw ServerError.invalidArgument("id required") }
    patch = try c.decode(Patch.self, forKey: .patch)
  }
}

// Movie and episode searches share one shape. Each tool's schema declares the filter
// fields it accepts, and `search(for:)` refuses the other tool's.
struct VideoSearchArguments: Decodable {
  let filter: Filter?
  let orderBy: Order?
  let limit: Int?
  let cursor: String?

  struct Filter: Decodable {
    let query: String?
    let playStatuses: [PlayStatus]?
    let kinds: [VideoKind]?
    let genres: [String]?
    let hd, downloaded: Bool?
    let releasedFrom, releasedBefore, addedFrom, addedBefore, playedFrom, playedBefore: String?
    let showIds: [String]?
    let seasonNumbers: [Int]?
    enum CodingKeys: String, CodingKey, CaseIterable {
      case query, playStatuses, kinds, genres, hd, downloaded, releasedFrom, releasedBefore
      case addedFrom, addedBefore, playedFrom, playedBefore, showIds, seasonNumbers
    }
    init(from decoder: Decoder) throws {
      let c = try decoder.inputContainer(keyedBy: CodingKeys.self)
      query = try c.decodeIfPresent(String.self, forKey: .query)
      playStatuses = try c.decodeIfPresent([PlayStatus].self, forKey: .playStatuses)
      kinds = try c.decodeIfPresent([VideoKind].self, forKey: .kinds)
      genres = try c.decodeIfPresent([String].self, forKey: .genres)
      hd = try c.decodeIfPresent(Bool.self, forKey: .hd)
      downloaded = try c.decodeIfPresent(Bool.self, forKey: .downloaded)
      releasedFrom = try c.decodeIfPresent(String.self, forKey: .releasedFrom)
      releasedBefore = try c.decodeIfPresent(String.self, forKey: .releasedBefore)
      addedFrom = try c.decodeIfPresent(String.self, forKey: .addedFrom)
      addedBefore = try c.decodeIfPresent(String.self, forKey: .addedBefore)
      playedFrom = try c.decodeIfPresent(String.self, forKey: .playedFrom)
      playedBefore = try c.decodeIfPresent(String.self, forKey: .playedBefore)
      showIds = try c.decodeIfPresent([String].self, forKey: .showIds)
      seasonNumbers = try c.decodeIfPresent([Int].self, forKey: .seasonNumbers)
    }
  }
  struct Order: Decodable {
    let field: VideoSortField
    let direction: SortDirection?
    enum CodingKeys: String, CodingKey, CaseIterable { case field, direction }
    init(from decoder: Decoder) throws {
      let c = try decoder.inputContainer(keyedBy: CodingKeys.self)
      field = try c.decode(VideoSortField.self, forKey: .field)
      direction = try c.decodeIfPresent(SortDirection.self, forKey: .direction)
    }
  }
  enum CodingKeys: String, CodingKey, CaseIterable { case filter, orderBy, limit, cursor }
  init(from decoder: Decoder) throws {
    let c = try decoder.inputContainer(keyedBy: CodingKeys.self)
    filter = try c.decodeIfPresent(Filter.self, forKey: .filter)
    orderBy = try c.decodeIfPresent(Order.self, forKey: .orderBy)
    limit = try c.decodeIfPresent(Int.self, forKey: .limit)
    cursor = try c.decodeIfPresent(String.self, forKey: .cursor)
  }

  func search(for scope: VideoScope) throws -> Search {
    var search = Search()
    if let filter {
      let foreign =
        scope == .movie
        ? filter.showIds != nil || filter.seasonNumbers != nil
        : filter.kinds != nil
      guard !foreign, filter.kinds?.contains(.episode) != true else {
        throw ServerError.invalidArgument("Unknown input field")
      }
      if filter.showIds?.contains("") == true {
        throw ServerError.invalidArgument("showIds must contain nonempty identifiers")
      }
      search.query = filter.query
      search.playStatuses = filter.playStatuses
      search.kinds = filter.kinds
      search.genres = filter.genres
      search.hd = filter.hd
      search.downloaded = filter.downloaded
      search.releasedFrom = filter.releasedFrom
      search.releasedBefore = filter.releasedBefore
      search.addedFrom = filter.addedFrom
      search.addedBefore = filter.addedBefore
      search.playedFrom = filter.playedFrom
      search.playedBefore = filter.playedBefore
      search.showIds = filter.showIds
      search.seasonNumbers = filter.seasonNumbers
    }
    if let orderBy {
      search.videoOrder = orderBy.field
      search.direction = orderBy.direction ?? .ascending
    }
    return search
  }
}

struct ShowSearchArguments: Decodable {
  let filter: Filter?
  let orderBy: Order?
  let limit: Int?
  let cursor: String?

  struct Filter: Decodable {
    let query: String?
    let genres: [String]?
    let hasUnplayedEpisodes: Bool?
    enum CodingKeys: String, CodingKey, CaseIterable { case query, genres, hasUnplayedEpisodes }
    init(from decoder: Decoder) throws {
      let c = try decoder.inputContainer(keyedBy: CodingKeys.self)
      query = try c.decodeIfPresent(String.self, forKey: .query)
      genres = try c.decodeIfPresent([String].self, forKey: .genres)
      hasUnplayedEpisodes = try c.decodeIfPresent(Bool.self, forKey: .hasUnplayedEpisodes)
    }
  }
  struct Order: Decodable {
    let field: ShowSortField
    let direction: SortDirection?
    enum CodingKeys: String, CodingKey, CaseIterable { case field, direction }
    init(from decoder: Decoder) throws {
      let c = try decoder.inputContainer(keyedBy: CodingKeys.self)
      field = try c.decode(ShowSortField.self, forKey: .field)
      direction = try c.decodeIfPresent(SortDirection.self, forKey: .direction)
    }
  }
  enum CodingKeys: String, CodingKey, CaseIterable { case filter, orderBy, limit, cursor }
  init(from decoder: Decoder) throws {
    let c = try decoder.inputContainer(keyedBy: CodingKeys.self)
    filter = try c.decodeIfPresent(Filter.self, forKey: .filter)
    orderBy = try c.decodeIfPresent(Order.self, forKey: .orderBy)
    limit = try c.decodeIfPresent(Int.self, forKey: .limit)
    cursor = try c.decodeIfPresent(String.self, forKey: .cursor)
  }

  var search: Search {
    var search = Search()
    if let filter {
      search.query = filter.query
      search.genres = filter.genres
      search.hasUnplayedEpisodes = filter.hasUnplayedEpisodes
    }
    if let orderBy {
      search.showOrder = orderBy.field
      search.direction = orderBy.direction ?? .ascending
    }
    return search
  }
}
