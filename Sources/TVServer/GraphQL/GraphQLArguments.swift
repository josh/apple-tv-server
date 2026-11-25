import Foundation

// Typed collection arguments. GraphQL has already checked their types and filled
// defaults; decoding gives resolvers named fields instead of map lookups.

// Movie and episode searches share one shape; each schema type exposes its own subset.
struct GraphQLVideoSearch: Decodable {
  let filter: Filter?
  let orderBy: Order?
  let limit, offset: Int

  struct Filter: Decodable, Sendable {
    let query: String?
    let playStatuses: [PlayStatus]?
    let kinds: [VideoKind]?
    let genres: [String]?
    let hd, downloaded: Bool?
    let releasedFrom, releasedBefore, addedFrom, addedBefore, playedFrom, playedBefore: String?
    let showIds: [String]?
    let seasonNumbers: [Int]?
  }
  struct Order: Decodable, Sendable {
    let field: VideoSortField
    let direction: SortDirection?
  }

  var search: Search {
    var search = Search()
    if let filter {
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

struct GraphQLShowSearch: Decodable {
  let filter: Filter?
  let orderBy: Order?
  let limit, offset: Int

  struct Filter: Decodable, Sendable {
    let query: String?
    let genres: [String]?
    let hasUnplayedEpisodes: Bool?
  }
  struct Order: Decodable, Sendable {
    let field: ShowSortField
    let direction: SortDirection?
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

struct GraphQLIDArguments: Decodable {
  let id: String
}

// Mutation arguments.

struct GraphQLPatchArguments<Patch: Decodable>: Decodable {
  let id: String
  let patch: Patch
}
